import Foundation

/// The complete text of what an agent asks to run. Previews are clipped for
/// display; a user may only approve what this returns in full.
public enum ApprovalText {
    private static let leadKeys = ["command", "file_path", "path", "pattern", "query", "url"]
    /// Say nothing about what a shell command does.
    private static let shellNoteKeys: Set<String> = ["description", "timeout"]

    /// The command or path first, then every other argument on its own line.
    public static func make(from input: CodexHookJSONValue?) -> String? {
        guard let input, input != .null else { return nil }
        guard case let .object(fields) = input else { return nonBlank(render(input)) }

        var rest = fields
        if fields["command"] != nil {
            shellNoteKeys.forEach { rest[$0] = nil }
        }
        var lines: [String] = []
        if let key = leadKeys.first(where: { rest[$0] != nil }), let value = rest.removeValue(forKey: key) {
            lines.append(render(value))
        }
        lines += rest.sorted { $0.key < $1.key }.map { "\($0.key): \(render($0.value))" }
        return nonBlank(lines.joined(separator: "\n"))
    }

    /// For agents that send their arguments as a JSON string. A string cut
    /// off by the sender no longer parses, so it yields nil.
    public static func make(fromJSON text: String?) -> String? {
        guard let data = text?.data(using: .utf8),
              let input = try? JSONDecoder().decode(CodexHookJSONValue.self, from: data) else {
            return nil
        }
        return make(from: input)
    }

    private static func render(_ value: CodexHookJSONValue) -> String {
        if case let .string(text) = value { return text }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func nonBlank(_ text: String) -> String? {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }
}
