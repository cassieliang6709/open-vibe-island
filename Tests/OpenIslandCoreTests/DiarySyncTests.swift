import Foundation
import Testing
@testable import OpenIslandCore

struct DiarySyncTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }()
    private var date: Date { at(9, 0) }

    private func at(_ hour: Int, _ minute: Int, day: Int = 27) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func makeSync(note: String?) throws -> (sync: DiarySync, url: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("diary-\(UUID().uuidString)")
        let url = directory.appendingPathComponent("2026-12/2026-12-27.md")
        if let note {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try Data(note.utf8).write(to: url)
        }
        return (DiarySync(directory: directory, calendar: calendar), url)
    }

    /// Runs one completion and returns the note afterwards.
    private func completing(_ title: String, in note: String) throws -> String {
        let (sync, url) = try makeSync(note: note)
        #expect(try sync.recordCompletion(title: title, on: date) == .added)
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    // MARK: Import

    @Test(arguments: [
        "**14:00–14:15** 三件套", "14:00-14:15 三件套", "14:00 ~ 14:15：三件套",
        "**14:00—14:15 三件套**", "14：00～14：15 三件套",
    ])
    func stripsALeadingTimeSlot(text: String) throws {
        let line = "- [ ] \(text)"
        let (sync, _) = try makeSync(note: "## 今日待办\n\(line)\n")
        let task = try #require(sync.todos(on: date).first)
        #expect(task.title == "三件套")
        #expect(task.startAt == at(14, 0))
        #expect(task.endAt == at(14, 15))
        #expect(task.diaryLine == line)
        #expect(task.day == "2026-12-27")
    }

    @Test(arguments: [
        "14:00 交作业", "19:00 前｜准备面试", "备战 14:00–15:00 的面试",
        "25:00–26:00 越界", "14:00–14:155 编号", "14:00–13:00 写反了",
    ])
    func leavesOtherTimesInTheTitle(text: String) throws {
        let (sync, _) = try makeSync(note: "## 今日待办\n- [ ] \(text)\n")
        let task = try #require(sync.todos(on: date).first)
        #expect(task.title == text)
        #expect(task.startAt == nil && task.endAt == nil)
    }

    @Test func readsSlotsThatReachMidnight() throws {
        let (sync, _) = try makeSync(note: "## 今日待办\n- [ ] 23:30–00:15 收尾\n- [ ] 23:00–24:00 复盘\n")
        let todos = sync.todos(on: date)
        #expect(todos.map(\.title) == ["收尾", "复盘"])
        #expect(todos.map(\.endAt) == [at(0, 15, day: 28), at(0, 0, day: 28)])
    }

    @Test func keepsTheSlotAsTitleWhenNothingFollows() throws {
        let (sync, _) = try makeSync(note: "## 今日待办\n- [ ] 14:00–14:15\n")
        #expect(sync.todos(on: date).first?.title == "14:00–14:15")
    }

    @Test func leavesOutQuestionsTheAppItselfListed() throws {
        let note = """
        ## 今日待办
        - [ ] 写周报

        \(WaitingOnYouDiary.blockHeading)
        - [ ] repo：要合并吗？（等了 2 小时）

        ### 晚上
        - [ ] 收衣服
        """
        let (sync, _) = try makeSync(note: note)
        #expect(sync.todos(on: date).map(\.title) == ["写周报", "收衣服"])
    }

    @Test func missingNoteIsASilentNoOp() throws {
        let (sync, url) = try makeSync(note: nil)
        #expect(sync.todos(on: date).isEmpty)
        #expect(try sync.recordCompletion(title: "A", on: date) == .noNote)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    // MARK: Write-back

    @Test func appendsToAnExistingSectionAndTouchesNothingElse() throws {
        let before = "---\ndate: x\n---\n\n## 随手记\n手写  \n\n\t- [ ] 不要动\n\n## 今日待办\n- [ ] A\n\n## 今日完成\n\n- 早饭\n"
        let after = "\n## 今日新知\n1. 尾部没有换行"
        #expect(try completing("A", in: before + after) == before + "- A\n" + after)
    }

    @Test func fillsAnEmptySection() throws {
        #expect(try completing("A", in: "## 今日完成\n\n## 随手记\nx\n") == "## 今日完成\n\n- A\n\n## 随手记\nx\n")
        #expect(try completing("A", in: "## 今日完成\n## 随手记\nx\n") == "## 今日完成\n\n- A\n\n## 随手记\nx\n")
        #expect(try completing("A", in: "## 今日完成") == "## 今日完成\n\n- A")
    }

    @Test func createsTheSectionRightAfterTheTodos() throws {
        #expect(
            try completing("A", in: "## 今日待办（执行版）\n- [ ] A\n\n## 随手记\n手写\n")
                == "## 今日待办（执行版）\n- [ ] A\n\n## 今日完成\n\n- A\n\n## 随手记\n手写\n"
        )
        #expect(try completing("A", in: "## 今日待办\n- [ ] A") == "## 今日待办\n- [ ] A\n\n## 今日完成\n\n- A\n")
    }

    @Test func continuesANumberedListWithNestedBullets() throws {
        let note = "## 今日完成\n\n1. 早饭\n2. 简历：\n   - 改完两版\n\n## 今日新知\n"
        #expect(
            try completing("A", in: note)
                == "## 今日完成\n\n1. 早饭\n2. 简历：\n   - 改完两版\n3. A\n\n## 今日新知\n"
        )
    }

    @Test func preservesCRLFAndInvalidBytes() throws {
        let (sync, url) = try makeSync(note: "")
        let head = Data([0xEF, 0xBB, 0xBF]) + Data("## 随手记\r\n".utf8) + Data([0xFF, 0xFE])
            + Data("\r\n\r\n## 今日完成\r\n\r\n- 早饭\r\n".utf8)
        let tail = Data("\r\n## 夜班\r\nx\n".utf8)
        try (head + tail).write(to: url)
        #expect(try sync.recordCompletion(title: "A", on: date) == .added)
        #expect(try Data(contentsOf: url) == head + Data("- A\r\n".utf8) + tail)
    }

    @Test func repeatedCompletionIsIdempotent() throws {
        let (sync, url) = try makeSync(note: "## 今日完成\n\n1. [x] 已有\n")
        #expect(try sync.recordCompletion(title: "已有", on: date) == .alreadyListed)
        #expect(try sync.recordCompletion(title: "A", on: date) == .added)
        let once = try Data(contentsOf: url)
        #expect(try sync.recordCompletion(title: "A", on: date) == .alreadyListed)
        #expect(try Data(contentsOf: url) == once)
    }

    @Test func seesEditsMadeAfterTheImport() throws {
        let (sync, url) = try makeSync(note: "## 今日待办\n- [ ] A\n")
        _ = sync.todos(on: date)
        let edited = "## 随手记\n刚写的\n\n## 今日待办\n- [ ] A\n- [ ] B\n"
        try Data(edited.utf8).write(to: url)
        _ = try sync.recordCompletion(title: "A", on: date)
        #expect(try Data(contentsOf: url) == Data((edited + "\n## 今日完成\n\n- A\n").utf8))
    }

    @Test(arguments: [
        "## 随手记\n只有这一节\n",
        "## 今日完成情况\n别的标题\n",
        "## 随手记\n```\n## 今日完成\n```\n",
        "## 随手记\n```\n没有关上\n\n## 今日完成\n\n- 早饭\n",
    ])
    func leavesTheNoteAloneWithoutASafePlace(note: String) throws {
        let (sync, url) = try makeSync(note: note)
        #expect(try sync.recordCompletion(title: "A", on: date) == .noSection)
        #expect(try Data(contentsOf: url) == Data(note.utf8))
    }

    @Test func headingsInsideCodeBlocksDoNotEndTheSection() throws {
        let note = "## 今日完成\n\n- 跑脚本\n```sh\n# 注释\nls\n```\n\n## 随手记\n"
        #expect(
            try completing("A", in: note)
                == "## 今日完成\n\n- 跑脚本\n```sh\n# 注释\nls\n```\n\n- A\n\n## 随手记\n"
        )
    }
}
