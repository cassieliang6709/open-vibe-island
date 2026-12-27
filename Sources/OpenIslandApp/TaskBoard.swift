import Foundation
import Observation
import OpenIslandCore

/// Today's tasks as the notch panel shows them: one current task, the rest,
/// and the queue picked with "+". Views read this; they never touch
/// `TaskStore` or the daily note.
@MainActor
@Observable
final class TaskBoard {
    static let defaultMinutes = 25

    /// One filled or planned segment of the day band.
    struct DayBlock: Equatable, Identifiable {
        var id: String
        var start: Date
        var end: Date
        var isPlanned: Bool
    }

    /// The task shown large at the top: the active one, else the first open one.
    private(set) var current: TaskItem?
    /// Open tasks after `current`, in order, without queued ones.
    private(set) var upcoming: [TaskItem] = []
    /// Tasks picked with "+", in pick order. They run after `current`.
    private(set) var queue: [TaskItem] = []
    /// Finished focus blocks today, plus planned ones while a queue exists.
    private(set) var dayBlocks: [DayBlock] = []
    private(set) var doneCount = 0

    /// Minutes for "Start N min": every queued block plus the current one.
    var totalMinutes: Int {
        ([current].compactMap { $0 } + queue).reduce(0) { $0 + minutes(for: $1) }
    }

    /// The task's own time slot, else `defaultMinutes`.
    func minutes(for task: TaskItem) -> Int {
        guard let start = task.startAt, let end = task.endAt, end > start else { return Self.defaultMinutes }
        return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
    }

    func refresh() {}
    func add(title: String) {}
    func complete(_ id: UUID) {}
    func enqueue(_ id: UUID) {}
    func clearQueue() {}
}
