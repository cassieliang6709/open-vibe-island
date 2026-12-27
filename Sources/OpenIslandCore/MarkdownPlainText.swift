import Foundation

/// Turns Markdown into plain text blocks, for one-line previews.
enum MarkdownPlainText {
    struct Block: Equatable {
        enum Kind: Equatable {
            case heading
            case text
        }

        var kind: Kind
        var text: String
    }

    /// Readable blocks in order. Code blocks, tables, rules and agent
    /// directives are dropped; hard-wrapped paragraph lines are joined.
    static func blocks(from markdown: String) -> [Block] {
        var blocks: [Block] = []
        var canContinueParagraph = false

        for rawLine in withoutNonProse(markdown).components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !isStructuralLine(line) else {
                canContinueParagraph = false
                continue
            }

            let (content, isHeading, startsBlock) = strippingLineMarkers(line)
            let text = inline(content)
            guard !text.isEmpty else { continue }

            if isHeading {
                blocks.append(Block(kind: .heading, text: text))
                canContinueParagraph = false
            } else if canContinueParagraph, !startsBlock, let last = blocks.indices.last {
                blocks[last].text = join(blocks[last].text, text)
            } else {
                blocks.append(Block(kind: .text, text: text))
                canContinueParagraph = true
            }
        }
        return blocks
    }

    /// Removes inline Markdown, keeping code span contents untouched so
    /// `snake_case` and `**` globs inside backticks survive.
    static func inline(_ source: String) -> String {
        var codeSpans: [String] = []
        var text = replacing(#"(`+)(.+?)\1"#, in: source) { groups in
            codeSpans.append(groups[2].trimmingCharacters(in: .whitespaces))
            return "\u{E000}\(codeSpans.count - 1)\u{E001}"
        }

        for (pattern, template) in inlineRules {
            text = text.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        text = replacing("\u{E000}([0-9]+)\u{E001}", in: text) { groups in
            Int(groups[1]).map { codeSpans[$0] } ?? ""
        }
        return text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Rules

    private static let inlineRules: [(String, String)] = [
        (#"!\[[^\]]*\]\([^)]*\)"#, ""),
        (#"\[\^[^\]]+\]"#, ""),
        (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
        (#"\[([^\]]+)\]\[[^\]]*\]"#, "$1"),
        (#"<(https?://[^>]+)>"#, "$1"),
        (#"</?[A-Za-z][^<>]*>"#, ""),
        (#"\*\*(.+?)\*\*"#, "$1"),
        (#"(?<![\w])__(.+?)__(?![\w])"#, "$1"),
        (#"~~(.+?)~~"#, "$1"),
        (#"(?<![\w*])\*(?!\s)([^*]+?)(?<!\s)\*(?![\w*])"#, "$1"),
        (#"(?<![\w])_(?!\s)([^_]+?)(?<!\s)_(?![\w])"#, "$1"),
        // Left over when the source was cut off inside bold or code.
        (#"(?<![/A-Za-z0-9.])\*\*(?!/)|\*\*$|`"#, ""),
        (#"\\([\\`*_{}\[\]()#+\-.!|>~])"#, "$1"),
    ]

    private static func withoutNonProse(_ markdown: String) -> String {
        markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(
                of: #"(?m)^[ \t]*(```|~~~)[\s\S]*?(^[ \t]*\1[ \t]*$|\z)"#,
                with: "\n",
                options: .regularExpression
            )
            .replacingOccurrences(of: #"<!--[\s\S]*?(-->|\z)"#, with: "", options: .regularExpression)
    }

    /// Table rows, horizontal rules and `::directive{…}` lines.
    private static func isStructuralLine(_ line: String) -> Bool {
        line.hasPrefix("|")
            || line.hasPrefix("::")
            || matches(#"^:?-{3,}:?\s*\|"#, line)
            || matches(#"^([-*_=]\s*){3,}$"#, line)
    }

    private static func strippingLineMarkers(
        _ line: String
    ) -> (content: String, isHeading: Bool, startsBlock: Bool) {
        let unquoted = line.replacingOccurrences(of: #"^(>\s*)+"#, with: "", options: .regularExpression)
        if let marker = unquoted.range(of: #"^#{1,6}\s+"#, options: .regularExpression) {
            let content = unquoted[marker.upperBound...]
                .replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
            // Collapsed previews put a whole reply behind one heading marker.
            return (content, !SentenceSplitter.hasInnerBoundary(content), true)
        }

        let item = unquoted.replacingOccurrences(
            of: #"^([-*+•]|\d{1,3}[.)、])\s+(\[[ xX]\]\s+)?"#,
            with: "",
            options: .regularExpression
        )
        let isBoldLabel = matches(
            #"^(\*\*|__)(\d{1,3}[.)、]\s*)?[^*。.!！]+(\*\*|__)[:：]?$"#,
            item
        )
        return (item, isBoldLabel, item != unquoted)
    }

    private static func join(_ first: String, _ second: String) -> String {
        guard let left = first.last, let right = second.first else { return first + second }
        let needsSpace = left.isASCII && right.isASCII
        return needsSpace ? "\(first) \(second)" : first + second
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func replacing(
        _ pattern: String,
        in text: String,
        with transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups = (0..<match.numberOfRanges).map { index -> String in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += transform(groups)
            cursor = match.range.location + match.range.length
        }
        return result + source.substring(from: cursor)
    }
}

/// Splits prose into sentences without breaking `v1.2`, `main.swift` or "e.g.".
enum SentenceSplitter {
    private static let fullWidthEnders: Set<Character> = ["。", "！", "？"]
    private static let asciiEnders: Set<Character> = [".", "!", "?"]
    private static let closingMarks: Set<Character> = ["」", "』", "”", "’", "\"", "）", ")", "】"]
    private static let abbreviations: Set<String> = [
        "e.g", "i.e", "etc", "vs", "no", "mr", "ms", "dr", "approx", "fig",
    ]

    static func sentences(in text: String) -> [String] {
        let characters = Array(text)
        var sentences: [String] = []
        var start = 0
        for index in characters.indices where index >= start && isBoundary(at: index, in: characters) {
            let closers = characters[(index + 1)...].prefix { closingMarks.contains($0) }
            let end = index + closers.count
            sentences.append(String(characters[start...end]))
            start = end + 1
        }
        if start < characters.count {
            sentences.append(String(characters[start...]))
        }
        return sentences
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// True when a sentence ends before the end of the text.
    static func hasInnerBoundary(_ text: String) -> Bool {
        sentences(in: text).count > 1
    }

    private static func isBoundary(at index: Int, in characters: [Character]) -> Bool {
        let character = characters[index]
        if fullWidthEnders.contains(character) { return true }
        guard asciiEnders.contains(character) else { return false }
        guard index + 1 < characters.count else { return true }
        let next = characters[index + 1]
        guard next.isWhitespace || closingMarks.contains(next) else { return false }
        guard character == "." else { return true }
        let word = String(characters[..<index].reversed().prefix { !$0.isWhitespace && $0 != "(" }.reversed())
        // "1. First step" and "e.g. this" go on.
        return !abbreviations.contains(word.lowercased()) && !word.allSatisfy(\.isNumber)
    }
}
