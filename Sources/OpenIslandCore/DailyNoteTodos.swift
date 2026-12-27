import Foundation

/// Reads unchecked todos from an Obsidian daily note. Read-only: nothing in
/// this type ever writes to the note.
public enum DailyNoteTodos {
    public static let todoHeading = "## 今日待办"

    /// One unchecked todo.
    public struct Item: Equatable, Sendable {
        /// The line exactly as written in the note, without its line ending.
        public var rawLine: String
        /// The text cleaned of inline Markdown so it reads well in the notch.
        public var text: String
    }

    /// Unchecked `- [ ]` lines under the todo heading, up to the next
    /// level-1 or level-2 heading. The heading may carry a suffix such as
    /// `## 今日待办（14:00–19:00 执行版）`. The block `WaitingOnYouDiary` writes
    /// lists agent questions, not tasks, so it is left out.
    public static func items(in markdown: String) -> [Item] {
        var items: [Item] = []
        var inSection = false
        var inWaitingBlock = false
        // `\r\n` is a single Character in Swift, so split on any newline.
        for rawLine in markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if isSectionHeading(line) {
                inSection = line.trimmingCharacters(in: .whitespaces).hasPrefix(todoHeading)
                inWaitingBlock = false
                continue
            }
            if line.hasPrefix("###") {
                inWaitingBlock = line.hasPrefix(WaitingOnYouDiary.blockHeading)
                continue
            }
            guard inSection, !inWaitingBlock, let text = uncheckedTodoText(line) else { continue }
            let cleaned = cleanInlineMarkdown(text)
            if !cleaned.isEmpty {
                items.append(Item(rawLine: line, text: cleaned))
            }
        }
        return items
    }

    /// The cleaned text of every item in `items(in:)`.
    public static func parse(_ markdown: String) -> [String] {
        items(in: markdown).map(\.text)
    }

    /// `YYYY-MM/YYYY-MM-DD.md` for the given date in the given calendar.
    public static func relativePath(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = String(format: "%04d", parts.year ?? 0)
        let month = String(format: "%02d", parts.month ?? 0)
        let day = String(format: "%02d", parts.day ?? 0)
        return "\(year)-\(month)/\(year)-\(month)-\(day).md"
    }

    /// Todos from today's note under `directory`, or an empty list when the
    /// note does not exist or cannot be read.
    public static func load(from directory: URL, date: Date = .now, calendar: Calendar = .current) -> [String] {
        let url = directory.appendingPathComponent(relativePath(for: date, calendar: calendar))
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return parse(text)
    }

    // MARK: - Line parsing

    /// `#` or `##` followed by whitespace; deeper headings stay inside the section.
    static func isSectionHeading(_ line: String) -> Bool {
        var hashes = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == "#" {
            hashes += 1
            index = line.index(after: index)
        }
        guard (1...2).contains(hashes), index < line.endIndex else { return false }
        return line[index].isWhitespace
    }

    /// The text after `- [ ] ` (also `*` / `+` bullets), or nil.
    private static func uncheckedTodoText(_ line: String) -> String? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let bullet = trimmed.first, "-*+".contains(bullet) else { return nil }
        let afterBullet = trimmed.dropFirst()
        guard afterBullet.first?.isWhitespace == true else { return nil }
        let box = afterBullet.drop(while: { $0 == " " || $0 == "\t" })
        guard box.hasPrefix("[ ]") else { return nil }
        let afterBox = box.dropFirst(3)
        guard afterBox.first?.isWhitespace == true else { return nil }
        let text = afterBox.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    /// Strips bold/italic markers, backticks and wiki-link brackets
    /// (`[[note|alias]]` keeps the alias).
    static func cleanInlineMarkdown(_ text: String) -> String {
        var result = text
        while let open = result.range(of: "[["),
              let close = result.range(of: "]]", range: open.upperBound..<result.endIndex) {
            let inner = result[open.upperBound..<close.lowerBound]
            let shown = inner.split(separator: "|", maxSplits: 1).last.map(String.init) ?? String(inner)
            result.replaceSubrange(open.lowerBound..<close.upperBound, with: shown)
        }
        for marker in ["**", "__", "`"] {
            result = result.replacingOccurrences(of: marker, with: "")
        }
        return result
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .joined(separator: " ")
    }
}
