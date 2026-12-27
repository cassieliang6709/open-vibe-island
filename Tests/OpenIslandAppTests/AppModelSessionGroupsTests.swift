import Foundation
import Testing
@testable import OpenIslandApp
@testable import OpenIslandCore

@MainActor
@Suite(.serialized)
struct AppModelSessionGroupsTests {
    init() {
        UserDefaults.standard.removeObject(forKey: AppModel.sessionAttentionDefaultsKey)
    }

    private final class JumpTargets: @unchecked Sendable {
        var values: [JumpTarget] = []
    }

    private func makeModel(_ jumps: JumpTargets = JumpTargets()) -> AppModel {
        AppModel(
            terminalJumpAction: { target in
                jumps.values.append(target)
                return ""
            },
            isNotificationSessionAlreadyFrontmost: { _ in true }
        )
    }

    private func session(
        _ id: String,
        _ phase: SessionPhase,
        at date: Date = .now.addingTimeInterval(1),
        app: String = "Claude.app",
        prompt: String? = nil,
        workspace: String = "repo"
    ) -> AgentSession {
        var session = AgentSession(
            id: id,
            title: "Claude · \(workspace)",
            tool: .claudeCode,
            phase: phase,
            summary: "",
            updatedAt: date,
            jumpTarget: JumpTarget(
                terminalApp: app,
                workspaceName: workspace,
                paneTitle: id,
                workingDirectory: "/work/\(id)"
            ),
            claudeMetadata: ClaudeSessionMetadata(
                initialUserPrompt: prompt,
                lastAssistantMessage: phase == .completed ? "All 12 tests pass." : nil
            )
        )
        session.isProcessAlive = true
        return session
    }

    private func finish(_ ids: [String], in model: AppModel) {
        model.state = SessionState(sessions: ids.map { session($0, .running) })
        model.state = SessionState(sessions: ids.map { session($0, .completed) })
    }

    private func unseenIDs(_ model: AppModel) -> [String] {
        model.sessionGroups.unseenFinished.map(\.id).sorted()
    }

    @Test
    func openingOrAcknowledgingMovesAFinishedSessionToIdle() throws {
        let model = makeModel()
        finish(["a", "b", "c"], in: model)
        #expect(unseenIDs(model) == ["a", "b", "c"])

        model.jumpToSession(try #require(model.state.session(id: "a")))
        #expect(unseenIDs(model) == ["b", "c"])
        model.markFinishedSeen(try #require(model.state.session(id: "b")))
        #expect(unseenIDs(model) == ["c"])
        model.markAllFinishedSeen()
        #expect(unseenIDs(model).isEmpty)
        #expect(model.sessionGroups.idle.count == 3)

        finish(["a"], in: model)
        #expect(unseenIDs(model) == ["a"])
    }

    @Test
    func seenStateSurvivesARestart() throws {
        let first = makeModel()
        finish(["a", "b"], in: first)
        first.markFinishedSeen(try #require(first.state.session(id: "a")))

        let second = makeModel()
        second.state = first.state
        #expect(unseenIDs(second) == ["b"])
    }

    @Test
    func sessionsFinishedBeforeTheFirstLaunchAreSeen() {
        let model = makeModel()
        model.state = SessionState(sessions: [session("old", .completed, at: .now.addingTimeInterval(-3_600))])
        #expect(unseenIDs(model).isEmpty)
        #expect(model.sessionGroups.idle.map(\.id) == ["old"])
    }

    @Test
    func unseenFinishedSessionOutlivesTheDesktopStalenessWindow() {
        let old = session("a", .completed, at: .now.addingTimeInterval(-3_600), app: "OpenCode.app")
        var openCode = old
        openCode.tool = .openCode
        let coordinator = ProcessMonitoringCoordinator()
        coordinator.stateAccessor = { SessionState(sessions: [openCode]) }
        func isAlive() -> Bool {
            coordinator.sessionIDsWithAliveProcesses(
                activeProcesses: [], isCodexAppRunning: false, isOpenCodeAppRunning: true
            ).contains("a")
        }

        #expect(!isAlive())
        coordinator.isUnseenFinished = { _ in true }
        #expect(isAlive())
    }

    @Test
    func rowsShowNameResultAndSource() {
        let model = makeModel()
        let scratch = session("a", .completed, app: "Orca", workspace: "scratch-2026-12-27-325b01")
        model.state = SessionState(sessions: [scratch])

        #expect(model.displayName(for: scratch) == "Orca")
        #expect(model.resultLine(for: scratch) == "All 12 tests pass")
        #expect(session("b", .running).sourceLabel == "Claude")
        #expect(model.resultLine(for: session("b", .running)) == nil)

        model.applySessionSources(.init(titles: ["a": "Fix the login flow"], orcaAgents: nil))
        #expect(model.displayName(for: scratch) == "Fix the login flow")
    }

    private func orcaAgent(_ state: String) -> OrcaAgent {
        OrcaAgent(
            orcaSessionId: "chat-1",
            agent: "antigravity",
            state: state,
            title: "Plan the release",
            lastAssistantMessage: "The release plan is ready for review.",
            updatedAt: Date.now.timeIntervalSince1970 * 1_000,
            workspace: "repo"
        )
    }

    @Test
    func orcaRequestWaitsAndIsAnsweredByOpeningOrca() async throws {
        let jumps = JumpTargets()
        let model = makeModel(jumps)
        model.applySessionSources(.init(orcaAgents: [orcaAgent("blocked")]))

        let waiting = try #require(model.sessionGroups.waiting.first)
        #expect(model.displayName(for: waiting) == "Plan the release")
        #expect(waiting.sourceLabel == "Orca")

        model.approvePermission(for: waiting.id, action: .allowOnce)
        #expect(model.sessionGroups.waiting.map(\.id) == [waiting.id])
        for _ in 0..<100 where jumps.values.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(jumps.values.first?.terminalSessionID == "chat-1")

        model.applySessionSources(.init(orcaAgents: [orcaAgent("done")]))
        #expect(unseenIDs(model) == [waiting.id])
        model.applySessionSources(.init(orcaAgents: []))
        #expect(model.state.sessions.isEmpty)
    }
}
