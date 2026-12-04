import Foundation

/// Tracks sessions whose turn ended with the agent asking the user something
/// that the user never answered ("waiting on you").
///
/// The tracker is keyed by session id plus a signature of the final assistant
/// message, so snoozing or dismissing applies to one question only: when the
/// same session later finishes another turn with a new question, it is tracked
/// afresh. Any move away from `.completed` (the user replied) drops the entry.
public struct WaitingOnYouTracker: Equatable, Codable, Sendable {
    public struct Entry: Equatable, Codable, Sendable {
        /// Tail of the assistant message that asked the question.
        public var signature: String
        /// First time this question was seen with the session idle.
        public var askedAt: Date
        public var snoozedUntil: Date?
        public var isDismissed: Bool
        public var didPlayReminderSound: Bool

        public init(
            signature: String,
            askedAt: Date,
            snoozedUntil: Date? = nil,
            isDismissed: Bool = false,
            didPlayReminderSound: Bool = false
        ) {
            self.signature = signature
            self.askedAt = askedAt
            self.snoozedUntil = snoozedUntil
            self.isDismissed = isDismissed
            self.didPlayReminderSound = didPlayReminderSound
        }
    }

    public static let defaultWaitThreshold: TimeInterval = 15 * 60
    public static let defaultReminderSoundDelay: TimeInterval = 2 * 60 * 60

    public private(set) var entries: [String: Entry]

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    /// How long an entry survives while its session is absent from state.
    /// Sessions disappear briefly at launch (before registries restore) and
    /// for agents that are not persisted, so absence alone is not an answer.
    public static let absentEntryRetention: TimeInterval = 7 * 24 * 60 * 60

    /// Reconciles entries with the current sessions. Call on every state change.
    public mutating func observe(_ sessions: [AgentSession], now: Date) {
        let presentIDs = Set(sessions.map(\.id))
        var next = entries.filter { id, entry in
            !presentIDs.contains(id)
                && now.timeIntervalSince(entry.askedAt) < Self.absentEntryRetention
        }
        for session in sessions {
            guard let signature = Self.questionSignature(for: session) else {
                continue
            }
            if let existing = entries[session.id], existing.signature == signature {
                next[session.id] = existing
            } else {
                next[session.id] = Entry(signature: signature, askedAt: now)
            }
        }
        entries = next
    }

    /// Ids of sessions that have waited at least `threshold` and are neither
    /// snoozed nor dismissed, oldest question first.
    public func waitingSessionIDs(
        now: Date,
        threshold: TimeInterval = defaultWaitThreshold
    ) -> [String] {
        entries
            .filter { _, entry in Self.isSurfaced(entry, now: now, threshold: threshold) }
            .sorted { $0.value.askedAt < $1.value.askedAt }
            .map(\.key)
    }

    /// Ids of questions still open after `threshold`, snoozed ones included
    /// ("tomorrow" is still open), dismissed ones not. Oldest first.
    public func openSessionIDs(
        now: Date,
        threshold: TimeInterval = defaultWaitThreshold
    ) -> [String] {
        entries
            .filter { _, entry in
                !entry.isDismissed && now.timeIntervalSince(entry.askedAt) >= threshold
            }
            .sorted { $0.value.askedAt < $1.value.askedAt }
            .map(\.key)
    }

    /// Marks and returns sessions that crossed the reminder-sound delay while
    /// still surfaced. Each question rings at most once.
    public mutating func takeSessionsDueForReminderSound(
        now: Date,
        delay: TimeInterval = defaultReminderSoundDelay
    ) -> [String] {
        var due: [String] = []
        for (id, entry) in entries where !entry.didPlayReminderSound {
            guard Self.isSurfaced(entry, now: now, threshold: delay) else {
                continue
            }
            entries[id]?.didPlayReminderSound = true
            due.append(id)
        }
        return due.sorted()
    }

    public mutating func snooze(sessionID: String, until date: Date) {
        entries[sessionID]?.snoozedUntil = date
        // Ring again after the snooze if the question is still open.
        entries[sessionID]?.didPlayReminderSound = false
    }

    public mutating func dismiss(sessionID: String) {
        entries[sessionID]?.isDismissed = true
    }

    public func askedAt(sessionID: String) -> Date? {
        entries[sessionID]?.askedAt
    }

    /// Next local 9:00 strictly after `now`.
    public static func nextMorning(after now: Date, calendar: Calendar = .current) -> Date {
        let nineToday = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
        if nineToday > now {
            return nineToday
        }
        return calendar.date(byAdding: .day, value: 1, to: nineToday) ?? now.addingTimeInterval(86_400)
    }

    // MARK: - Detection

    static func isSurfaced(_ entry: Entry, now: Date, threshold: TimeInterval) -> Bool {
        if entry.isDismissed {
            return false
        }
        if let snoozedUntil = entry.snoozedUntil, now < snoozedUntil {
            return false
        }
        return now.timeIntervalSince(entry.askedAt) >= threshold
    }

    /// Non-nil when the session is idle after a turn whose final assistant
    /// message asks the user something.
    static func questionSignature(for session: AgentSession) -> String? {
        guard session.phase == .completed,
              !session.isSessionEnded,
              !session.isDemoSession,
              let message = session.completionAssistantMessageText,
              looksLikeQuestion(message)
        else {
            return nil
        }
        return String(message.trimmingCharacters(in: .whitespacesAndNewlines).suffix(160))
    }

    private static let trailingDecorations = CharacterSet(charactersIn: "*_`~>)）]】」』\"'\u{201D}\u{2019} ")
        .union(.whitespacesAndNewlines)

    private static let askingPhrases: [String] = [
        // Kept narrow on purpose: boilerplate sign-offs ("let me know if…")
        // and statement words ("是否通过") would flag every finished turn.
        "要不要", "你决定", "你来定", "确认一下", "选哪个", "选哪一个", "需不需要",
        "want me to", "should i", "would you like", "do you want", "shall i", "your call",
    ]

    /// Heuristic: the closing part of the message ends with a question mark or
    /// contains a phrase that hands a decision back to the user.
    public static func looksLikeQuestion(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: trailingDecorations)
        guard let last = trimmed.last else {
            return false
        }
        if last == "?" || last == "？" {
            return true
        }
        let tail = closingLines(of: trimmed).lowercased()
        return askingPhrases.contains { tail.contains($0) }
    }

    /// Last two non-empty lines: where agents put their hand-back question.
    private static func closingLines(of text: String) -> String {
        text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .suffix(2)
            .joined(separator: "\n")
    }
}
