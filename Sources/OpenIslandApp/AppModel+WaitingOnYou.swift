import Foundation
import OpenIslandCore

/// "Waiting on you": sessions whose agent ended a turn by asking the user
/// something that is still unanswered after `WaitingOnYouTracker`'s threshold.
extension AppModel {
    static let waitingOnYouDefaultsKey = "feature.waitingOnYou.entries"
    private static let waitingOnYouTickInterval: Duration = .seconds(60)

    /// Sessions currently waiting on the user, oldest question first.
    var waitingOnYouSessions: [AgentSession] {
        waitingOnYouSessionIDs.compactMap { state.session(id: $0) }
    }

    func waitingOnYouAskedAt(_ session: AgentSession) -> Date? {
        waitingOnYouTracker.askedAt(sessionID: session.id)
    }

    func startWaitingOnYouTracking() {
        waitingOnYouTracker = Self.loadWaitingOnYouTracker()
        waitingOnYouTickTask?.cancel()
        waitingOnYouTickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.waitingOnYouTickInterval)
                guard let self else { return }
                self.refreshWaitingOnYou()
                self.ringWaitingOnYouReminderIfDue()
            }
        }
        refreshWaitingOnYou()
    }

    /// Reconciles the tracker with live state. Cheap enough to run on every
    /// state change; writes observed/persisted values only when they change.
    func refreshWaitingOnYou(now: Date = .now) {
        // State changes during init must not overwrite the persisted tracker
        // before it has been loaded.
        guard waitingOnYouTickTask != nil else { return }
        let before = waitingOnYouTracker
        waitingOnYouTracker.observe(state.sessions, now: now)
        if waitingOnYouTracker != before {
            persistWaitingOnYouTracker()
        }
        // Entries whose session is not (yet) in state never count toward the
        // badge until that session is back.
        let presentIDs = Set(state.sessions.map(\.id))
        let ids = waitingOnYouTracker.waitingSessionIDs(now: now).filter(presentIDs.contains)
        if ids != waitingOnYouSessionIDs {
            waitingOnYouSessionIDs = ids
        }
    }

    func snoozeWaitingOnYou(_ session: AgentSession, now: Date = .now) {
        waitingOnYouTracker.snooze(
            sessionID: session.id,
            until: WaitingOnYouTracker.nextMorning(after: now)
        )
        persistWaitingOnYouTracker()
        refreshWaitingOnYou(now: now)
    }

    /// Hides the current question only; the session itself stays alive.
    func dismissWaitingOnYou(_ session: AgentSession, now: Date = .now) {
        waitingOnYouTracker.dismiss(sessionID: session.id)
        persistWaitingOnYouTracker()
        refreshWaitingOnYou(now: now)
    }

    private func ringWaitingOnYouReminderIfDue(now: Date = .now) {
        let due = waitingOnYouTracker.takeSessionsDueForReminderSound(now: now)
        guard !due.isEmpty else { return }
        persistWaitingOnYouTracker()
        guard due.contains(where: waitingOnYouSessionIDs.contains) else { return }
        NotificationSoundService.playNotification(isMuted: isSoundMuted)
    }

    private func persistWaitingOnYouTracker() {
        guard let data = try? JSONEncoder().encode(waitingOnYouTracker) else { return }
        UserDefaults.standard.set(data, forKey: Self.waitingOnYouDefaultsKey)
    }

    private static func loadWaitingOnYouTracker() -> WaitingOnYouTracker {
        guard let data = UserDefaults.standard.data(forKey: waitingOnYouDefaultsKey),
              let tracker = try? JSONDecoder().decode(WaitingOnYouTracker.self, from: data)
        else {
            return WaitingOnYouTracker()
        }
        return tracker
    }
}
