import Foundation
import Testing
@testable import OpenIslandCore

struct FocusModePolicyTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func everyKindIsDeferredInFocusModeAndPresentedOtherwise() {
        for kind in InterruptionKind.allCases {
            #expect(FocusModePolicy.decide(isInFocusMode: true, kind: kind) == .defer)
            #expect(FocusModePolicy.decide(isInFocusMode: false, kind: kind) == .present)
        }
    }

    @Test func onlyRunningAndPausedCountAsFocus() {
        #expect(FocusModePolicy.isFocusPhase(.running(endsAt: t0)))
        #expect(FocusModePolicy.isFocusPhase(.paused(remaining: 60)))
        #expect(!FocusModePolicy.isFocusPhase(.timeUp))
        #expect(!FocusModePolicy.isFocusPhase(.idle))
    }

    @Test func kindFromEvent() {
        let completed = AgentEvent.sessionCompleted(SessionCompleted(sessionID: "s", summary: "", timestamp: t0))
        let interrupted = AgentEvent.sessionCompleted(
            SessionCompleted(sessionID: "s", summary: "", timestamp: t0, isInterrupt: true)
        )
        #expect(InterruptionKind(event: completed) == .completion)
        #expect(InterruptionKind(event: interrupted) == nil)
    }

    @Test func priorityOrder() {
        #expect(InterruptionKind.permission.priority > InterruptionKind.question.priority)
        #expect(InterruptionKind.question.priority > InterruptionKind.completion.priority)
    }
}

struct DeferredInboxTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func summaryOrdersPermissionThenQuestionThenCompletion() {
        var inbox = DeferredInbox()
        inbox.add(sessionID: "done", kind: .completion, at: t0)
        inbox.add(sessionID: "ask", kind: .question, at: t0.addingTimeInterval(1))
        inbox.add(sessionID: "approve", kind: .permission, at: t0.addingTimeInterval(2))
        #expect(inbox.summary.map(\.sessionID) == ["approve", "ask", "done"])
    }

    @Test func sameKindSortsOldestFirst() {
        var inbox = DeferredInbox()
        inbox.add(sessionID: "b", kind: .completion, at: t0.addingTimeInterval(5))
        inbox.add(sessionID: "a", kind: .completion, at: t0)
        #expect(inbox.summary.map(\.sessionID) == ["a", "b"])
    }

    @Test func dedupesBySessionKeepingHighestPriorityAndLatestTime() {
        var inbox = DeferredInbox()
        inbox.add(sessionID: "s", kind: .question, at: t0)
        inbox.add(sessionID: "s", kind: .permission, at: t0.addingTimeInterval(10))
        inbox.add(sessionID: "s", kind: .completion, at: t0.addingTimeInterval(20))
        #expect(inbox.count == 1)
        let item = inbox.summary[0]
        #expect(item.kind == .permission)
        #expect(item.receivedAt == t0.addingTimeInterval(20))
        #expect(item.firstReceivedAt == t0)
    }

    @Test func drainReturnsSummaryAndEmpties() {
        var inbox = DeferredInbox()
        inbox.add(sessionID: "s", kind: .completion, at: t0)
        let drained = inbox.drain()
        #expect(drained.map(\.sessionID) == ["s"])
        #expect(inbox.isEmpty)
    }
}
