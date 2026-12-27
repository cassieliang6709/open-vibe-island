import Foundation

/// Works out where a finished task goes in a daily note. It works on bytes
/// and only returns an insertion, so nothing already in the note can change.
enum DiaryCompletionEditor {
    static let doneHeading = "## 今日完成"

    enum Edit: Equatable {
        case insert(Data, offset: Int)
        case alreadyListed
        case noSection
    }

    private struct Line {
        var text: String
        /// Offset just past the line ending.
        var end: Int
        var hasEnding: Bool
        /// Inside, or a delimiter of, a fenced code block.
        var isCode = false

        var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
        var isHeading: Bool { !isCode && DailyNoteTodos.isSectionHeading(text) }
    }

    static func insertion(of title: String, into note: Data) -> Edit {
        let title = title.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        // Without balanced code fences the section boundaries are a guess.
        guard !title.isEmpty, let lines = scan(note) else { return .noSection }

        if let heading = lines.firstIndex(where: { $0.isHeading && isDoneHeading($0.text) }) {
            return append(title, to: section(from: heading, in: lines), of: lines, note: note)
        }
        guard let todo = lines.firstIndex(where: {
            $0.isHeading && $0.text.hasPrefix(DailyNoteTodos.todoHeading)
        }) else { return .noSection }
        return createSection(for: title, after: section(from: todo, in: lines), of: lines, note: note)
    }

    // MARK: - Insertions

    private static func append(_ title: String, to section: Range<Int>, of lines: [Line], note: Data) -> Edit {
        let body = lines[section].dropFirst()
        if body.contains(where: { !$0.isCode && listItemText($0.text) == title }) {
            return .alreadyListed
        }
        let eol = lineEnding(of: lines[section.lowerBound], in: note)
        let marker = nextMarker(after: body)
        guard let last = body.lastIndex(where: { !$0.isBlank }) else {
            // Empty section: keep one blank line on both sides of the entry.
            let heading = lines[section.lowerBound]
            let next = section.lowerBound + 1
            let needsBlankAfter = next < lines.endIndex && !lines[next].isBlank
            let lead = heading.hasEnding ? eol : eol + eol
            let tail = heading.hasEnding ? eol : ""
            return insert(lead + marker + title + tail + (needsBlankAfter ? eol : ""), at: heading.end)
        }
        // A plain paragraph would swallow a list item placed right below it.
        let isListTail = lines[last].text.first?.isWhitespace == true || listItemText(lines[last].text) != nil
        let gap = isListTail ? "" : eol
        guard lines[last].hasEnding else {
            return insert(eol + gap + marker + title, at: lines[last].end)
        }
        return insert(gap + marker + title + eol, at: lines[last].end)
    }

    /// Adds the whole section right before the heading that follows the todos.
    private static func createSection(
        for title: String,
        after todos: Range<Int>,
        of lines: [Line],
        note: Data
    ) -> Edit {
        let eol = lineEnding(of: lines[todos.lowerBound], in: note)
        let last = lines[todos.upperBound - 1]
        var lead = ""
        if !last.hasEnding { lead += eol }
        if !last.isBlank || !last.hasEnding { lead += eol }
        let tail = todos.upperBound < lines.endIndex ? eol + eol : eol
        return insert(lead + doneHeading + eol + eol + "- " + title + tail, at: last.end)
    }

    private static func insert(_ text: String, at offset: Int) -> Edit {
        .insert(Data(text.utf8), offset: offset)
    }

    // MARK: - Reading

    /// Lines with their byte offsets, or nil when a code fence never closes.
    private static func scan(_ note: Data) -> [Line]? {
        let bytes = [UInt8](note)
        var lines: [Line] = []
        var fence: String?
        var start = 0
        while start < bytes.count {
            let newline = bytes[start...].firstIndex(of: 0x0A)
            let end = newline.map { $0 + 1 } ?? bytes.count
            var textEnd = newline ?? bytes.count
            if newline != nil, textEnd > start, bytes[textEnd - 1] == 0x0D { textEnd -= 1 }
            let text = String(decoding: bytes[start..<textEnd], as: UTF8.self)
            var line = Line(text: text, end: end, hasEnding: newline != nil)
            let run = fenceRun(text)
            if let open = fence {
                line.isCode = true
                if let run, run.rest.isEmpty, run.marker.hasPrefix(open) { fence = nil }
            } else if let run {
                line.isCode = true
                fence = run.marker
            }
            lines.append(line)
            start = end
        }
        return fence == nil ? lines : nil
    }

    /// The run of 3+ backticks or tildes opening `text`, and what follows.
    private static func fenceRun(_ text: String) -> (marker: String, rest: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let marker = trimmed.prefix(while: { $0 == first })
        let rest = trimmed.dropFirst(marker.count)
        // "```code```" on one line is inline code, not a fence.
        guard marker.count >= 3, !(first == "`" && rest.contains("`")) else { return nil }
        return (String(marker), String(rest))
    }

    /// `heading` up to the next level-1 or level-2 heading.
    private static func section(from heading: Int, in lines: [Line]) -> Range<Int> {
        let end = lines[(heading + 1)...].firstIndex(where: \.isHeading) ?? lines.endIndex
        return heading..<end
    }

    /// The heading alone, or with a suffix such as `（14:00 更新）`.
    private static func isDoneHeading(_ text: String) -> Bool {
        guard text.hasPrefix(doneHeading) else { return false }
        guard let next = text.dropFirst(doneHeading.count).first else { return true }
        return next.isWhitespace || next == "（" || next == "("
    }

    private static func lineEnding(of line: Line, in note: Data) -> String {
        guard line.hasEnding, line.end >= 2 else { return "\n" }
        return note[note.startIndex + line.end - 2] == 0x0D ? "\r\n" : "\n"
    }

    /// Text of a bulleted, checked or numbered item, or nil for other lines.
    private static func listItemText(_ line: String) -> String? {
        let pattern = #"^\s*(?:[-*+]|\d+[.)])\s+(?:\[[^\]]\]\s+)?"#
        guard let marker = line.range(of: pattern, options: .regularExpression) else { return nil }
        return line[marker.upperBound...].trimmingCharacters(in: .whitespaces)
    }

    /// Continues a numbered list (`7. ` after `6. `), else starts a bullet.
    private static func nextMarker(after body: ArraySlice<Line>) -> String {
        let topLevel = body.last { line in
            !line.isCode && line.text.first?.isWhitespace == false && listItemText(line.text) != nil
        }
        guard let topLevel else { return "- " }
        let digits = topLevel.text.prefix(while: \.isASCII).prefix(while: \.isNumber)
        guard let number = Int(digits), number < Int.max else { return "- " }
        return "\(number + 1). "
    }
}
