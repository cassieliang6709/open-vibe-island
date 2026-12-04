import Testing
@testable import OpenIslandApp

struct V6ClosedPillTests {
    @Test
    @MainActor
    func reportsRenderedWidthForPanelMorphing() {
        let macbookPill = V6ClosedPill(
            mode: .idle,
            label: nil,
            rightSlot: nil,
            layout: .macbook,
            height: 32,
            physicalNotchWidth: 224
        )
        let externalPill = V6ClosedPill(
            mode: .idle,
            label: nil,
            rightSlot: nil,
            layout: .external,
            height: 32
        )

        #expect(macbookPill.resolvedWidth == 312)
        #expect(externalPill.resolvedWidth == 70)
    }

    @Test
    @MainActor
    func waitingBadgeWidensExternalPillButNotMacbookPill() {
        let macbookPill = V6ClosedPill(
            mode: .idle,
            label: nil,
            rightSlot: .count(4),
            layout: .macbook,
            height: 32,
            physicalNotchWidth: 224,
            waitingCount: 2
        )
        let externalWithout = V6ClosedPill(
            mode: .idle,
            label: "personal-website",
            rightSlot: .count(4),
            layout: .external,
            height: 32
        )
        let externalWith = V6ClosedPill(
            mode: .idle,
            label: "personal-website",
            rightSlot: .count(4),
            layout: .external,
            height: 32,
            waitingCount: 2
        )

        #expect(macbookPill.resolvedWidth == 312)
        #expect(abs(externalWith.resolvedWidth - (externalWithout.resolvedWidth + 5 + WaitingOnYouBadge.intrinsicWidth(of: 2))) < 0.001)
    }
}
