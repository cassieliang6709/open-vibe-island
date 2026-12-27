import Foundation
import OpenIslandCore

/// Focus mode (do not disturb): while a focus block runs or is paused, agent
/// interruptions are held in `deferredInbox` instead of opening the island
/// or playing a sound. When the block ends they show once as a summary.
extension AppModel {
    /// True exactly while the focus timer is enabled and a block is running
    /// or paused. Derived, so the timer and the mode never disagree.
    var isInFocusMode: Bool {
        focusTimerEnabled && FocusModePolicy.isFocusPhase(focusTimer.phase)
    }

    // MARK: - Holding interruptions

    /// Records `event` and returns true when focus mode holds it back.
    func deferInterruptionIfInFocusMode(_ event: AgentEvent, now: Date = .now) -> Bool {
        guard let kind = InterruptionKind(event: event),
              let sessionID = Self.interruptionSessionID(of: event),
              FocusModePolicy.decide(isInFocusMode: isInFocusMode, kind: kind) == .defer else {
            return false
        }
        deferredInbox.add(sessionID: sessionID, kind: kind, at: now)
        return true
    }

    private static func interruptionSessionID(of event: AgentEvent) -> String? {
        switch event {
        case let .permissionRequested(payload): payload.sessionID
        case let .questionAsked(payload): payload.sessionID
        case let .sessionCompleted(payload): payload.sessionID
        default: nil
        }
    }

    // MARK: - Closed island

    /// Right slot of the closed island; hidden in focus mode so only the
    /// task and countdown show.
    var closedPillRightSlotContent: IslandRightSlotContent? {
        guard !isInFocusMode else { return nil }
        return islandClosedRightSlotContent()
    }

    /// Waiting-on-you badge count for the closed island; zero in focus mode.
    var closedPillWaitingCount: Int {
        isInFocusMode ? 0 : waitingOnYouSessionIDs.count
    }

    // MARK: - End-of-focus summary

    /// Moves held interruptions into the summary. With `announce`, also
    /// plays one sound and opens the island; callers that already do both
    /// (time up) pass false.
    func flushDeferredInterruptions(announce: Bool) {
        let items = deferredInbox.drain().filter { state.session(id: $0.sessionID) != nil }
        guard !items.isEmpty else { return }
        focusSummaryItems = items
        guard announce else { return }
        NotificationSoundService.playNotification(isMuted: isSoundMuted)
        if notchStatus == .opened {
            refreshOverlayPlacementIfVisible()
        } else {
            notchOpen(reason: .notification, surface: .sessionList())
        }
    }

    /// Jumps to a summarized session and drops its row.
    func openFocusSummaryItem(_ item: DeferredInbox.Item) {
        focusSummaryItems.removeAll { $0.sessionID == item.sessionID }
        refreshOverlayPlacementIfVisible()
        guard let session = state.session(id: item.sessionID) else { return }
        jumpToSession(session)
    }

    /// The summary shows once: closing the island or starting the next
    /// block clears it.
    func dismissFocusSummary() {
        guard !focusSummaryItems.isEmpty else { return }
        focusSummaryItems = []
        refreshOverlayPlacementIfVisible()
    }
}
