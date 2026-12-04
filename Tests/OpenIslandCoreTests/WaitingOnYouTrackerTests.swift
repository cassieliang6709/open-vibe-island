import Foundation
import Testing
@testable import OpenIslandCore

struct WaitingOnYouTrackerTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func session(
        id: String = "s1",
        phase: SessionPhase = .completed,
        message: String?,
        ended: Bool = false
    ) -> AgentSession {
        var session = AgentSession(
            id: id,
            title: "Claude · repo",
            tool: .claudeCode,
            phase: phase,
            summary: "",
            updatedAt: start,
            claudeMetadata: ClaudeSessionMetadata(lastAssistantMessage: message)
        )
        session.isSessionEnded = ended
        return session
    }

    @Test(arguments: [
        "要不要我顺手把移动端导航也改了？",
        "Want me to open a PR?",
        "改完了。\n\n**要不要**一起改测试",
        "Done.\nShould I also update the docs",
        "Which option do you prefer?**",
        "方案 A 和 B 你决定。",
    ])
    func detectsQuestions(_ message: String) {
        #expect(WaitingOnYouTracker.looksLikeQuestion(message))
    }

    @Test(arguments: [
        "已经修好了，测试全部通过。",
        "Done. Let me know if you need anything else.",
        "检查是否通过：通过。",
        "",
        "What changed?\n\nAll three files are updated and the build is green.",
    ])
    func ignoresStatements(_ message: String) {
        #expect(!WaitingOnYouTracker.looksLikeQuestion(message))
    }

    @Test func surfacesOnlyAfterThreshold() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)

        #expect(tracker.waitingSessionIDs(now: start.addingTimeInterval(14 * 60)).isEmpty)
        #expect(tracker.waitingSessionIDs(now: start.addingTimeInterval(15 * 60)) == ["s1"])
    }

    @Test func replyingClearsTheEntry() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.observe([session(phase: .running, message: "Want me to fix it?")], now: start.addingTimeInterval(60))

        #expect(tracker.entries.isEmpty)
    }

    @Test func keepsEntriesWhileTheSessionIsBrieflyAbsent() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        // App relaunch: state is empty until registries restore.
        tracker.observe([], now: start.addingTimeInterval(60))
        tracker.observe([session(message: "Want me to fix it?")], now: start.addingTimeInterval(120))

        #expect(tracker.askedAt(sessionID: "s1") == start)
    }

    @Test func dropsAbsentEntriesAfterRetention() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.observe([], now: start.addingTimeInterval(WaitingOnYouTracker.absentEntryRetention))

        #expect(tracker.entries.isEmpty)
    }

    @Test func ignoresEndedRunningAndNonQuestionSessions() {
        var tracker = WaitingOnYouTracker()
        tracker.observe(
            [
                session(id: "ended", message: "Want me to fix it?", ended: true),
                session(id: "running", phase: .running, message: "Want me to fix it?"),
                session(id: "statement", message: "All done."),
                session(id: "empty", message: nil),
            ],
            now: start
        )

        #expect(tracker.entries.isEmpty)
    }

    @Test func keepsAskedAtWhileTheSameQuestionStaysOpen() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.observe([session(message: "Want me to fix it?")], now: start.addingTimeInterval(600))

        #expect(tracker.askedAt(sessionID: "s1") == start)
    }

    @Test func newQuestionResetsSnoozeAndDismiss() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.dismiss(sessionID: "s1")
        #expect(tracker.waitingSessionIDs(now: start.addingTimeInterval(3_600)).isEmpty)

        let later = start.addingTimeInterval(7_200)
        tracker.observe([session(message: "Should I also bump the version?")], now: later)

        #expect(tracker.entries["s1"]?.isDismissed == false)
        #expect(tracker.waitingSessionIDs(now: later.addingTimeInterval(15 * 60)) == ["s1"])
    }

    @Test func snoozeHidesUntilTheGivenTime() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        let wakeUp = start.addingTimeInterval(10 * 3_600)
        tracker.snooze(sessionID: "s1", until: wakeUp)

        #expect(tracker.waitingSessionIDs(now: wakeUp.addingTimeInterval(-1)).isEmpty)
        #expect(tracker.waitingSessionIDs(now: wakeUp) == ["s1"])
    }

    @Test func reminderSoundRingsOncePerQuestion() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)

        #expect(tracker.takeSessionsDueForReminderSound(now: start.addingTimeInterval(3_600)).isEmpty)
        #expect(tracker.takeSessionsDueForReminderSound(now: start.addingTimeInterval(7_200)) == ["s1"])
        #expect(tracker.takeSessionsDueForReminderSound(now: start.addingTimeInterval(7_300)).isEmpty)
    }

    @Test func dismissedQuestionsNeverRing() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.dismiss(sessionID: "s1")

        #expect(tracker.takeSessionsDueForReminderSound(now: start.addingTimeInterval(7_200)).isEmpty)
    }

    @Test func oldestQuestionComesFirst() {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(id: "old", message: "Want me to fix it?")], now: start)
        tracker.observe(
            [
                session(id: "old", message: "Want me to fix it?"),
                session(id: "new", message: "要不要合并？"),
            ],
            now: start.addingTimeInterval(60)
        )

        #expect(tracker.waitingSessionIDs(now: start.addingTimeInterval(3_600)) == ["old", "new"])
    }

    @Test func nextMorningIsTheComingNineOClock() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 22))!
        let earlyMorning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 7))!

        let fromEvening = WaitingOnYouTracker.nextMorning(after: evening, calendar: calendar)
        let fromEarly = WaitingOnYouTracker.nextMorning(after: earlyMorning, calendar: calendar)

        #expect(calendar.dateComponents([.day, .hour], from: fromEvening) == DateComponents(day: 5, hour: 9))
        #expect(calendar.dateComponents([.day, .hour], from: fromEarly) == DateComponents(day: 5, hour: 9))
    }

    @Test func roundTripsThroughCodable() throws {
        var tracker = WaitingOnYouTracker()
        tracker.observe([session(message: "Want me to fix it?")], now: start)
        tracker.snooze(sessionID: "s1", until: start.addingTimeInterval(100))

        let data = try JSONEncoder().encode(tracker)
        let decoded = try JSONDecoder().decode(WaitingOnYouTracker.self, from: data)

        #expect(decoded == tracker)
    }
}
