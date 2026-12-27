import CoreGraphics
import Testing
@testable import OpenIslandApp

struct FocusPillContentTests {
    @Test func dropsLeadingScheduleFromDailyNoteTodos() {
        #expect(FocusPillContent.compactTask("14:00–14:15 学校三件套") == "学校三件套")
        #expect(FocusPillContent.compactTask("9:00-9:30 Email") == "Email")
        #expect(FocusPillContent.compactTask("Write 14:00–15:00 notes") == "Write 14:00–15:00 notes")
        #expect(FocusPillContent.compactTask("14:00–14:15") == "14:00–14:15")
    }

    @Test func focusWidensTheNotchedHitArea() {
        let focus = FocusPillContent(task: "Email", phase: .paused(remaining: 60), timeUpText: "Done?")
        let width = OverlayPanelController.closedPanelWidth(
            notchWidth: 200,
            isNotchedDisplay: true,
            notchStatus: .closed,
            focus: focus
        )
        let expected: CGFloat = 200 + FocusPillContent.macbookMinWingWidth * 2
        #expect(width == expected)
    }

    @Test func notchedWingGrowsToFitALongTask() {
        let short = FocusPillContent(task: "Email", phase: .paused(remaining: 60), timeUpText: "Done?")
        let long = FocusPillContent(
            task: "发消息两件：世界银行实习回复、NUworks 中期自评",
            phase: .paused(remaining: 60),
            timeUpText: "Done?"
        )
        #expect(short.macbookWingWidth(pad: 16, waitingCount: 0) == FocusPillContent.macbookMinWingWidth)
        #expect(long.macbookWingWidth(pad: 16, waitingCount: 0) > FocusPillContent.macbookMinWingWidth)
        #expect(long.macbookWingWidth(pad: 16, waitingCount: 0) <= FocusPillContent.macbookTaskMaxWidth + 5 + 16)
    }

    @Test func longTaskWingStaysInsideTheOpenedIsland() {
        let long = FocusPillContent(
            task: String(repeating: "很长的任务名字", count: 10),
            phase: .running(endsAt: .distantFuture),
            timeUpText: "Done?"
        )
        let wing = V6ClosedPill.macbookWingWidth(focus: long, waitingCount: 0, notchWidth: 189)
        #expect(wing * 2 + 189 <= V6ClosedPill.maxMacbookPillWidth)
        #expect(V6ClosedPill.macbookWingWidth(focus: nil, waitingCount: 0, notchWidth: 189) == 44)
    }
}
