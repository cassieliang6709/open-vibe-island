import Foundation

/// Connects the task table to the Obsidian daily note: reads today's
/// unchecked todos, and appends finished tasks under `## 今日完成`.
///
/// Notes are never created, and write-back only ever inserts bytes; see
/// `DiaryCompletionEditor`.
public struct DiarySync: Sendable {
    public enum WriteResult: Equatable, Sendable {
        case added
        case alreadyListed
        case noNote
        /// The note has no safe place for the line, so it was left alone.
        case noSection
    }

    /// Folder holding `YYYY-MM/YYYY-MM-DD.md`.
    public let directory: URL
    private let calendar: Calendar

    public init(directory: URL, calendar: Calendar = .current) {
        self.directory = directory
        self.calendar = calendar
    }

    // MARK: Import

    /// Today's unchecked todos as new tasks; empty when there is no note.
    public func todos(on date: Date) -> [NewTask] {
        guard let data = try? Data(contentsOf: noteURL(for: date)) else { return [] }
        return newTasks(in: String(decoding: data, as: UTF8.self), on: date)
    }

    func newTasks(in markdown: String, on date: Date) -> [NewTask] {
        let day = TaskDay.string(for: date, calendar: calendar)
        return DailyNoteTodos.items(in: markdown).map { item in
            let split = DiaryTimeSlot.split(item.text, on: date, calendar: calendar)
            return NewTask(
                title: split.title,
                day: day,
                startAt: split.start,
                endAt: split.end,
                diaryLine: item.rawLine
            )
        }
    }

    // MARK: Write-back

    /// Lists `title` under `## 今日完成` in the note for `date`. Safe to
    /// repeat: a title already listed there is not added again.
    @discardableResult
    public func recordCompletion(title: String, on date: Date) throws -> WriteResult {
        // Replace the real file, not a link pointing at it.
        let url = noteURL(for: date).resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: url.path) else { return .noNote }
        // Read right before writing, so edits made since the import survive.
        let note = try Data(contentsOf: url)
        switch DiaryCompletionEditor.insertion(of: title, into: note) {
        case .alreadyListed:
            return .alreadyListed
        case .noSection:
            return .noSection
        case let .insert(bytes, offset):
            var updated = note
            updated.insert(contentsOf: bytes, at: updated.startIndex + offset)
            try updated.write(to: url, options: .atomic)
            return .added
        }
    }

    private func noteURL(for date: Date) -> URL {
        directory.appendingPathComponent(DailyNoteTodos.relativePath(for: date, calendar: calendar))
    }
}
