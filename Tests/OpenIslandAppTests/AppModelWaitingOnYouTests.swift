import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
@Suite(.serialized)
struct AppModelWaitingOnYouTests {
    init() {
        UserDefaults.standard.removeObject(forKey: AppModel.waitingOnYouDefaultsKey)
    }

    private func questionSession(id: String, at date: Date) -> AgentSession {
        AgentSession(
            id: id,
            title: "Claude · repo",
            tool: .claudeCode,
            phase: .completed,
            summary: "",
            updatedAt: date,
            claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: "要不要我把测试也补上？")
        )
    }

    @Test
    func surfacesUnansweredQuestionAfterThreshold() {
        let model = AppModel()
        let start = Date()
        model.state = SessionState(sessions: [questionSession(id: "q1", at: start)])
        model.refreshWaitingOnYou(now: start)
        #expect(model.waitingOnYouSessionIDs.isEmpty)

        model.refreshWaitingOnYou(now: start.addingTimeInterval(16 * 60))
        #expect(model.waitingOnYouSessionIDs == ["q1"])
        #expect(model.waitingOnYouSessions.map(\.id) == ["q1"])
    }

    @Test
    func snoozeAndDismissHideTheSessionWithoutEndingIt() {
        let model = AppModel()
        let start = Date()
        model.state = SessionState(sessions: [
            questionSession(id: "a", at: start),
            questionSession(id: "b", at: start),
        ])
        model.refreshWaitingOnYou(now: start)
        let later = start.addingTimeInterval(16 * 60)
        model.refreshWaitingOnYou(now: later)
        #expect(Set(model.waitingOnYouSessionIDs) == ["a", "b"])

        model.snoozeWaitingOnYou(model.state.session(id: "a")!, now: later)
        model.dismissWaitingOnYou(model.state.session(id: "b")!, now: later)

        #expect(model.waitingOnYouSessionIDs.isEmpty)
        #expect(model.state.session(id: "b")?.isSessionEnded == false)
    }
}

@MainActor
@Suite(.serialized)
struct AppModelWaitingOnYouDiaryTests {
    @Test
    func writesOpenQuestionsIntoTodaysNoteOnceAfterNine() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("oi-diary-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let defaults = UserDefaults.standard
        defaults.set(dir.path, forKey: AppModel.waitingOnYouDiaryDirectoryKey)
        defaults.removeObject(forKey: AppModel.waitingOnYouDiaryLastDayKey)
        defaults.removeObject(forKey: AppModel.waitingOnYouDefaultsKey)
        defer {
            defaults.removeObject(forKey: AppModel.waitingOnYouDiaryDirectoryKey)
            defaults.removeObject(forKey: AppModel.waitingOnYouDiaryLastDayKey)
        }

        // Assigning `model.state` stamps the question with the wall clock, so
        // the evening has to lie after "now": use tomorrow's.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let asked = Date()
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: asked)!
        let early = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: tomorrow)!
        let evening = calendar.date(bySettingHour: 21, minute: 1, second: 0, of: tomorrow)!
        let day = calendar.dateComponents([.year, .month, .day], from: evening)
        let note = dir.appendingPathComponent(
            String(format: "%04d-%02d-%02d.md", day.year!, day.month!, day.day!)
        )
        try "## 随手记\n\n## 今日待办\n\n- [ ] 事情\n\n## 今日完成\n".write(to: note, atomically: true, encoding: .utf8)

        let model = AppModel()
        model.state = SessionState(sessions: [
            AgentSession(
                id: "q", title: "Claude · repo", tool: .claudeCode, phase: .completed,
                summary: "", updatedAt: asked,
                claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: "要不要合并？")
            ),
        ])
        model.refreshWaitingOnYou(now: asked)

        model.writeWaitingOnYouDiaryIfDue(now: early, calendar: calendar)
        #expect(try String(contentsOf: note, encoding: .utf8).contains("等你回复") == false)

        model.writeWaitingOnYouDiaryIfDue(now: evening, calendar: calendar)
        let written = try String(contentsOf: note, encoding: .utf8)
        #expect(written.contains("- [ ] Claude Code · repo：要不要合并？（等了 "), "\(written)")
        #expect(written.hasPrefix("## 随手记\n\n## 今日待办"))

        // Once per day: later ticks leave the note alone.
        try "## 今日待办\n".write(to: note, atomically: true, encoding: .utf8)
        model.writeWaitingOnYouDiaryIfDue(now: evening.addingTimeInterval(600), calendar: calendar)
        #expect(try String(contentsOf: note, encoding: .utf8) == "## 今日待办\n")
    }
}
