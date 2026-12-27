import Foundation

/// Remembers which finished turns the user has already looked at, and since
/// when each open request has been waiting.
///
/// A turn is new when its session was seen working and then stopped, or when
/// a stopped session shows a reply that was not there before (it finished
/// while the app was closed).
public struct SessionAttentionLog: Equatable, Codable, Sendable {
    enum Status: String, Codable {
        case active
        case unseen
        case seen
    }

    struct Entry: Equatable, Codable {
        var status: Status
        /// Start of the reply that ended the turn; empty while working.
        var reply: String
        var changedAt: Date
    }

    struct Request: Equatable, Codable {
        var id: UUID?
        var since: Date
    }

    /// Sessions that disappear come back after a restart, so their entries
    /// outlive them for a while.
    static let absentEntryRetention: TimeInterval = 7 * 24 * 60 * 60

    /// Turns that ended before this moment count as seen, so the first launch
    /// does not report a day's worth of old work.
    let trackingStartedAt: Date
    private(set) var entries: [String: Entry] = [:]
    private(set) var requests: [String: Request] = [:]

    public init(trackingStartedAt: Date) {
        self.trackingStartedAt = trackingStartedAt
    }

    /// Reconciles the log with the current sessions. Call on every state change.
    public mutating func observe(_ sessions: [AgentSession], now: Date) {
        let live = Dictionary(grouping: sessions.filter { !$0.isSessionEnded }, by: \.attentionKey)
        for (key, members) in live {
            if members.contains(where: { $0.phase != .completed }) {
                setStatus(.active, reply: "", for: key, now: now)
            } else if let latest = members.max(by: { $0.updatedAt < $1.updatedAt }) {
                recordFinish(of: latest, key: key, now: now)
            }
        }
        entries = entries.filter { key, entry in
            live[key] != nil || now.timeIntervalSince(entry.changedAt) < Self.absentEntryRetention
        }
        updateRequests(sessions)
    }

    public mutating func markSeen(_ session: AgentSession, now: Date) {
        let key = session.attentionKey
        guard let entry = entries[key], entry.status == .unseen else { return }
        setStatus(.seen, reply: entry.reply, for: key, now: now)
    }

    public func isUnseen(_ session: AgentSession) -> Bool {
        session.phase == .completed
            && !session.isSessionEnded
            && entries[session.attentionKey]?.status == .unseen
    }

    /// When the open request arrived; later activity in the session does not
    /// push it back.
    public func waitingSince(_ session: AgentSession) -> Date {
        requests[session.id]?.since ?? session.updatedAt
    }

    // MARK: - Transitions

    private mutating func recordFinish(of session: AgentSession, key: String, now: Date) {
        let reply = Self.replyFingerprint(of: session)
        let finishedBeforeTracking = session.updatedAt <= trackingStartedAt

        switch entries[key]?.status {
        case .active:
            setStatus(finishedBeforeTracking ? .seen : .unseen, reply: reply, for: key, now: now)
        case .unseen:
            setStatus(.unseen, reply: reply, for: key, now: now)
        case .seen:
            guard let entry = entries[key], !reply.isEmpty,
                  !Self.isSameReply(entry.reply, reply),
                  session.updatedAt > entry.changedAt else { return }
            setStatus(.unseen, reply: reply, for: key, now: now)
        case nil:
            // No reply means the session was only opened. A pending tool means
            // it was discovered mid-turn.
            guard !reply.isEmpty, session.currentToolName?.isEmpty ?? true else { return }
            setStatus(finishedBeforeTracking ? .seen : .unseen, reply: reply, for: key, now: now)
        }
    }

    private mutating func setStatus(_ status: Status, reply: String, for key: String, now: Date) {
        guard var entry = entries[key], entry.status == status else {
            entries[key] = Entry(status: status, reply: reply, changedAt: now)
            return
        }
        guard entry.reply != reply else { return }
        entry.reply = reply
        entries[key] = entry
    }

    private mutating func updateRequests(_ sessions: [AgentSession]) {
        var next: [String: Request] = [:]
        for session in sessions where session.phase.requiresAttention {
            let requestID = session.permissionRequest?.id ?? session.questionPrompt?.id
            if let existing = requests[session.id], existing.id == requestID {
                next[session.id] = existing
            } else {
                next[session.id] = Request(id: requestID, since: session.updatedAt)
            }
        }
        requests = next
    }

    // MARK: - Reply comparison

    private static let fingerprintLength = 120
    private static let minimumSharedPrefix = 40

    /// Sources disagree on length and line breaks (hooks send the full text,
    /// transcripts 140 characters, Orca 200), so compare a normalized start.
    static func replyFingerprint(of session: AgentSession) -> String {
        session.completionAssistantMessageText.map(replyFingerprint(ofMessage:)) ?? ""
    }

    static func replyFingerprint(ofMessage message: String) -> String {
        let collapsed = message.prefix(fingerprintLength * 4)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "… "))
        return String(collapsed.prefix(fingerprintLength))
    }

    static func isSameReply(_ lhs: String, _ rhs: String) -> Bool {
        if lhs == rhs { return true }
        let (short, long) = lhs.count < rhs.count ? (lhs, rhs) : (rhs, lhs)
        return short.count >= minimumSharedPrefix && long.hasPrefix(short)
    }
}

extension AgentSession {
    /// One Orca chat can reach us through hooks, a transcript and Orca's own
    /// list under different ids; they share one entry.
    var attentionKey: String {
        orcaReference.map { Self.orcaListedIDPrefix + $0 } ?? id
    }
}
