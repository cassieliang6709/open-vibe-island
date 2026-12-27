import Foundation

/// The name a session goes by in the list.
public enum SessionDisplayName {
    /// Prefers the conversation title, then the first prompt cut to a short
    /// phrase, then the workspace, then `fallback`. Machine-made folder names
    /// such as `scratch-2026-12-27-325b01` are never used.
    public static func make(
        title: String?,
        firstPrompt: String?,
        workspace: String?,
        fallback: String
    ) -> String {
        [title.map(collapsed), firstPrompt.flatMap(shortPhrase), workspace.map(collapsed)]
            .compactMap { $0 }
            .first { !$0.isEmpty && !isMachineMade($0) }
            ?? fallback
    }

    /// Scratch folders, dated folders, bare ids and path roots say nothing
    /// about the conversation.
    static func isMachineMade(_ name: String) -> Bool {
        let patterns = [
            #"^scratch([-_ ][0-9a-f-]+|-workspaces?)?$"#,
            #"^\d{4}-\d{2}-\d{2}([-_ ][0-9a-f]+)?$"#,
            #"^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$"#,
            #"^(/|~|\.|workspace|tmp|untitled|new (chat|session|conversation))$"#,
        ]
        return patterns.contains {
            name.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    // MARK: - Prompt phrase

    /// About 18 Chinese or 36 Latin characters.
    private static let maximumColumns = 36
    /// Shorter openings ("Hi.") do not name a conversation.
    private static let minimumSentenceColumns = 8

    static func shortPhrase(_ prompt: String) -> String? {
        let text = collapsed(MarkdownPlainText.inline(prompt))
        guard !text.isEmpty else { return nil }
        let opening = SentenceSplitter.sentences(in: text)
            .first { columns(of: $0) >= minimumSentenceColumns } ?? text
        let phrase = opening.trimmingCharacters(in: CharacterSet(charactersIn: " 。.，,；;：:"))
        return columns(of: phrase) <= maximumColumns ? phrase : cut(phrase)
    }

    private static func cut(_ phrase: String) -> String {
        var kept = ""
        var width = 0
        for character in phrase {
            width += columns(of: character)
            guard width < maximumColumns else { break }
            kept.append(character)
        }
        // Do not leave half a Latin word behind.
        if phrase.dropFirst(kept.count).first?.isLatinWordCharacter == true,
           let space = kept.lastIndex(of: " "),
           kept.distance(from: space, to: kept.endIndex) < maximumColumns / 2 {
            kept = String(kept[..<space])
        }
        return kept.trimmingCharacters(in: CharacterSet(charactersIn: " ，,、：:；;")) + "…"
    }

    private static func collapsed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func columns(of text: String) -> Int {
        text.reduce(0) { $0 + columns(of: $1) }
    }

    private static func columns(of character: Character) -> Int {
        character.unicodeScalars.contains { $0.value >= 0x1100 } ? 2 : 1
    }
}

private extension Character {
    var isLatinWordCharacter: Bool {
        isASCII && (isLetter || isNumber)
    }
}
