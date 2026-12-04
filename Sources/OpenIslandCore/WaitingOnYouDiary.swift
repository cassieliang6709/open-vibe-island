import Foundation

/// Writes still-open "waiting on you" questions into an Obsidian daily note,
/// as a `### 等你回复` block at the end of its `## 今日待办` section.
///
/// Only that block is ever rewritten; every other line of the note (including
/// hand-written sections) is kept byte for byte.
public enum WaitingOnYouDiary {
    public static let todoHeading = "## 今日待办"
    public static let blockHeading = "### 等你回复（Open Island）"

    /// Returns the note with the block replaced, added or (for no lines)
    /// removed, or nil when the note has no `## 今日待办` section or nothing
    /// would change.
    public static func merge(note: String, items: [String]) -> String? {
        var lines = note.components(separatedBy: "\n")
        guard let todoIndex = lines.firstIndex(where: { isHeading($0, todoHeading) }) else {
            return nil
        }
        let sectionEnd = lines[(todoIndex + 1)...]
            .firstIndex(where: { $0.hasPrefix("## ") }) ?? lines.endIndex

        if let blockStart = lines[(todoIndex + 1)..<sectionEnd]
            .firstIndex(where: { isHeading($0, blockHeading) }) {
            let blockEnd = lines[(blockStart + 1)..<sectionEnd]
                .firstIndex(where: { $0.hasPrefix("#") }) ?? sectionEnd
            // The replaced range also swallows the blank lines before the
            // next heading; put exactly one back.
            let spacer = blockEnd < lines.endIndex && !items.isEmpty ? [""] : []
            var replacement = block(items) + spacer
            if items.isEmpty, blockStart > 0,
               lines[blockStart - 1].trimmingCharacters(in: .whitespaces).isEmpty,
               blockEnd < lines.endIndex {
                // Drop the blank line that preceded the removed block too,
                // keeping one blank line before the next heading.
                replacement = []
            }
            lines.replaceSubrange(blockStart..<blockEnd, with: replacement)
        } else {
            guard !items.isEmpty else { return nil }
            // Insert after the section's last non-blank line.
            var insertAt = sectionEnd
            while insertAt > todoIndex + 1,
                  lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt -= 1
            }
            let spacer = insertAt == sectionEnd && sectionEnd < lines.endIndex ? [""] : []
            lines.insert(contentsOf: [""] + block(items) + spacer, at: insertAt)
        }

        let merged = lines.joined(separator: "\n")
        return merged == note ? nil : merged
    }

    /// One unchecked task line per question.
    public static func itemLine(title: String, question: String?, waitedHours: Int) -> String {
        let waited = waitedHours >= 1 ? "等了 \(waitedHours) 小时" : "等了不到 1 小时"
        let body = question.map { "\(title)：\($0)" } ?? title
        return "- [ ] \(body)（\(waited)）"
    }

    private static func block(_ items: [String]) -> [String] {
        guard !items.isEmpty else { return [] }
        return [blockHeading] + items
    }

    private static func isHeading(_ line: String, _ heading: String) -> Bool {
        line == heading || line.hasPrefix(heading + " ") || line.hasPrefix(heading + "（")
            || (heading == todoHeading && line.hasPrefix(heading))
    }
}
