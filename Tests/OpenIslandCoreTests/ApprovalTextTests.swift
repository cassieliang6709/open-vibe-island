import Testing
@testable import OpenIslandCore

struct ApprovalTextTests {
    @Test
    func keepsLongCommandsWhole() {
        let command = "echo " + String(repeating: "a", count: 500) + "\nrm -rf build"
        #expect(ApprovalText.make(from: .object(["command": .string(command)])) == command)
    }

    @Test
    func showsArgumentsThatChangeWhatTheCommandDoes() {
        let input: CodexHookJSONValue = .object([
            "command": .string("ls"),
            "description": .string("List files"),
            "timeout": .number(5000),
            "dangerouslyDisableSandbox": .boolean(true),
        ])
        #expect(ApprovalText.make(from: input) == "ls\ndangerouslyDisableSandbox: true")
    }

    @Test
    func showsFileContentAfterThePath() {
        let input: CodexHookJSONValue = .object(["content": .string("hi"), "file_path": .string("/tmp/a")])
        #expect(ApprovalText.make(from: input) == "/tmp/a\ncontent: hi")
    }

    @Test
    func refusesTruncatedJSON() {
        #expect(ApprovalText.make(fromJSON: #"{"command":"rm -rf bu"#) == nil)
        #expect(ApprovalText.make(fromJSON: #"{"command":"ls"}"#) == "ls")
    }

    @Test
    func missingInputHasNoText() {
        #expect(ApprovalText.make(from: nil) == nil)
        #expect(ApprovalText.make(from: .object([:])) == nil)
    }
}
