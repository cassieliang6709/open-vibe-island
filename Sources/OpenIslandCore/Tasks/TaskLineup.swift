import Foundation

/// Decides which open task is current, which are queued, and which wait
/// below. Holds only IDs; the tasks themselves come from `TaskStore`.
public struct TaskLineup: Equatable, Sendable {
    public struct Arrangement: Equatable, Sendable {
        public var current: TaskItem?
        public var queue: [TaskItem] = []
        public var upcoming: [TaskItem] = []
    }

    private var currentID: UUID?
    private var queuedIDs: [UUID] = []
    /// The current task came from the queue, so it keeps its place even when
    /// other tasks sort before it.
    private var isPromoted = false

    public init() {}

    public mutating func enqueue(_ id: UUID) {
        guard id != currentID, !queuedIDs.contains(id) else { return }
        queuedIDs.append(id)
    }

    public mutating func clearQueue() {
        queuedIDs = []
    }

    /// Arranges `open` (unfinished tasks in list order). Once the current
    /// task is gone from it, the head of the queue takes its place.
    public mutating func arrange(_ open: [TaskItem]) -> Arrangement {
        let byID = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0) })
        queuedIDs.removeAll { byID[$0] == nil }
        chooseCurrent(from: open)
        queuedIDs.removeAll { $0 == currentID }
        return Arrangement(
            current: currentID.flatMap { byID[$0] },
            queue: queuedIDs.compactMap { byID[$0] },
            upcoming: open.filter { $0.id != currentID && !queuedIDs.contains($0.id) }
        )
    }

    private mutating func chooseCurrent(from open: [TaskItem]) {
        if let active = open.first(where: { $0.status == .active }) {
            currentID = active.id
            return
        }
        let isStillOpen = open.contains { $0.id == currentID }
        if isStillOpen, isPromoted || !queuedIDs.isEmpty { return }
        if let next = queuedIDs.first {
            currentID = next
            isPromoted = true
            return
        }
        currentID = open.first?.id
        isPromoted = false
    }
}
