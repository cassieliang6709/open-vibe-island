import Foundation
import Testing
@testable import OpenIslandCore

struct OrcaSessionMergerTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func agent(
        _ reference: String,
        _ state: String,
        minutesAgo: Double = 1,
        agent: String = "claude",
        reply: String? = "All tests pass.",
        path: String? = "/work/repo"
    ) -> OrcaAgent {
        OrcaAgent(
            orcaSessionId: reference,
            paneKey: nil,
            agent: agent,
            state: state,
            title: "Fix the login flow",
            lastAssistantMessage: reply,
            updatedAt: (now.timeIntervalSince1970 - minutesAgo * 60) * 1_000,
            worktreeId: path.map { "repo-id::\($0)" } ?? "folder:abc",
            workspace: "repo",
            hostId: "local"
        )
    }

    private func hookSession(
        _ id: String,
        _ phase: SessionPhase = .running,
        minutesAgo: Double = 5,
        reference: String? = nil,
        reply: String? = nil,
        directory: String = "/work/repo"
    ) -> AgentSession {
        var session = AgentSession(
            id: id,
            title: "Claude · repo",
            tool: .claudeCode,
            phase: phase,
            summary: "",
            updatedAt: now.addingTimeInterval(-minutesAgo * 60),
            jumpTarget: JumpTarget(
                terminalApp: "Orca",
                workspaceName: "repo",
                paneTitle: "",
                workingDirectory: directory,
                terminalSessionID: reference
            ),
            claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: reply)
        )
        session.isHookManaged = true
        return session
    }

    @Test
    func agentWithoutHooksGetsItsOwnRow() throws {
        let result = OrcaSessionMerger.merge(
            [agent("a", "working", agent: "antigravity"), agent("b", "done", agent: "brand-new-agent")],
            into: [],
            now: now
        )

        #expect(result.sessions.map(\.id) == ["orca:a", "orca:b"])
        #expect(result.sessions.map(\.tool) == [.antigravity, .other])
        #expect(result.sessions.map(\.phase) == [.running, .completed])
        #expect(result.sessions.allSatisfy { $0.isHostedByOrca && $0.isVisibleInIsland })
        #expect(result.titles["orca:a"] == "Fix the login flow")
        #expect(result.newRequests.isEmpty)
    }

    @Test
    func hookSessionWithTheSameReferenceIsNotListedTwice() {
        let row = OrcaSessionMerger.merge([agent("a", "working")], into: [], now: now).sessions
        let result = OrcaSessionMerger.merge(
            [agent("a", "working")],
            into: row + [hookSession("claude-1", reference: "a")],
            now: now
        )

        #expect(result.sessions.map(\.id) == ["claude-1"])
        #expect(result.aliveSessionIDs == ["claude-1"])
        #expect(result.titles == ["claude-1": "Fix the login flow"])
    }

    @Test
    func sessionsWithoutReferenceAreLinkedByReplyThenByWorktree() {
        let reply = "The login flow now refreshes the token before it expires."
        let result = OrcaSessionMerger.merge(
            [agent("a", "done", reply: reply), agent("b", "working", reply: "Something else entirely."),
             agent("c", "done", reply: nil, path: "/work/other")],
            into: [
                hookSession("claude-1", reply: reply + "\nMore detail."),
                hookSession("claude-2", directory: "/work/other/Sources"),
            ],
            now: now
        )

        #expect(result.sessions.first { $0.id == "claude-1" }?.orcaReference == "a")
        #expect(result.sessions.first { $0.id == "claude-2" }?.orcaReference == "c")
        #expect(result.sessions.map(\.id).sorted() == ["claude-1", "claude-2", "orca:b"])
    }

    @Test
    func twoSessionsInOneWorktreeAreNotGuessedApart() {
        let result = OrcaSessionMerger.merge(
            [agent("a", "working", reply: nil)],
            into: [hookSession("claude-1"), hookSession("claude-2")],
            now: now
        )

        #expect(result.sessions.allSatisfy { $0.isListedByOrcaOnly || $0.orcaReference == nil })
    }

    @Test
    func stoppingByHandEndsARunningHookSession() {
        let stopped = OrcaSessionMerger.merge(
            [agent("a", "done", minutesAgo: 1)],
            into: [hookSession("claude-1", minutesAgo: 5, reference: "a")],
            now: now
        )
        // Orca's snapshot predates the new prompt.
        let resumed = OrcaSessionMerger.merge(
            [agent("a", "done", minutesAgo: 5)],
            into: [hookSession("claude-1", minutesAgo: 1, reference: "a")],
            now: now
        )

        #expect(stopped.sessions[0].phase == .completed)
        #expect(resumed.sessions[0].phase == .running)
    }

    @Test
    func requestIsReportedOnceAndKeepsItsIdentity() throws {
        let waiting = agent("a", "blocked")
        let first = OrcaSessionMerger.merge([waiting], into: [], now: now)
        let request = try #require(first.newRequests.first)
        #expect(request.request.requiresTerminalApproval)

        var state = SessionState(sessions: first.sessions)
        state.apply(.permissionRequested(request))
        let second = OrcaSessionMerger.merge([waiting], into: state.sessions, now: now)
        #expect(second.newRequests.isEmpty)
        #expect(second.sessions.first?.phase == .waitingForApproval)
        #expect(second.sessions.first?.permissionRequest?.id == request.request.id)

        let answered = OrcaSessionMerger.merge([agent("a", "working")], into: second.sessions, now: now)
        #expect(answered.sessions.first?.phase == .running)
        #expect(answered.sessions.first?.permissionRequest == nil)
    }

    @Test
    func dropsOldAndUnlistedRows() {
        let row = OrcaSessionMerger.merge([agent("gone", "done")], into: [], now: now).sessions
        let result = OrcaSessionMerger.merge(
            [agent("old", "done", minutesAgo: 25 * 60), agent("twice", "done"), agent("twice", "done")],
            into: row,
            now: now
        )

        #expect(result.sessions.map(\.id) == ["orca:twice"])
    }
}
