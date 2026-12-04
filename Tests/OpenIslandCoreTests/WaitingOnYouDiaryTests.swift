import Testing
@testable import OpenIslandCore

struct WaitingOnYouDiaryTests {
    private let note = """
    ---
    date: "2026-12-04"
    ---

    ## 随手记

    手打的内容

    ## 今日待办（14:00–19:00 执行版）

    - [ ] 学校三件套

    ### 睡前
    - [ ] Mac 插电

    ## 今日完成
    """

    @Test func appendsBlockAtEndOfTodoSection() throws {
        let merged = try #require(WaitingOnYouDiary.merge(note: note, items: ["- [ ] A"]))
        #expect(merged.contains("- [ ] Mac 插电\n\n### 等你回复（Open Island）\n- [ ] A\n\n## 今日完成"))
        #expect(merged.contains("## 随手记\n\n手打的内容\n"))
    }

    @Test func replacesExistingBlockWithoutDuplicating() throws {
        let first = try #require(WaitingOnYouDiary.merge(note: note, items: ["- [ ] A"]))
        let second = try #require(WaitingOnYouDiary.merge(note: first, items: ["- [ ] B"]))
        #expect(!second.contains("- [ ] A"))
        #expect(second.components(separatedBy: WaitingOnYouDiary.blockHeading).count == 2)
        #expect(WaitingOnYouDiary.merge(note: second, items: ["- [ ] B"]) == nil)
    }

    @Test func removesBlockWhenNothingIsOpen() throws {
        let first = try #require(WaitingOnYouDiary.merge(note: note, items: ["- [ ] A"]))
        let cleared = try #require(WaitingOnYouDiary.merge(note: first, items: []))
        #expect(!cleared.contains(WaitingOnYouDiary.blockHeading))
        #expect(cleared == note)
    }

    @Test func leavesNotesWithoutTodoSectionAlone() {
        #expect(WaitingOnYouDiary.merge(note: "## 随手记\n", items: ["- [ ] A"]) == nil)
        #expect(WaitingOnYouDiary.merge(note: note, items: []) == nil)
    }

    @Test func formatsItemLine() {
        #expect(
            WaitingOnYouDiary.itemLine(title: "Claude · repo", question: "要不要合并？", waitedHours: 3)
                == "- [ ] Claude · repo：要不要合并？（等了 3 小时）"
        )
    }
}
