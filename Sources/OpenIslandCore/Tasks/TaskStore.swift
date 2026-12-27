import Foundation

/// The shared task table behind the notch and the tasks MCP server.
///
/// Both processes open the same `tasks.sqlite`; every write runs in an
/// immediate transaction and appends a row to `events`. Rules enforced here,
/// not in callers:
/// - AI-added tasks start as `pendingReview`; only the user can accept them.
/// - Nobody deletes tasks; AI and user alike mark them `skipped`.
public final class TaskStore: @unchecked Sendable {
    private let connection: SQLiteConnection
    private let lock = NSLock()
    private let now: @Sendable () -> Date

    public static func defaultURL(fileManager: FileManager = .default) -> URL {
        let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("OpenIsland/tasks.sqlite")
    }

    public init(url: URL = TaskStore.defaultURL(), now: @escaping @Sendable () -> Date = Date.init) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        connection = try SQLiteConnection(path: url.path)
        self.now = now
        try TaskStoreSchema.migrate(connection)
    }

    // MARK: Reading

    public func tasks(day: String? = nil, statuses: Set<TaskStatus>? = nil) throws -> [TaskItem] {
        var clauses: [String] = []
        var values: [SQLiteValue] = []
        if let day {
            clauses.append("day = ?")
            values.append(.text(day))
        }
        if let statuses, !statuses.isEmpty {
            let sorted = statuses.map(\.rawValue).sorted()
            clauses.append("status IN (\(sorted.map { _ in "?" }.joined(separator: ",")))")
            values.append(contentsOf: sorted.map { .text($0) })
        }
        let filter = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let sql = "SELECT \(Self.taskColumns) FROM tasks \(filter) ORDER BY day, sort_order, created_at"
        return try locked { try connection.query(sql, values, map: Self.task(from:)) }
    }

    public func task(id: UUID) throws -> TaskItem {
        try locked { try fetch(id) }
    }

    public func events(taskID: UUID? = nil, limit: Int = 200) throws -> [TaskEvent] {
        let filter = taskID == nil ? "" : "WHERE task_id = ?"
        let values: [SQLiteValue] = taskID.map { [.text($0.uuidString)] } ?? []
        let sql = "SELECT id, task_id, actor, action, detail, at FROM events \(filter) ORDER BY id DESC LIMIT \(limit)"
        return try locked {
            try connection.query(sql, values) { row in
                TaskEvent(
                    id: row.int(0),
                    taskID: row.optionalText(1).flatMap(UUID.init(uuidString:)),
                    actor: TaskActor(rawValue: row.text(2)) ?? .user,
                    action: row.text(3),
                    detail: row.optionalText(4),
                    at: row.date(5)
                )
            }
        }
    }

    // MARK: Adding

    /// Adds tasks at the end of their day. Items whose `diaryLine` already
    /// exists for that day are skipped, so diary imports can rerun safely.
    @discardableResult
    public func addTasks(_ items: [NewTask], by actor: TaskActor) throws -> [TaskItem] {
        for item in items {
            try Self.validate(item)
        }
        return try write {
            var added: [TaskItem] = []
            for item in items {
                if let line = item.diaryLine, try diaryLineExists(line, day: item.day) {
                    continue
                }
                let task = try insert(item, by: actor)
                try log(task.id, actor, "add", task.title)
                added.append(task)
            }
            return added
        }
    }

    // MARK: Changing

    /// Moves an AI-proposed task into the user's list.
    @discardableResult
    public func accept(_ id: UUID, by actor: TaskActor) throws -> TaskItem {
        guard !actor.isAI else {
            throw TaskStoreError.notAllowed("only the user can accept AI-proposed tasks")
        }
        return try transition(id, to: .todo, by: actor, action: "accept", allowedFrom: [.pendingReview])
    }

    @discardableResult
    public func start(_ id: UUID, by actor: TaskActor) throws -> TaskItem {
        try transition(id, to: .active, by: actor, action: "start", allowedFrom: [.todo, .active])
    }

    @discardableResult
    public func complete(_ id: UUID, by actor: TaskActor) throws -> TaskItem {
        try transition(id, to: .done, by: actor, action: "complete", allowedFrom: [.todo, .active, .done])
    }

    /// The only way to drop a task; there is no delete.
    @discardableResult
    public func skip(_ id: UUID, by actor: TaskActor) throws -> TaskItem {
        try transition(
            id, to: .skipped, by: actor, action: "skip",
            allowedFrom: [.pendingReview, .todo, .active, .skipped]
        )
    }

    /// Puts a started or finished task back on the list (e.g. "还没" or undo).
    @discardableResult
    public func reopen(_ id: UUID, by actor: TaskActor) throws -> TaskItem {
        guard !actor.isAI else {
            throw TaskStoreError.notAllowed("only the user can reopen tasks")
        }
        return try transition(id, to: .todo, by: actor, action: "reopen", allowedFrom: [.active, .done, .skipped])
    }

    @discardableResult
    public func updateTask(_ id: UUID, _ patch: TaskPatch, by actor: TaskActor) throws -> TaskItem {
        if let title = patch.title, title.trimmingCharacters(in: .whitespaces).isEmpty {
            throw TaskStoreError.invalidInput("title is empty")
        }
        return try write {
            var task = try fetch(id)
            if let title = patch.title { task.title = title.trimmingCharacters(in: .whitespaces) }
            if let notes = patch.notes { task.notes = notes.isEmpty ? nil : notes }
            if let order = patch.sortOrder { task.sortOrder = order }
            try connection.run(
                "UPDATE tasks SET title = ?, notes = ?, sort_order = ?, updated_at = ? WHERE id = ?",
                [.text(task.title), .optionalText(task.notes), .int(Int64(task.sortOrder)),
                 .optionalDate(now()), .text(id.uuidString)]
            )
            try log(id, actor, "update", task.title)
            return try fetch(id)
        }
    }

    /// Sets the planned time span. Returns other tasks on the same day whose
    /// span overlaps; the schedule is still saved so the caller decides.
    @discardableResult
    public func schedule(_ id: UUID, start: Date, minutes: Int, by actor: TaskActor) throws -> [TaskItem] {
        guard minutes > 0 else { throw TaskStoreError.invalidInput("minutes must be positive") }
        let end = start.addingTimeInterval(TimeInterval(minutes * 60))
        return try write {
            let task = try fetch(id)
            try connection.run(
                "UPDATE tasks SET start_at = ?, end_at = ?, updated_at = ? WHERE id = ?",
                [.optionalDate(start), .optionalDate(end), .optionalDate(now()), .text(id.uuidString)]
            )
            try log(id, actor, "schedule", "\(Int(start.timeIntervalSince1970))+\(minutes)m")
            return try connection.query(
                """
                SELECT \(Self.taskColumns) FROM tasks
                WHERE day = ? AND id != ? AND status NOT IN ('done', 'skipped')
                  AND start_at < ? AND end_at > ?
                ORDER BY start_at
                """,
                [.text(task.day), .text(id.uuidString), .optionalDate(end), .optionalDate(start)],
                map: Self.task(from:)
            )
        }
    }

    @discardableResult
    public func setReminder(_ id: UUID, at date: Date?, by actor: TaskActor) throws -> TaskItem {
        try write {
            _ = try fetch(id)
            try connection.run(
                "UPDATE tasks SET remind_at = ?, updated_at = ? WHERE id = ?",
                [.optionalDate(date), .optionalDate(now()), .text(id.uuidString)]
            )
            try log(id, actor, "remind", date.map { "\(Int($0.timeIntervalSince1970))" })
            return try fetch(id)
        }
    }

    /// Records the Reminders.app identifier after a sync; not logged as a user action.
    public func setReminderID(_ id: UUID, _ reminderID: String?) throws {
        try write {
            _ = try fetch(id)
            try connection.run(
                "UPDATE tasks SET reminder_id = ? WHERE id = ?",
                [.optionalText(reminderID), .text(id.uuidString)]
            )
        }
    }

    // MARK: Focus blocks

    @discardableResult
    public func beginFocusBlock(taskID: UUID?, title: String, plannedMinutes: Int, at start: Date) throws -> FocusBlockRecord {
        let record = FocusBlockRecord(
            id: UUID(), taskID: taskID, title: title,
            startedAt: start, plannedMinutes: plannedMinutes, endedAt: nil, outcome: nil
        )
        try write {
            try connection.run(
                "INSERT INTO focus_blocks (id, task_id, title, started_at, planned_minutes) VALUES (?, ?, ?, ?, ?)",
                [.text(record.id.uuidString), .optionalText(taskID?.uuidString), .text(title),
                 .optionalDate(start), .int(Int64(plannedMinutes))]
            )
        }
        return record
    }

    public func endFocusBlock(_ id: UUID, outcome: FocusBlockOutcome, at end: Date) throws {
        try write {
            try connection.run(
                "UPDATE focus_blocks SET ended_at = ?, outcome = ? WHERE id = ?",
                [.optionalDate(end), .text(outcome.rawValue), .text(id.uuidString)]
            )
            guard connection.changes == 1 else {
                throw TaskStoreError.invalidInput("focus block \(id.uuidString) not found")
            }
        }
    }

    public func focusBlocks(since start: Date) throws -> [FocusBlockRecord] {
        try locked {
            try connection.query(
                """
                SELECT id, task_id, title, started_at, planned_minutes, ended_at, outcome
                FROM focus_blocks WHERE started_at >= ? ORDER BY started_at
                """,
                [.optionalDate(start)]
            ) { row in
                FocusBlockRecord(
                    id: UUID(uuidString: row.text(0)) ?? UUID(),
                    taskID: row.optionalText(1).flatMap(UUID.init(uuidString:)),
                    title: row.text(2),
                    startedAt: row.date(3),
                    plannedMinutes: Int(row.int(4)),
                    endedAt: row.optionalDate(5),
                    outcome: row.optionalText(6).flatMap(FocusBlockOutcome.init(rawValue:))
                )
            }
        }
    }

    // MARK: Internals

    private static let taskColumns = """
        id, title, notes, status, source, day, start_at, end_at, remind_at,
        sort_order, diary_line, reminder_id, created_at, updated_at, done_at
        """

    private static func task(from row: SQLiteRow) throws -> TaskItem {
        guard let id = UUID(uuidString: row.text(0)),
              let status = TaskStatus(rawValue: row.text(3)),
              let source = TaskActor(rawValue: row.text(4)) else {
            throw TaskStoreError.sqlite("corrupt task row \(row.text(0))")
        }
        return TaskItem(
            id: id, title: row.text(1), notes: row.optionalText(2), status: status,
            source: source, day: row.text(5), startAt: row.optionalDate(6),
            endAt: row.optionalDate(7), remindAt: row.optionalDate(8),
            sortOrder: Int(row.int(9)), diaryLine: row.optionalText(10),
            reminderID: row.optionalText(11), createdAt: row.date(12),
            updatedAt: row.date(13), doneAt: row.optionalDate(14)
        )
    }

    private static func validate(_ item: NewTask) throws {
        guard !item.title.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw TaskStoreError.invalidInput("title is empty")
        }
        guard TaskDay.isValid(item.day) else {
            throw TaskStoreError.invalidInput("day must be yyyy-MM-dd, got \(item.day)")
        }
    }

    private func locked<T>(_ body: () throws -> T) throws -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func write<T>(_ body: () throws -> T) throws -> T {
        try locked { try connection.transaction(body) }
    }

    private func fetch(_ id: UUID) throws -> TaskItem {
        let rows = try connection.query(
            "SELECT \(Self.taskColumns) FROM tasks WHERE id = ?",
            [.text(id.uuidString)],
            map: Self.task(from:)
        )
        guard let task = rows.first else { throw TaskStoreError.notFound(id) }
        return task
    }

    private func diaryLineExists(_ line: String, day: String) throws -> Bool {
        try !connection.query(
            "SELECT 1 FROM tasks WHERE day = ? AND diary_line = ? LIMIT 1",
            [.text(day), .text(line)]
        ) { _ in true }.isEmpty
    }

    private func insert(_ item: NewTask, by actor: TaskActor) throws -> TaskItem {
        let nextOrder = try connection.query(
            "SELECT COALESCE(MAX(sort_order), -1) + 1 FROM tasks WHERE day = ?",
            [.text(item.day)]
        ) { Int($0.int(0)) }.first ?? 0
        let stamp = now()
        let task = TaskItem(
            id: UUID(), title: item.title.trimmingCharacters(in: .whitespaces), notes: item.notes,
            status: actor.initialStatus, source: actor, day: item.day,
            startAt: item.startAt, endAt: item.endAt, remindAt: item.remindAt,
            sortOrder: nextOrder, diaryLine: item.diaryLine, reminderID: nil,
            createdAt: stamp, updatedAt: stamp, doneAt: nil
        )
        try connection.run(
            """
            INSERT INTO tasks (\(Self.taskColumns))
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [.text(task.id.uuidString), .text(task.title), .optionalText(task.notes),
             .text(task.status.rawValue), .text(actor.rawValue), .text(task.day),
             .optionalDate(task.startAt), .optionalDate(task.endAt), .optionalDate(task.remindAt),
             .int(Int64(task.sortOrder)), .optionalText(task.diaryLine), .null,
             .optionalDate(stamp), .optionalDate(stamp), .null]
        )
        return task
    }

    private func transition(
        _ id: UUID,
        to status: TaskStatus,
        by actor: TaskActor,
        action: String,
        allowedFrom: Set<TaskStatus>
    ) throws -> TaskItem {
        try write {
            let task = try fetch(id)
            guard allowedFrom.contains(task.status) else {
                throw TaskStoreError.notAllowed("cannot \(action) a task that is \(task.status.rawValue)")
            }
            let stamp = now()
            let doneAt: Date? = status == .done ? (task.doneAt ?? stamp) : nil
            try connection.run(
                "UPDATE tasks SET status = ?, done_at = ?, updated_at = ? WHERE id = ?",
                [.text(status.rawValue), .optionalDate(doneAt), .optionalDate(stamp), .text(id.uuidString)]
            )
            try log(id, actor, action, nil)
            return try fetch(id)
        }
    }

    private func log(_ taskID: UUID?, _ actor: TaskActor, _ action: String, _ detail: String?) throws {
        try connection.run(
            "INSERT INTO events (task_id, actor, action, detail, at) VALUES (?, ?, ?, ?, ?)",
            [.optionalText(taskID?.uuidString), .text(actor.rawValue), .text(action),
             .optionalText(detail), .optionalDate(now())]
        )
    }
}
