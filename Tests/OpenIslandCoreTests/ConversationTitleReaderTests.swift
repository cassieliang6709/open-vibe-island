import Foundation
import SQLite3
import Testing
@testable import OpenIslandCore

struct ConversationTitleReaderTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("oi-titles-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func write(_ text: String, to name: String) throws -> String {
        let file = directory.appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file.path
    }

    private func execute(_ sql: String, in name: String) {
        var connection: OpaquePointer?
        sqlite3_open(directory.appendingPathComponent(name).path, &connection)
        #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(connection)
    }

    @Test
    func claudeUsesTheLatestCustomTitleBeforeTheGeneratedOne() throws {
        let path = try write(
            """
            {"type":"custom-title","customTitle":"旧名字","sessionId":"s"}
            {"type":"custom-title","customTitle":"新名字","sessionId":"s"}
            {"type":"ai-title","aiTitle":"Generated","sessionId":"s"}
            {"type":"user","message":{"role":"user","content":"a \\"custom-title\\" in text"}}
            """,
            to: "a.jsonl"
        )
        #expect(ConversationTitleReader().claudeTitle(transcriptPath: path) == "新名字")
    }

    @Test
    func claudeFindsTheTitleInTheTailOfALongTranscript() throws {
        let filler = #"{"type":"user","text":""# + String(repeating: "字", count: 100_000) + "\"}\n"
        let path = try write(
            filler + #"{"type":"ai-title","aiTitle":"Generated","sessionId":"s"}"# + "\n",
            to: "b.jsonl"
        )
        #expect(ConversationTitleReader().claudeTitle(transcriptPath: path) == "Generated")
        #expect(ConversationTitleReader().claudeTitle(transcriptPath: "/nonexistent") == nil)
    }

    @Test
    func codexReadsNamesFromTheNewestDatabase() throws {
        let schema = "CREATE TABLE threads (id TEXT, title TEXT, name TEXT);"
        execute(schema + "INSERT INTO threads VALUES ('t', 'prompt', 'Old');", in: "state_9.sqlite")
        execute(
            // Codex uses WAL and leaves no side files behind when it quits.
            "PRAGMA journal_mode=WAL;" + schema + "INSERT INTO threads VALUES ('t', 'prompt', 'Named'), ('u', 'prompt', NULL);",
            in: "state_10.sqlite"
        )
        #expect(ConversationTitleReader(codexDirectory: directory).codexTitles() == ["t": "Named"])
    }

    @Test
    func codexFallsBackToTheIndexWhenTheDatabaseHasNoNames() throws {
        execute("CREATE TABLE threads (id TEXT, title TEXT);", in: "state_4.sqlite")
        _ = try write(
            """
            {"id":"t","thread_name":"First","updated_at":"2026-01-01T00:00:00Z"}
            {"id":"t","thread_name":"Renamed","updated_at":"2026-01-02T00:00:00Z"}
            """,
            to: "session_index.jsonl"
        )
        #expect(ConversationTitleReader(codexDirectory: directory).codexTitles() == ["t": "Renamed"])
    }
}
