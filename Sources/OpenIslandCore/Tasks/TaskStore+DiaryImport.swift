import Foundation

extension TaskStore {
    /// Imports every unchecked todo currently in the note. Known lines are
    /// skipped. When a line was reworded only in its time slot, or repeats a
    /// carried-over task, that task takes the new line and slot instead of
    /// appearing twice.
    public func importDiaryTodos(_ items: [NewTask]) throws {
        for item in items {
            try Self.validate(item)
        }
        let linesInNote = Set(items.compactMap(\.diaryLine))
        try write {
            for item in items {
                guard let line = item.diaryLine, try !diaryLineExists(line, day: item.day) else { continue }
                if let known = try taskWithStaleLine(titled: item.title, day: item.day, linesInNote: linesInNote) {
                    try connection.run(
                        "UPDATE tasks SET diary_line = ?, start_at = ?, end_at = ?, updated_at = ? WHERE id = ?",
                        [.text(line), .optionalDate(item.startAt), .optionalDate(item.endAt),
                         .optionalDate(now()), .text(known.uuidString)]
                    )
                    try log(known, .diary, "update", item.title)
                    continue
                }
                let task = try insert(item, by: .diary)
                try log(task.id, .diary, "add", task.title)
            }
        }
    }

    /// A task with this title whose own line is not in the note any more, so
    /// two separate todos that share a title stay separate.
    private func taskWithStaleLine(titled title: String, day: String, linesInNote: Set<String>) throws -> UUID? {
        try connection.query(
            """
            SELECT \(Self.taskColumns) FROM tasks
            WHERE day = ? AND title = ? AND status IN ('todo', 'active', 'done')
            ORDER BY sort_order
            """,
            [.text(day), .text(title)],
            map: Self.task(from:)
        ).first { task in
            guard let line = task.diaryLine else { return true }
            return !linesInNote.contains(line)
        }?.id
    }
}
