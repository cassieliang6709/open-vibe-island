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
                self.writeWaitingOnYouDiaryIfDue()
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
        guard due.contains(where: waitingOnYouSessionIDs.contains), !isInFocusMode else { return }
        NotificationSoundService.playNotification(isMuted: isSoundMuted)
    }

    // MARK: - Nightly diary

    static let waitingOnYouDiaryLastDayKey = "feature.waitingOnYou.diaryLastWrittenDay"
    /// Optional override of the daily-notes folder (`defaults write`).
    static let waitingOnYouDiaryDirectoryKey = "feature.waitingOnYou.diaryDirectory"
    static let waitingOnYouDiaryHour = 21

    static var waitingOnYouDiaryDirectory: URL {
        if let custom = UserDefaults.standard.string(forKey: waitingOnYouDiaryDirectoryKey),
           !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents/Cassie Life Archive/06 日记", isDirectory: true)
    }

    /// Once a day from 21:00, lists still-open questions under today's
    /// `## 今日待办`. Skips days whose note does not exist yet rather than
    /// creating one.
    func writeWaitingOnYouDiaryIfDue(now: Date = .now, calendar: Calendar = .current) {
        guard calendar.component(.hour, from: now) >= Self.waitingOnYouDiaryHour else { return }
        let day = Self.diaryDayString(now, calendar: calendar)
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.waitingOnYouDiaryLastDayKey) != day else { return }

        let note = Self.waitingOnYouDiaryDirectory.appendingPathComponent("\(day).md")
        guard let text = try? String(contentsOf: note, encoding: .utf8) else { return }

        let items = waitingOnYouTracker.openSessionIDs(now: now).compactMap { id -> String? in
            guard let session = state.session(id: id),
                  let askedAt = waitingOnYouTracker.askedAt(sessionID: id) else { return nil }
            return WaitingOnYouDiary.itemLine(
                title: session.waitingOnYouTitle,
                question: session.waitingOnYouQuestionLine,
                waitedHours: Int(now.timeIntervalSince(askedAt) / 3_600)
            )
        }
        if let merged = WaitingOnYouDiary.merge(note: text, items: items) {
            do {
                try merged.write(to: note, atomically: true, encoding: .utf8)
            } catch {
                return
            }
        }
        defaults.set(day, forKey: Self.waitingOnYouDiaryLastDayKey)
    }

    private static func diaryDayString(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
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
