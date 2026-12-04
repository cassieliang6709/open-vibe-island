import Foundation
import Testing
@testable import OpenIslandCore

struct ClaudeDesktopTitlesTests {
    @Test
    func parseHeaderTakesSessionIDsAndFirstTitle() {
        let header = #"{"recordKind":"ccd","sessionId":"local_1","cliSessionId":"cli-a","cwd":"/tmp","title":"这是\"什么\"意思","enabledMcpTools":{"x":{"title":"Make changes"}},"lastAssistantCliSessionId":"cli-b"}"#

        let parsed = ClaudeDesktopTitleIndex.parseHeader(header)

        #expect(parsed.sessionIDs == ["cli-a", "cli-b"])
        #expect(parsed.title == "这是\"什么\"意思")
    }

    @Test
    func refreshMapsSessionIDsToTitlesAndPicksUpRenames() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("account/org", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }

        let record = root.appendingPathComponent("local_1.json")
        try #"{"cliSessionId":"cli-a","title":"First"}"#.write(to: record, atomically: true, encoding: .utf8)
        try #"{"cliSessionId":"cli-c"}"#.write(to: root.appendingPathComponent("local_2.json"), atomically: true, encoding: .utf8)
        try "ignored".write(to: root.appendingPathComponent("other.json"), atomically: true, encoding: .utf8)

        let index = ClaudeDesktopTitleIndex(rootURL: root.deletingLastPathComponent())
        #expect(index.refresh() == ["cli-a": "First"])

        try #"{"cliSessionId":"cli-a","title":"Renamed"}"#.write(to: record, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: record.path)
        #expect(index.refresh() == ["cli-a": "Renamed"])
    }
}
