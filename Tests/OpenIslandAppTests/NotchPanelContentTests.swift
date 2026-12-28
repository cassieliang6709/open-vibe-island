import Foundation
import OpenIslandCore
import Testing
@testable import OpenIslandApp

struct NotchPanelContentTests {
    private func content(waiting: Int = 0, finished: Int = 0, upcoming: Int = 0, idle: Int = 0) -> PanelContent {
        PanelContent(
            current: .init(id: UUID(), title: "current", minutes: 15),
            upcoming: (0..<upcoming).map { .init(id: UUID(), title: "task \($0)", minutes: 25) },
            waiting: (0..<waiting).map { .init(id: "w\($0)", name: "agent \($0)", kind: .reply) },
            finished: (0..<finished).map { .init(id: "f\($0)", name: "done \($0)") },
            idle: (0..<idle).map { .init(id: "i\($0)", name: "idle \($0)") }
        )
    }

    private func rowCount(_ content: PanelContent) -> Int {
        let budget = PanelRowBudget(content: content)
        return 1 + budget.waiting + (budget.hiddenWaiting > 0 ? 1 : 0)
            + (content.finished.isEmpty ? 0 : 1) + budget.tasks + 1
            + (content.idle.isEmpty && content.running.isEmpty ? 0 : 1)
    }

    @Test(arguments: [0, 1, 2, 3, 4, 12], [0, 1, 6])
    func restingPanelNeverPassesSevenRows(waiting: Int, upcoming: Int) {
        let full = content(waiting: waiting, finished: 2, upcoming: upcoming, idle: 4)
        #expect(rowCount(full) <= PanelRowBudget.maxRows)
        let budget = PanelRowBudget(content: full)
        #expect(budget.waiting + budget.hiddenWaiting == waiting)
        #expect(budget.tasks + budget.hiddenTasks == upcoming)
    }

    @Test func showsTwoTasksAndFoldsTheRest() {
        let budget = PanelRowBudget(content: content(waiting: 1, finished: 2, upcoming: 6, idle: 1))
        #expect(budget.tasks == 2)
        #expect(budget.hiddenTasks == 4)
    }

    @Test func allowNeedsTheWholeCommandInView() {
        #expect(PanelCommandFit.fits(lead: "open-island 运行", command: "swift build", width: 300))
        #expect(!PanelCommandFit.fits(
            lead: "open-island 运行", command: "git push origin cassie/focus-mode --force-with-lease", width: 300
        ))
        #expect(!PanelCommandFit.fits(lead: "a", command: "ls\nrm -rf x", width: 900))
        #expect(PanelCommandFit.singleLine("ls\nrm -rf x").contains("⏎"))
    }

    @Test func onlyShortPlainAnswersGoInTheRow() {
        #expect(QuestionPrompt(title: "合并吗？", options: ["合并", "先不"]).panelInlineOptions == ["合并", "先不"])
        #expect(QuestionPrompt(title: "?", options: ["a", "b", "c", "d"]).panelInlineOptions == nil)
        let explained = QuestionPromptItem(
            question: "登录？", header: "", options: [.init(label: "邮箱", description: "不用记密码"), .init(label: "Apple")]
        )
        #expect(QuestionPrompt(title: "登录？", questions: [explained]).panelInlineOptions == nil)
    }

    @Test func singleAnswerUsesTheQuestionAsKey() {
        let item = QuestionPromptItem(question: "登录？", header: "", options: [.init(label: "邮箱")])
        let response = QuestionPromptResponse.single("邮箱", to: item)
        #expect(response.rawAnswer == "邮箱")
        #expect(response.answers == ["登录？": "邮箱"])
    }

    @Test func dayBandWidensForLateBlocks() throws {
        let calendar = Calendar.current
        let midnight = calendar.startOfDay(for: .now)
        let at = { (hours: Double) in midnight.addingTimeInterval(hours * 3600) }
        let usual = DayBand.Span(blocks: [], day: midnight)
        #expect(usual.start == at(9) && usual.end == at(21))
        #expect(DayBand.clock(usual.middle) == "15:00")
        let late = DayBand.Span(
            blocks: [.init(id: "a", start: at(7.5), end: at(22.25), isPlanned: false)], day: midnight
        )
        #expect(late.start == at(7) && late.end == at(23))
        #expect(late.fraction(at(3)) == 0)
    }

    @Test func arrowKeysSkipFoldedRows() {
        let targets = PanelTarget.all(in: content(waiting: 1, finished: 1, upcoming: 5, idle: 1))
        #expect(targets.count == 6)
        #expect(targets.first == .start)
        #expect(targets.last == .rest)
    }
}

struct PanelKeyboardTests {
    private let task = PanelContent.TaskRow(id: UUID(), title: "next", minutes: 25)

    private func content(_ kind: PanelContent.WaitingKind) -> PanelContent {
        PanelContent(
            current: .init(id: UUID(), title: "now", minutes: 25), upcoming: [task],
            waiting: [.init(id: "w", name: "agent", kind: kind)]
        )
    }

    @Test func returnNeverApprovesACommand() {
        let content = content(.approval(command: "ls", toolName: "Bash", isWhole: true, inTerminal: false))
        let effect = PanelKeyboard.effect(of: .enter, content: content, selection: .waiting("w"), fold: nil)
        #expect(effect == .toggle(.waiting("w")))
        #expect(PanelKeyboard.effect(of: .digit(1), content: content, selection: .waiting("w"), fold: nil) == nil)
    }

    @Test func arrowsStopAtBothEnds() {
        let content = content(.reply)
        #expect(PanelKeyboard.effect(of: .down, content: content, selection: nil, fold: nil) == .select(.start))
        #expect(PanelKeyboard.effect(of: .up, content: content, selection: .start, fold: nil) == .select(.start))
        #expect(PanelKeyboard.effect(of: .down, content: content, selection: .waiting("w"), fold: nil) == .select(.task(task.id)))
        #expect(PanelKeyboard.effect(of: .down, content: content, selection: .task(task.id), fold: nil) == .select(.task(task.id)))
    }

    @Test func returnStartsQueuesAndOpens() {
        let content = content(.reply)
        #expect(PanelKeyboard.effect(of: .enter, content: content, selection: nil, fold: nil) == nil)
        #expect(PanelKeyboard.effect(of: .enter, content: content, selection: .start, fold: nil) == .start)
        #expect(PanelKeyboard.effect(of: .enter, content: content, selection: .task(task.id), fold: nil) == .enqueue(task.id))
        #expect(PanelKeyboard.effect(of: .enter, content: content, selection: .waiting("w"), fold: nil) == .openSession("w"))
    }

    @Test func digitsAnswerOnlyTheSelectedOneTapQuestion() {
        let prompt = QuestionPrompt(title: "合并吗？", options: ["合并", "先不"])
        let content = content(.question(prompt))
        #expect(PanelKeyboard.effect(of: .digit(2), content: content, selection: .waiting("w"), fold: nil)
            == .answer(sessionID: "w", option: "先不"))
        #expect(PanelKeyboard.effect(of: .digit(3), content: content, selection: .waiting("w"), fold: nil) == nil)
        #expect(PanelKeyboard.effect(of: .digit(1), content: content, selection: .start, fold: nil) == nil)
        #expect(PanelKeyboard.effect(of: .digit(1), content: content, selection: .waiting("w"), fold: .waiting("w")) == nil)
    }
}
