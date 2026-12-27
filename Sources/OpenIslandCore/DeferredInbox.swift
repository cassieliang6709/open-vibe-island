import Foundation

/// Interruptions held back during a focus block, one entry per session.
public struct DeferredInbox: Equatable, Sendable {
    public struct Item: Equatable, Sendable, Identifiable {
        public var sessionID: String
        public var kind: InterruptionKind
        /// When the latest event for this session arrived.
        public var receivedAt: Date
        /// When the first event for this session arrived; the summary
        /// shows how long a blocked session has waited.
        public var firstReceivedAt: Date

        public var id: String { sessionID }

        public init(sessionID: String, kind: InterruptionKind, receivedAt: Date, firstReceivedAt: Date? = nil) {
            self.sessionID = sessionID
            self.kind = kind
            self.receivedAt = receivedAt
            self.firstReceivedAt = firstReceivedAt ?? receivedAt
        }
    }

    private var itemsBySession: [String: Item] = [:]

    public init() {}

    public var isEmpty: Bool { itemsBySession.isEmpty }
    public var count: Int { itemsBySession.count }

    /// Records an event. A session keeps one entry: the highest-priority
    /// kind seen so far, stamped with the latest arrival time.
    public mutating func add(sessionID: String, kind: InterruptionKind, at date: Date) {
        guard var existing = itemsBySession[sessionID] else {
            itemsBySession[sessionID] = Item(sessionID: sessionID, kind: kind, receivedAt: date)
            return
        }
        if kind.priority > existing.kind.priority {
            existing.kind = kind
        }
        existing.receivedAt = max(existing.receivedAt, date)
        itemsBySession[sessionID] = existing
    }

    /// Permission > question > completion; oldest first within a kind.
    public var summary: [Item] {
        itemsBySession.values.sorted { lhs, rhs in
            if lhs.kind.priority != rhs.kind.priority {
                return lhs.kind.priority > rhs.kind.priority
            }
            if lhs.firstReceivedAt != rhs.firstReceivedAt {
                return lhs.firstReceivedAt < rhs.firstReceivedAt
            }
            return lhs.sessionID < rhs.sessionID
        }
    }

    /// Returns the ordered summary and empties the inbox.
    public mutating func drain() -> [Item] {
        let items = summary
        itemsBySession.removeAll()
        return items
    }
}
