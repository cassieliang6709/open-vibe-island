import Foundation

/// Reads the conversation titles Claude desktop shows in its sidebar, so the
/// island can name a session the same way.
///
/// Claude desktop keeps one JSON record per conversation under
/// `claude-code-sessions/<account>/<org>/local_<id>.json`. Each record is a
/// few hundred KB, but the CLI session ID and the title sit at the start, so
/// only the first few KB are read, and a file is reread only when it changes.
public final class ClaudeDesktopTitleIndex: @unchecked Sendable {
    public static let defaultRootURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Claude/claude-code-sessions", isDirectory: true)

    /// Enough to cover the record's leading keys, which hold the title.
    static let headerByteCount = 16 * 1024

    private struct Entry {
        var modifiedAt: Date
        var sessionIDs: [String]
        var title: String?
    }

    private let rootURL: URL
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    public init(rootURL: URL = ClaudeDesktopTitleIndex.defaultRootURL) {
        self.rootURL = rootURL
    }

    /// Rescans the folder and returns titles keyed by Claude Code session ID.
    public func refresh() -> [String: String] {
        lock.withLock {
            var seen = Set<String>()
            for url in recordURLs() {
                let path = url.path
                seen.insert(path)
                let modifiedAt = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate ?? .distantPast
                if entries[path]?.modifiedAt == modifiedAt {
                    continue
                }
                let header = Self.readHeader(of: url)
                let parsed = header.map(Self.parseHeader)
                entries[path] = Entry(
                    modifiedAt: modifiedAt,
                    sessionIDs: parsed?.sessionIDs ?? [],
                    title: parsed?.title
                )
            }
            entries = entries.filter { seen.contains($0.key) }

            var titles: [String: String] = [:]
            for entry in entries.values {
                guard let title = entry.title else { continue }
                for id in entry.sessionIDs {
                    titles[id] = title
                }
            }
            return titles
        }
    }

    private func recordURLs() -> [URL] {
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return enumerator.compactMap { $0 as? URL }.filter {
            $0.lastPathComponent.hasPrefix("local_") && $0.pathExtension == "json"
        }
    }

    private static func readHeader(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: headerByteCount) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Pulls the CLI session IDs and the conversation title out of a record's
    /// opening bytes. The first `"title"` key is the conversation's; later
    /// ones belong to nested tool descriptions.
    static func parseHeader(_ header: String) -> (sessionIDs: [String], title: String?) {
        var sessionIDs: [String] = []
        for key in ["cliSessionId", "lastAssistantCliSessionId"] {
            if let id = firstStringValue(forKey: key, in: header), !sessionIDs.contains(id) {
                sessionIDs.append(id)
            }
        }
        let title = firstStringValue(forKey: "title", in: header)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (sessionIDs, title?.isEmpty == false ? title : nil)
    }

    private static func firstStringValue(forKey key: String, in text: String) -> String? {
        let pattern = "\"\(key)\"\\s*:\\s*(\"(?:[^\"\\\\]|\\\\.)*\")"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        // Decode the JSON string literal so escapes like \" and \uXXXX resolve.
        return try? JSONDecoder().decode(String.self, from: Data(text[range].utf8))
    }
}
