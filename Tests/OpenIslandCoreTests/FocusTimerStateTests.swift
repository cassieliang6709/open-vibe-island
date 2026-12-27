import Foundation
import Testing
@testable import OpenIslandCore

struct FocusTimerStateTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let block: TimeInterval = 25 * 60

    @Test func startRunsForTheBlockAndExpiresOnce() {
        var state = FocusTimerState()
        state.start(task: "  Write  ", duration: block, now: t0)
        #expect(state.task == "Write")
        #expect(state.remaining(at: t0) == block)
        let early = state.expireIfDue(now: t0.addingTimeInterval(block - 1))
        let due = state.expireIfDue(now: t0.addingTimeInterval(block))
        #expect(!early && due)
        #expect(state.phase == .timeUp)
        let again = state.expireIfDue(now: t0.addingTimeInterval(block + 5))
        #expect(!again)
    }

    @Test func blankTaskDoesNotStart() {
        var state = FocusTimerState()
        state.start(task: "  ", duration: block, now: t0)
        #expect(state.phase == .idle)
    }

    @Test func pauseFreezesRemainingAndResumeShiftsEnd() {
        var state = FocusTimerState()
        state.start(task: "A", duration: block, now: t0)
        state.pause(now: t0.addingTimeInterval(60))
        #expect(state.phase == .paused(remaining: block - 60))
        #expect(state.remaining(at: t0.addingTimeInterval(9_999)) == block - 60)

        let resumeAt = t0.addingTimeInterval(600)
        state.resume(now: resumeAt)
        #expect(state.phase == .running(endsAt: resumeAt.addingTimeInterval(block - 60)))
        let expired = state.expireIfDue(now: t0.addingTimeInterval(block))
        #expect(!expired)
    }

    @Test func skipGoesToDoneQuestion() {
        var state = FocusTimerState()
        state.start(task: "A", duration: block, now: t0)
        state.skip(now: t0)
        #expect(state.phase == .timeUp)
    }

    @Test func doneSuggestsNextOpenTodoAndRemembersIt() {
        let todos = ["A", "B", "C"]
        var state = FocusTimerState()
        state.start(task: "A", duration: block, now: t0)
        state.skip(now: t0)
        let next = state.answer(done: true, todos: todos, day: "2026-12-27")
        #expect(next == "B")
        #expect(state.phase == .idle)
        #expect(state.suggestedTask(from: todos, day: "2026-12-27") == "B")
        // A new day forgets yesterday's done list.
        #expect(state.suggestedTask(from: todos, day: "2026-12-28") == "A")
    }

    @Test func notYetKeepsTheSameTask() {
        var state = FocusTimerState()
        state.start(task: "A", duration: block, now: t0)
        state.expireIfDue(now: t0.addingTimeInterval(block))
        let next = state.answer(done: false, todos: ["A", "B"], day: "d")
        #expect(next == "A")
        #expect(state.completedTasks.isEmpty)
    }

    @Test func doneWithEveryTodoHandledPrefillsNothing() {
        var state = FocusTimerState(completedTasks: ["A"], completedDay: "d")
        state.start(task: "B", duration: block, now: t0)
        state.skip(now: t0)
        let next = state.answer(done: true, todos: ["A", "B"], day: "d")
        #expect(next == "")
    }

    @Test func roundTripsThroughCodable() throws {
        var state = FocusTimerState()
        state.start(task: "A", duration: block, now: t0)
        let data = try JSONEncoder().encode(state)
        #expect(try JSONDecoder().decode(FocusTimerState.self, from: data) == state)
    }

    /// JSON written before tasks had IDs.
    @Test func decodesStateSavedByOlderVersions() throws {
        let json = #"{"phase":{"running":{"endsAt":800000000}},"task":"A","completedTasks":["B"],"completedDay":"d"}"#
        let state = try JSONDecoder().decode(FocusTimerState.self, from: Data(json.utf8))
        #expect(state.phase == .running(endsAt: Date(timeIntervalSinceReferenceDate: 800_000_000)))
        #expect(state.task == "A" && state.completedTasks == ["B"])
        #expect(state.taskID == nil && state.blockID == nil && state.endedAt == nil)
    }

    @Test func remembersWhenWorkStoppedUntilAnswered() {
        let id = UUID()
        var state = FocusTimerState()
        state.start(task: "A", taskID: id, duration: block, now: t0)
        // The Mac slept through the end of the block.
        state.expireIfDue(now: t0.addingTimeInterval(block * 3))
        #expect(state.endedAt == t0.addingTimeInterval(block))
        #expect(state.taskID == id)
        state.answer(done: false, todos: [], day: "d")
        #expect(state.endedAt == nil && state.taskID == nil)
    }

    @Test func countdownFormatting() {
        #expect(FocusTimerFormat.countdown(25 * 60) == "25:00")
        #expect(FocusTimerFormat.countdown(59.2) == "1:00")
        #expect(FocusTimerFormat.countdown(0) == "0:00")
        #expect(FocusTimerFormat.countdown(3_725) == "1:02:05")
    }
}
