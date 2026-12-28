import Foundation
import Observation
import OpenIslandCore
import os

private let taskBoardLog = Logger(subsystem: "app.openisland", category: "tasks")

/// Today's tasks as the notch panel shows them: one current task, the rest,
/// and the queue picked with "+". Views read this; they never touch
/// `TaskStore` or the daily note.
///
/// Without a store (previews, tests, or a database that cannot open) the
/// board stays empty and every action is a no-op.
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
    /// Minutes for tasks without a time slot; follows the setting.
    var fallbackMinutes = TaskBoard.defaultMinutes

    @ObservationIgnored private var store: TaskStore?
    @ObservationIgnored private var diary: DiarySync?
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var lineup = TaskLineup()
    @ObservationIgnored private var isImporting = false
    /// Last queued diary read or write. They run one after another, off the
    /// main thread; tests await it.
    @ObservationIgnored private(set) var diaryWork: Task<Void, Never>?
    @ObservationIgnored private var pendingDiaryWork = 0
    /// True while a finished task may not have reached the note yet.
    var hasPendingDiaryWork: Bool { pendingDiaryWork > 0 }
    /// Called after `current` may have changed.
    @ObservationIgnored var onReload: (() -> Void)?

    init(
        store: TaskStore? = nil,
        diary: DiarySync? = nil,
        calendar: Calendar = .current,
        now: @escaping () -> Date = { .now }
    ) {
        self.store = store
        self.diary = diary
        self.calendar = calendar
        self.now = now
        reload()
    }

    /// Opens the database at `storeURL` and loads today.
    func connect(storeURL: URL, diaryDirectory: URL) {
        do {
            store = try TaskStore(url: storeURL)
        } catch {
            taskBoardLog.error("Task store unavailable: \(error.localizedDescription, privacy: .public)")
            return
        }
        diary = DiarySync(directory: diaryDirectory, calendar: calendar)
        refresh()
    }

    var isConnected: Bool { store != nil }

    /// Minutes for "Start N min": every queued block plus the current one.
    var totalMinutes: Int {
        ([current].compactMap { $0 } + queue).reduce(0) { $0 + minutes(for: $1) }
    }

    /// The task's own time slot, else `fallbackMinutes`.
    func minutes(for task: TaskItem) -> Int {
        guard let start = task.startAt, let end = task.endAt, end > start else { return fallbackMinutes }
        return max(1, Int((end.timeIntervalSince(start) / 60).rounded()))
    }

    // MARK: - Actions

    /// Carries over unfinished tasks, reloads, and imports new diary todos in
    /// the background. Call it whenever the panel opens.
    func refresh() {
        perform("carry over") { _ = try $0.carryOverUnfinishedTasks(to: today) }
        importDiaryTodos()
    }

    func add(title: String) {
        _ = addTask(title: title)
    }

    /// Adds a task at the end of today; nil when blank or without a store.
    func addTask(title: String) -> TaskItem? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var added: TaskItem?
        perform("add") { added = try $0.addTasks([NewTask(title: trimmed, day: today)], by: .user).first }
        return added
    }

    /// Marks the task done, promotes the next queued one when it was current,
    /// and lists it in today's note.
    func complete(_ id: UUID) {
        var finished: TaskItem?
        perform("complete") { finished = try $0.complete(id, by: .user) }
        guard let finished else { return }
        recordInDiary(title: finished.title)
    }

    func enqueue(_ id: UUID) {
        lineup.enqueue(id)
        reload()
    }

    func clearQueue() {
        lineup.clearQueue()
        reload()
    }

    // MARK: - Focus blocks

    /// Makes `task` the only active task and opens its focus block.
    func beginBlock(task: TaskItem, minutes: Int, at start: Date) -> UUID? {
        var blockID: UUID?
        perform("begin block") { store in
            for other in try store.tasks(day: today, statuses: [.active]) where other.id != task.id {
                try store.reopen(other.id, by: .user)
            }
            try store.start(task.id, by: .user)
            blockID = try store.beginFocusBlock(
                taskID: task.id, title: task.title, plannedMinutes: minutes, at: start
            ).id
        }
        return blockID
    }

    func endBlock(_ id: UUID, outcome: FocusBlockOutcome, at end: Date) {
        perform("end block") { try $0.endFocusBlock(id, outcome: outcome, at: end) }
    }

    func openTask(id: UUID) -> TaskItem? {
        openTasks.first { $0.id == id }
    }

    func openTask(titled title: String) -> TaskItem? {
        openTasks.first { $0.title == title }
    }

    private var openTasks: [TaskItem] {
        [current].compactMap { $0 } + queue + upcoming
    }

    // MARK: - Loading

    private var today: String { TaskDay.string(for: now(), calendar: calendar) }

    private func perform(_ action: String, _ body: (TaskStore) throws -> Void) {
        guard let store else { return }
        do {
            try body(store)
        } catch {
            taskBoardLog.error("\(action, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        reload()
    }

    private func reload() {
        guard let store else { return }
        do {
            let tasks = try store.tasks(day: today, statuses: [.todo, .active, .done])
            let arrangement = lineup.arrange(tasks.filter { $0.status != .done })
            current = arrangement.current
            queue = arrangement.queue
            upcoming = arrangement.upcoming
            doneCount = tasks.count { $0.status == .done }
            dayBlocks = try finishedBlocks(in: store) + plannedBlocks()
        } catch {
            taskBoardLog.error("Reload failed: \(error.localizedDescription, privacy: .public)")
        }
        onReload?()
    }

    private func finishedBlocks(in store: TaskStore) throws -> [DayBlock] {
        let dayStart = calendar.startOfDay(for: now())
        // Look back far enough to catch a block that ran past midnight.
        return try store.focusBlocks(since: dayStart.addingTimeInterval(-12 * 3_600)).compactMap { block in
            guard block.outcome == .done, let end = block.endedAt, end > dayStart else { return nil }
            return DayBlock(
                id: block.id.uuidString,
                start: max(block.startedAt, dayStart),
                end: end,
                isPlanned: false
            )
        }
    }

    private func plannedBlocks() -> [DayBlock] {
        guard !queue.isEmpty else { return [] }
        var start = now()
        return ([current].compactMap { $0 } + queue).map { task in
            let end = start.addingTimeInterval(TimeInterval(minutes(for: task) * 60))
            defer { start = end }
            return DayBlock(id: "planned-\(task.id.uuidString)", start: start, end: end, isPlanned: true)
        }
    }

    // MARK: - Diary

    private func importDiaryTodos() {
        guard let store, let diary, !isImporting else { return }
        isImporting = true
        let date = now()
        enqueueDiaryWork {
            let todos = diary.todos(on: date)
            guard !todos.isEmpty else { return }
            try store.importDiaryTodos(todos)
        } completion: { [weak self] in
            self?.isImporting = false
            self?.reload()
        }
    }

    private func recordInDiary(title: String) {
        guard let diary else { return }
        let date = now()
        enqueueDiaryWork {
            let result = try diary.recordCompletion(title: title, on: date)
            if result == .noSection {
                taskBoardLog.notice("Today's note has no section for finished tasks; left it unchanged")
            }
        }
    }

    private func enqueueDiaryWork(
        _ work: @escaping @Sendable () throws -> Void,
        completion: @escaping @MainActor () -> Void = {}
    ) {
        let previous = diaryWork
        pendingDiaryWork += 1
        diaryWork = Task { @MainActor in
            await previous?.value
            await Task.detached(priority: .utility) {
                do {
                    try work()
                } catch {
                    taskBoardLog.error("Diary sync failed: \(error.localizedDescription, privacy: .public)")
                }
            }.value
            self.pendingDiaryWork -= 1
            completion()
        }
    }
}
