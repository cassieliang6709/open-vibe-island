import Foundation

extension TaskStore {
    /// Moves the user's unfinished tasks from earlier days to the end of
    /// `day`, keeping their order. AI proposals still waiting for review stay
    /// where they are.
    ///
    /// A task whose diary line was already imported for `day` (the note
    /// repeats it) is marked skipped instead, so it does not show twice.
    @discardableResult
    public func carryOverUnfinishedTasks(to day: String) throws -> Int {
        guard TaskDay.isValid(day) else {
            throw TaskStoreError.invalidInput("day must be yyyy-MM-dd, got \(day)")
        }
        let filter = "WHERE day < ? AND status IN ('todo', 'active')"
        let pending = try locked {
            try connection.query("SELECT 1 FROM tasks \(filter) LIMIT 1", [.text(day)]) { _ in true }
        }
        // Runs on every refresh: skip the write lock when nothing is left over.
        guard !pending.isEmpty else { return 0 }

        return try write {
            let leftovers = try connection.query(
                "SELECT \(Self.taskColumns) FROM tasks \(filter) ORDER BY day, sort_order, created_at",
                [.text(day)],
                map: Self.task(from:)
            )
            var moved = 0
            for task in leftovers {
                if let line = task.diaryLine, try diaryLineExists(line, day: day) {
                    try connection.run(
                        "UPDATE tasks SET status = 'skipped', updated_at = ? WHERE id = ?",
                        [.optionalDate(now()), .text(task.id.uuidString)]
                    )
                    try log(task.id, .user, "skip", "repeated in the note for \(day)")
                    continue
                }
                try connection.run(
                    """
                    UPDATE tasks SET day = ?, updated_at = ?,
                        sort_order = (SELECT COALESCE(MAX(sort_order), -1) + 1 FROM tasks WHERE day = ?)
                    WHERE id = ?
                    """,
                    [.text(day), .optionalDate(now()), .text(day), .text(task.id.uuidString)]
                )
                try log(task.id, .user, "carry_over", "from \(task.day)")
                moved += 1
            }
            return moved
        }
    }
}
