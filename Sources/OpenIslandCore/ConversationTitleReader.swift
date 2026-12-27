import Foundation
import SQLite3

/// Reads the titles Claude and Codex give their conversations.
///
/// - Claude Code appends `custom-title` (named by the user or the desktop
///   app) and `ai-title` lines to the transcript and repeats them near its
///   end. Chats started by other hosts may have neither.
/// - Codex keeps `threads.name` in `~/.codex/state_<n>.sqlite`; older versions
///   only append to `session_index.jsonl`. Unnamed threads have no title
///   (`threads.title` is just the first prompt, so it is not used).
public struct ConversationTitleReader: Sendable {
    /// Titles repeat every few turns; this covers the last ones without
    /// reading transcripts that can reach 100 MB.
    static let transcriptTailLength: UInt64 = 128 * 1_024

    private let codexDirectory: URL

    public init(
        codexDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
    ) {
        self.codexDirectory = codexDirectory
    }

    // MARK: - Claude

    public func claudeTitle(transcriptPath: String) -> String? {
        guard let handle = FileHandle(forReadingAtPath: transcriptPath) else { return nil }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return nil }
        let start = end > Self.transcriptTailLength ? end - Self.transcriptTailLength : 0
        guard (try? handle.seek(toOffset: start)) != nil,
              let data = try? handle.readToEnd() else { return nil }

        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").reversed()
        return lastValue(of: "customTitle", lineType: "custom-title", in: lines)
            ?? lastValue(of: "aiTitle", lineType: "ai-title", in: lines)
    }

    private func lastValue(
        of key: String,
        lineType: String,
        in newestFirst: some Sequence<Substring>
    ) -> String? {
        for line in newestFirst where line.contains(#""\#(lineType)""#) {
            guard let object = jsonObject(line), object["type"] as? String == lineType else { continue }
            return nonEmpty(object[key] as? String)
        }
        return nil
    }

    // MARK: - Codex

    /// Titles by thread id. Threads without a name are left out.
    public func codexTitles() -> [String: String] {
        guard let database = newestStateDatabase(),
              let titles = threadNames(in: database) else {
            return indexedThreadNames()
        }
        return titles
    }

    private func newestStateDatabase() -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: codexDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        let versioned = files.compactMap { file -> (version: Int, file: URL)? in
            let name = file.lastPathComponent
            guard name.hasPrefix("state_"), name.hasSuffix(".sqlite"),
                  let version = Int(name.dropFirst(6).dropLast(7)) else { return nil }
            return (version, file)
        }
        return versioned.max { $0.version < $1.version }?.file
    }

    /// Nil when the database cannot be read or has no `name` column.
    private func threadNames(in database: URL) -> [String: String]? {
        var connection: OpaquePointer?
        defer { sqlite3_close(connection) }
        // A read-only connection cannot create the shared-memory file a WAL
        // database needs. Codex removes it on exit; with nobody writing, the
        // file can be opened as immutable instead.
        let isInUse = FileManager.default.fileExists(atPath: database.path + "-wal")
        let location = database.absoluteString + (isInUse ? "" : "?immutable=1")
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI
        guard sqlite3_open_v2(location, &connection, flags, nil) == SQLITE_OK else { return nil }
        sqlite3_busy_timeout(connection, 200)

        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let query = "SELECT id, name FROM threads WHERE name <> ''"
        guard sqlite3_prepare_v2(connection, query, -1, &statement, nil) == SQLITE_OK else { return nil }

        var titles: [String: String] = [:]
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let id = sqlite3_column_text(statement, 0),
                  let name = sqlite3_column_text(statement, 1) else { continue }
            titles[String(cString: id)] = nonEmpty(String(cString: name))
        }
        return titles
    }

    /// Append-only, so the last line for a thread wins.
    private func indexedThreadNames() -> [String: String] {
        let index = codexDirectory.appendingPathComponent("session_index.jsonl")
        guard let text = try? String(contentsOf: index, encoding: .utf8) else { return [:] }
        return text.split(separator: "\n").reduce(into: [:]) { titles, line in
            guard let object = jsonObject(line), let id = object["id"] as? String else { return }
            titles[id] = nonEmpty(object["thread_name"] as? String)
        }
    }

    // MARK: - Helpers

    private func jsonObject(_ line: Substring) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }
}
