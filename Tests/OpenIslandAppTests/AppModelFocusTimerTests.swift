import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

@MainActor
@Suite(.serialized)
struct AppModelFocusTimerTests {
    private let fixture = TaskFixture()
    private let start = Date.now

    /// A model on a temp database, with `titles` as today's tasks. The focus
    /// feature stays off so `AppModel` writes no setting.
    private func makeModel(_ titles: [String]) -> AppModel {
        let model = AppModel()
        model.taskBoard.connect(storeURL: fixture.storeURL, diaryDirectory: fixture.diaryDirectory)
        for title in titles { model.taskBoard.add(title: title) }
        return model
    }

    private func blocks() throws -> [FocusBlockRecord] {
        try TaskStore(url: fixture.storeURL).focusBlocks(since: start.addingTimeInterval(-60))
    }

    private func cleanUp(_ model: AppModel) {
        model.focusTimer.stop()
        model.scheduleFocusTimerExpiry()
        UserDefaults.standard.removeObject(forKey: AppModel.focusTimerStateDefaultsKey)
    }

    @Test func doneCompletesTheTaskAndPromotesTheNextWithoutStartingIt() throws {
        let model = makeModel(["A", "B", "C"])
        defer { cleanUp(model) }
        let a = try #require(model.taskBoard.current)
        model.taskBoard.enqueue(try #require(model.taskBoard.upcoming.last).id)

        model.startFocusBlock(now: start)
        #expect(model.focusTimer.taskID == a.id)
        #expect(model.focusTimer.remaining(at: start) == 25 * 60)
        #expect(model.taskBoard.current?.status == .active)

        let end = start.addingTimeInterval(600)
        model.finishFocusBlock(now: end)
        #expect(model.focusTimer.phase == .idle)
        #expect(model.taskBoard.current?.title == "C")
        #expect(model.taskBoard.current?.status == .todo)
        #expect(model.focusDraftTask == "C")
        #expect(model.taskBoard.doneCount == 1)
        let block = try #require(try blocks().first)
        #expect(block.taskID == a.id && block.outcome == .done)
        #expect(abs(try #require(block.endedAt).timeIntervalSince(end)) < 0.01)
    }

    @Test func extendingRunsTheSameTaskInANewBlock() throws {
        let model = makeModel(["A", "B"])
        defer { cleanUp(model) }
        model.extendFocusBlock(now: start)
        #expect(model.focusTimer.phase == .idle)

        model.startFocusBlock(now: start)
        let taskID = model.focusTimer.taskID
        model.skipFocusBlock(now: start.addingTimeInterval(60))
        model.extendFocusBlock(minutes: 15, now: start.addingTimeInterval(120))
        #expect(model.focusTimer.taskID == taskID)
        #expect(model.focusTimer.phase == .running(endsAt: start.addingTimeInterval(120 + 15 * 60)))
        #expect(try blocks().map(\.outcome) == [.notYet, nil])
        #expect(try blocks().map(\.plannedMinutes) == [25, 15])
    }

    @Test func notYetKeepsTheTaskCurrent() {
        let model = makeModel(["A", "B"])
        defer { cleanUp(model) }
        model.startFocusBlock(now: start)
        model.skipFocusBlock(now: start.addingTimeInterval(60))
        model.answerFocusBlock(done: false, now: start.addingTimeInterval(70))
        #expect(model.taskBoard.current?.title == "A")
        #expect(model.taskBoard.doneCount == 0)
    }

    @Test func aTypedDraftBecomesATaskAndRuns() {
        let model = makeModel(["A"])
        defer { cleanUp(model) }
        model.focusDraftTask = "Typed"
        model.startFocusBlock(now: start)
        #expect(model.focusTimer.task == "Typed")
        #expect(model.taskBoard.current?.title == "Typed")
        #expect(model.taskBoard.upcoming.map(\.title) == ["A"])
    }

    @Test func aBlockSavedByAnOlderVersionStillCompletesItsTask() {
        let model = makeModel(["三件套", "B"])
        defer { cleanUp(model) }
        model.focusTimer = FocusTimerState(phase: .timeUp, task: "14:00–14:15 三件套")
        model.answerFocusBlock(done: true, now: start)
        #expect(model.taskBoard.current?.title == "B")
        #expect(model.taskBoard.doneCount == 1)
    }

    @Test func worksWithoutADatabase() {
        let model = AppModel()
        defer { cleanUp(model) }
        model.focusDraftTask = "Typed"
        model.startFocusBlock(now: start)
        #expect(model.focusTimer.task == "Typed")
        #expect(model.focusTimer.taskID == nil)
        model.finishFocusBlock(now: start.addingTimeInterval(60))
        #expect(model.focusTimer.phase == .idle)
    }
}
