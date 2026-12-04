import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
@Suite(.serialized)
struct AppModelWaitingOnYouTests {
    init() {
        UserDefaults.standard.removeObject(forKey: AppModel.waitingOnYouDefaultsKey)
    }

    private func questionSession(id: String, at date: Date) -> AgentSession {
        AgentSession(
            id: id,
            title: "Claude · repo",
            tool: .claudeCode,
            phase: .completed,
            summary: "",
            updatedAt: date,
            claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: "要不要我把测试也补上？")
        )
    }

    @Test
    func surfacesUnansweredQuestionAfterThreshold() {
        let model = AppModel()
        let start = Date()
        model.state = SessionState(sessions: [questionSession(id: "q1", at: start)])
        model.refreshWaitingOnYou(now: start)
        #expect(model.waitingOnYouSessionIDs.isEmpty)

        model.refreshWaitingOnYou(now: start.addingTimeInterval(16 * 60))
        #expect(model.waitingOnYouSessionIDs == ["q1"])
        #expect(model.waitingOnYouSessions.map(\.id) == ["q1"])
    }

    @Test
    func snoozeAndDismissHideTheSessionWithoutEndingIt() {
        let model = AppModel()
        let start = Date()
        model.state = SessionState(sessions: [
            questionSession(id: "a", at: start),
            questionSession(id: "b", at: start),
        ])
        model.refreshWaitingOnYou(now: start)
        let later = start.addingTimeInterval(16 * 60)
        model.refreshWaitingOnYou(now: later)
        #expect(Set(model.waitingOnYouSessionIDs) == ["a", "b"])

        model.snoozeWaitingOnYou(model.state.session(id: "a")!, now: later)
        model.dismissWaitingOnYou(model.state.session(id: "b")!, now: later)

        #expect(model.waitingOnYouSessionIDs.isEmpty)
        #expect(model.state.session(id: "b")?.isSessionEnded == false)
    }
}
