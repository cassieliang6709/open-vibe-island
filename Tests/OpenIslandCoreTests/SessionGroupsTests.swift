import Foundation
import Testing
@testable import OpenIslandCore

struct SessionGroupsTests {
    private let launch = Date(timeIntervalSince1970: 1_000_000)

    private func at(_ minutes: Double) -> Date {
        launch.addingTimeInterval(minutes * 60)
    }

    private func session(
        _ id: String,
        _ phase: SessionPhase,
        at date: Date,
        reply: String? = "All tests pass.",
        firstSeenAt: Date? = nil,
        orcaReference: String? = nil
    ) -> AgentSession {
        AgentSession(
            id: id,
            title: "Claude · repo",
            tool: .claudeCode,
            phase: phase,
            summary: "",
            updatedAt: date,
            firstSeenAt: firstSeenAt,
            jumpTarget: orcaReference.map {
                JumpTarget(terminalApp: "Orca", workspaceName: "repo", paneTitle: "", terminalSessionID: $0)
            },
            claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: reply)
        )
    }

    private func unseenIDs(_ sessions: [AgentSession], _ log: SessionAttentionLog) -> [String] {
        SessionGroups(sessions: sessions, log: log).unseenFinished.map(\.id)
    }

    @Test
    func sortsEachGroup() {
        let sessions = [
            session("wait-new", .waitingForAnswer, at: at(5)),
            session("wait-old", .waitingForApproval, at: at(1)),
            session("run-old", .running, at: at(9), firstSeenAt: at(1)),
            session("run-new", .running, at: at(3), firstSeenAt: at(2)),
            session("done-old", .completed, at: at(2)),
            session("done-new", .completed, at: at(4)),
            session("idle", .completed, at: at(-30)),
        ]
        var log = SessionAttentionLog(trackingStartedAt: launch)
        log.observe(sessions, now: at(10))

        let groups = SessionGroups(sessions: sessions, log: log)
        #expect(groups.waiting.map(\.id) == ["wait-old", "wait-new"])
        #expect(groups.unseenFinished.map(\.id) == ["done-new", "done-old"])
        #expect(groups.running.map(\.id) == ["run-new", "run-old"])
        #expect(groups.idle.map(\.id) == ["idle"])
    }

    @Test
    func activityWhileWaitingDoesNotResetTheWait() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        var first = session("a", .waitingForAnswer, at: at(1))
        first.questionPrompt = QuestionPrompt(title: "Which one?", options: ["A"])
        let second = session("b", .waitingForApproval, at: at(2))
        log.observe([first, second], now: at(2))
        first.updatedAt = at(8)
        log.observe([first, second], now: at(8))
        #expect(SessionGroups(sessions: [first, second], log: log).waiting.map(\.id) == ["a", "b"])

        first.questionPrompt = QuestionPrompt(title: "And this?", options: ["B"])
        log.observe([first, second], now: at(9))
        #expect(SessionGroups(sessions: [first, second], log: log).waiting.map(\.id) == ["b", "a"])
    }

    @Test
    func seenTurnStaysSeenUntilTheNextOne() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        log.observe([session("a", .running, at: at(1))], now: at(1))
        var done = session("a", .completed, at: at(2))
        log.observe([done], now: at(2))
        #expect(unseenIDs([done], log) == ["a"])

        log.markSeen(done, now: at(3))
        done.updatedAt = at(4)
        log.observe([done], now: at(4))
        #expect(unseenIDs([done], log).isEmpty)

        // Same words, new turn.
        log.observe([session("a", .running, at: at(5))], now: at(5))
        let again = session("a", .completed, at: at(6))
        log.observe([again], now: at(6))
        #expect(unseenIDs([again], log) == ["a"])
    }

    @Test
    func seenStateSurvivesARestartAndNoticesWorkDoneMeanwhile() throws {
        let long = "Rewrote the importer so it streams rows instead of loading the whole file, and "
        var log = SessionAttentionLog(trackingStartedAt: launch)
        let done = session("a", .completed, at: at(2), reply: long + "added\ntests.")
        log.observe([done], now: at(2))
        log.markSeen(done, now: at(3))

        var restored = try JSONDecoder().decode(
            SessionAttentionLog.self,
            from: JSONEncoder().encode(log)
        )
        restored.observe([], now: at(20))
        // The transcript scan returns a clipped copy with a later date.
        let rediscovered = session("a", .completed, at: at(21), reply: long + "…")
        restored.observe([rediscovered], now: at(22))
        #expect(unseenIDs([rediscovered], restored).isEmpty)

        let next = session("a", .completed, at: at(25), reply: "Also fixed the exporter.")
        restored.observe([next], now: at(26))
        #expect(unseenIDs([next], restored) == ["a"])
    }

    @Test
    func turnsFinishedBeforeTheFirstLaunchStartAsSeen() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        let old = session("old", .completed, at: at(-10))
        // Registry restores "running", then the transcript shows it finished.
        log.observe([old, session("restored", .running, at: at(-20))], now: at(1))
        let restored = session("restored", .completed, at: at(-5))
        log.observe([old, restored], now: at(1))
        #expect(unseenIDs([old, restored], log).isEmpty)
    }

    @Test
    func openedEndedAndMidTurnSessionsAreNotFinishedWork() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        let opened = session("opened", .completed, at: at(1), reply: nil)
        var midTurn = session("mid", .completed, at: at(1))
        midTurn.claudeMetadata?.currentTool = "Bash"
        var ended = session("ended", .completed, at: at(1))
        ended.isSessionEnded = true
        let all = [opened, midTurn, ended]
        log.observe(all, now: at(1))
        #expect(unseenIDs(all, log).isEmpty)
    }

    @Test
    func orcaCopiesOfOneChatShareTheirSeenState() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        let hooked = session("uuid", .completed, at: at(1), orcaReference: "chat-1")
        log.observe([hooked], now: at(1))
        log.markSeen(hooked, now: at(2))

        var closed = hooked
        closed.isSessionEnded = true
        let listed = session("orca:chat-1", .completed, at: at(3), orcaReference: "chat-1")
        log.observe([closed, listed], now: at(4))
        #expect(unseenIDs([listed], log).isEmpty)
    }

    @Test
    func plainTextQuestionsWaitInsteadOfCountingAsFinished() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        let sessions = [
            session("asks", .completed, at: at(1)),
            session("done", .completed, at: at(2)),
            session("approval", .waitingForApproval, at: at(3)),
        ]
        log.observe(sessions, now: at(3))
        let groups = SessionGroups(sessions: sessions, log: log).movingToWaiting(["asks", "approval"])
        #expect(groups.waiting.map(\.id) == ["approval", "asks"])
        #expect(groups.unseenFinished.map(\.id) == ["done"])
        #expect(groups.idle.isEmpty)
    }

    @Test
    func forgetsSessionsGoneForAWeek() {
        var log = SessionAttentionLog(trackingStartedAt: launch)
        log.observe([session("a", .completed, at: at(1))], now: at(1))
        log.observe([], now: at(60))
        #expect(log.entries.count == 1)
        log.observe([], now: at(8 * 24 * 60))
        #expect(log.entries.isEmpty)
    }
}
