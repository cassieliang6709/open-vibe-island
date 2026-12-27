import Foundation
import Testing
@testable import OpenIslandCore

struct SessionResultLineTests {
    @Test(arguments: [
        // Greeting, then a heading, then the result.
        ("好的！\n\n## 改动说明\n\n已经把登录页的按钮改成**黑底白字**，移动端也同步了。\n\n- 改了 `Button.swift`",
         "已经把登录页的按钮改成黑底白字，移动端也同步了"),
        // Acknowledgement glued to the result.
        ("好的，缓存过期的问题修好了。下面是细节：\n1. 加了时间戳", "缓存过期的问题修好了"),
        // The first sentence is a plan; the result comes later.
        ("我先看了一下日志。\n\n原因是数据库连接池只有 5 个连接，高峰期不够用。",
         "原因是数据库连接池只有 5 个连接，高峰期不够用"),
        // A labelled conclusion wins, without the label.
        ("**结论：** 三个方案里第二个最省钱。\n\n| 方案 | 价格 |\n|---|---|\n| A | 10 |",
         "三个方案里第二个最省钱"),
        // Lead-in ending in a colon is skipped for the first item.
        ("改动如下：\n\n- 新增了导出 CSV 的按钮\n- 更新了 [使用说明](https://example.com/doc)",
         "新增了导出 CSV 的按钮"),
        // Only a question: still worth showing.
        ("要不要我把旧接口也一起删掉？", "要不要我把旧接口也一起删掉？"),
        // A result further down must not replace a good opening sentence.
        ("年度回顾移到了作品库顶部。代码已写入文件，还没有编译。", "年度回顾移到了作品库顶部"),
        // Numbered bold questions are headings; closing quotes stay attached.
        ("**1. 为什么会慢？**\n他说「先等等。」然后走了。", "他说「先等等。」"),
        // Hard-wrapped Chinese joins without a space.
        ("测试全部通过，\n可以合并。", "测试全部通过，可以合并"),
    ])
    func chineseReplies(reply: String, expected: String) {
        #expect(SessionResultLine.make(from: reply) == expected)
    }

    @Test(arguments: [
        ("Great question!\n\n# Summary\n\nI fixed the crash in `SessionStore.load()` by checking for an empty file. All 212 tests pass.",
         "I fixed the crash in SessionStore.load() by checking for an empty file"),
        ("Here's what I found:\n\n1. **Root cause** — the retry loop never resets `attempt_count`.\n2. The fix is one line.",
         "Root cause — the retry loop never resets attempt_count"),
        ("Done. The release build is now 14 MB smaller, e.g. the debug symbols are gone.",
         "The release build is now 14 MB smaller, e.g. the debug symbols are gone"),
        ("✅ All checks passed on v1.2.3!", "All checks passed on v1.2.3!"),
        ("```bash\nswift test\n```\n\nThe suite failed: 2 of 40 tests time out.", "The suite failed: 2 of 40 tests time out"),
        ("The config lives in *two* places.\nIt has always been that way.", "The config lives in two places"),
        ("I'll start with the parser. Then I added a lexer for `**` globs.", "Then I added a lexer for ** globs"),
        ("TL;DR: keep SQLite.", "keep SQLite"),
        ("> Tests are\n> passing again.", "Tests are passing again"),
    ])
    func englishReplies(reply: String, expected: String) {
        #expect(SessionResultLine.make(from: reply) == expected)
    }

    @Test
    func handlesPreviewsCollapsedToOneLineOrCutShort() {
        #expect(
            SessionResultLine.make(from: "## Summary The build is fixed. - Updated `Package.swift` - Remo…")
                == "Summary The build is fixed"
        )
        #expect(SessionResultLine.make(from: "已经改好**三个文") == "已经改好三个文")
        #expect(SessionResultLine.make(from: "Added the script:\n```sh\nrm -rf build") == "Added the script")
    }

    @Test
    func fallsBackToAHeadingWhenThereIsNoSentence() {
        #expect(SessionResultLine.make(from: "你好！\n\n## 部署步骤\n\n```\nmake deploy\n```") == "部署步骤")
    }

    @Test(arguments: ["", "  \n\n ", "---", "好的！", "```swift\nlet a = 1\n```", "| a | b |\n|---|---|", "No response requested."])
    func returnsNilWhenNothingIsWorthShowing(reply: String) {
        #expect(SessionResultLine.make(from: reply) == nil)
    }

    @Test
    func neverTruncatesAndNeverContainsLineBreaks() throws {
        let long = "已完成" + String(repeating: "很长的说明", count: 80)
        #expect(SessionResultLine.make(from: long) == long)
        let line = try #require(SessionResultLine.make(from: "Fixed the\nflaky\ntest"))
        #expect(line == "Fixed the flaky test")
    }
}
