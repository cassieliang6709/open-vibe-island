import Foundation
import Testing
@testable import OpenIslandCore

struct DailyNoteTodosTests {
    @Test func readsUncheckedTodosUnderHeadingOnly() {
        let note = """
        ## 随手记
        - [ ] not a todo section

        ## 今日待办

        - [ ] Write the report
        - [x] Already done
        * [ ] Star bullet
          + [ ] Nested plus bullet
        - [] malformed
        - plain bullet

        ### 睡前
        - [ ] Plug in the Mac

        ## 今日完成
        - [ ] after the section
        """
        #expect(DailyNoteTodos.parse(note) == [
            "Write the report",
            "Star bullet",
            "Nested plus bullet",
            "Plug in the Mac",
        ])
    }

    @Test func acceptsHeadingWithSuffixAndCRLF() {
        let note = "## 今日待办（14:00–19:00 执行版）\r\n- [ ] A\r\n- [ ] B  \r\n## 今日完成\r\n"
        #expect(DailyNoteTodos.parse(note) == ["A", "B"])
    }

    @Test func cleansInlineMarkdown() {
        let note = """
        ## 今日待办
        - [ ] **14:00–14:15** 学校三件套 `npm`
        - [ ] 复习（[[面试复习笔记|笔记]]）和 [[另一篇]]
        """
        #expect(DailyNoteTodos.parse(note) == [
            "14:00–14:15 学校三件套 npm",
            "复习（笔记）和 另一篇",
        ])
    }

    @Test func returnsEmptyWithoutHeading() {
        #expect(DailyNoteTodos.parse("- [ ] orphan").isEmpty)
    }

    @Test func relativePathUsesLocalDate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23)))
        #expect(DailyNoteTodos.relativePath(for: date, calendar: calendar) == "2026-03/2026-03-07.md")
    }

    @Test func loadsFromDirectoryAndToleratesMissingNote() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("daily-note-todos-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(DailyNoteTodos.load(from: dir, date: date).isEmpty)

        let url = dir.appendingPathComponent(DailyNoteTodos.relativePath(for: date))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "## 今日待办\n- [ ] Ship it\n".write(to: url, atomically: true, encoding: .utf8)
        #expect(DailyNoteTodos.load(from: dir, date: date) == ["Ship it"])
    }
}
