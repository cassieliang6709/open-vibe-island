import Foundation
import Testing
@testable import OpenIslandCore

struct OrcaCLITests {
    private final class Calls: @unchecked Sendable {
        var values: [String] = []
    }

    private static let agentList = """
    {"result":{"agents":[
      {"orcaSessionId":"chat-1","kind":"chat","agent":"claude","state":"done","title":"T","updatedAt":1000,
       "lastAssistantMessage":null,"worktreeId":"repo::/work/repo","workspace":"repo","hostId":"local"},
      {"orcaSessionId":"chat-2","kind":"chat","agent":"antigravity","state":"working","updatedAt":1000,
       "worktreeId":"folder:abc","workspace":"notes","hostId":"local"},
      {"orcaSessionId":null,"paneKey":"tab:leaf","kind":"terminal","agent":"codex","state":"waiting",
       "updatedAt":1000,"worktreeId":"repo::/work/repo","hostId":"local"},
      {"orcaSessionId":"remote","agent":"claude","state":"done","updatedAt":1000,"hostId":"server"}
    ]}}
    """
    private static let terminalList = """
    {"result":{"terminals":[{"handle":"term_1","tabId":"tab","leafId":"other"},
                            {"handle":"term_2","tabId":"tab","leafId":"leaf"}]}}
    """

    private func cli(recording calls: Calls) -> OrcaCLI {
        OrcaCLI { arguments in
            calls.values.append(arguments.joined(separator: " "))
            switch arguments.prefix(2) {
            case ["agent", "list"]: return Self.agentList
            case ["terminal", "list"]: return Self.terminalList
            default: return "{}"
            }
        }
    }

    @Test
    func listsLocalAgentsOnly() {
        #expect(cli(recording: Calls()).agents()?.map(\.reference) == ["chat-1", "chat-2", "tab:leaf"])
    }

    @Test
    func unreadableOutputIsNotAnEmptyList() {
        #expect(OrcaCLI { _ in nil }.agents() == nil)
        #expect(OrcaCLI { _ in "not json" }.agents() == nil)
    }

    @Test
    func focusesTheClosestThingOrcaCanShow() {
        let calls = Calls()
        let cli = cli(recording: calls)

        #expect(cli.focusAgent(reference: "chat-1"))
        #expect(calls.values.last == "worktree activate --worktree id:repo::/work/repo --json")
        #expect(cli.focusAgent(reference: "tab:leaf"))
        #expect(calls.values.last == "terminal switch --terminal term_2 --json")
        #expect(!cli.focusAgent(reference: "chat-2"))
        #expect(!cli.focusAgent(reference: "unknown"))
        #expect(calls.values.last == "agent list --json")
    }
}
