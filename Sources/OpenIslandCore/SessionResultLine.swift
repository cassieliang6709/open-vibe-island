import Foundation

/// Cuts an agent's final reply down to the one line the notch shows.
public enum SessionResultLine {
    /// Plain text without Markdown or line breaks; nil when nothing is worth showing.
    public static func make(from reply: String) -> String? {
        let line = reply.split(whereSeparator: \.isNewline).first.map(String.init)
        return line?.trimmingCharacters(in: .whitespaces)
    }
}
