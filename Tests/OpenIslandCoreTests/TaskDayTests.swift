import Foundation
import Testing
@testable import OpenIslandCore

/// Carry-over, diary import and the current/queue arrangement.
struct TaskDayTests {
    private let yesterday = "2026-12-26"
    private let today = "2026-12-27"
    private let slot = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeStore() throws -> TaskStore {
        try TaskStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("task-day-\(UUID().uuidString)/tasks.sqlite"))
    }

    private func diaryTask(_ title: String, line: String, minutes: Double? = nil) -> NewTask {
        NewTask(
            title: title, day: today, startAt: minutes.map { _ in slot },
            endAt: minutes.map { slot.addingTimeInterval($0 * 60) }, diaryLine: line
        )
    }

    // MARK: Carry-over

    @Test func carriesOnlyTheUsersUnfinishedTasks() throws {
        let store = try makeStore()
        let old = try store.addTasks(["A", "B", "C", "D"].map { NewTask(title: $0, day: yesterday) }, by: .user)
        _ = try store.complete(old[1].id, by: .user)
        _ = try store.skip(old[2].id, by: .user)
        _ = try store.addTasks([NewTask(title: "AI", day: yesterday)], by: .ai("claude"))
        _ = try store.addTasks([NewTask(title: "New", day: today)], by: .user)

        #expect(try store.carryOverUnfinishedTasks(to: today) == 2)
        #expect(try store.tasks(day: today).map(\.title) == ["New", "A", "D"])
        #expect(try store.tasks(day: yesterday).map(\.title) == ["B", "C", "AI"])
        #expect(try store.carryOverUnfinishedTasks(to: today) == 0)
        #expect(try store.events(taskID: old[0].id).first?.action == "carry_over")
    }

    @Test func aLineRepeatedInTodaysNoteDoesNotShowTwice() throws {
        let store = try makeStore()
        let line = "- [ ] A"
        _ = try store.addTasks([NewTask(title: "A", day: yesterday, diaryLine: line)], by: .diary)
        _ = try store.addTasks([NewTask(title: "A", day: today, diaryLine: line)], by: .diary)
        #expect(try store.carryOverUnfinishedTasks(to: today) == 0)
        #expect(try store.tasks(statuses: [.todo]).map(\.day) == [today])
    }

    // MARK: Import

    @Test func reimportAddsOnlyNewLines() throws {
        let store = try makeStore()
        try store.importDiaryTodos([diaryTask("A", line: "- [ ] A")])
        let a = try #require(try store.tasks(day: today).first)
        _ = try store.complete(a.id, by: .user)
        try store.importDiaryTodos([diaryTask("A", line: "- [ ] A"), diaryTask("B", line: "- [ ] B")])
        #expect(try store.tasks(day: today).map(\.title) == ["A", "B"])
        #expect(try store.task(id: a.id).status == .done)
    }

    @Test func aReworkedTimeSlotUpdatesTheSameTask() throws {
        let store = try makeStore()
        try store.importDiaryTodos([diaryTask("A", line: "- [ ] A")])
        try store.importDiaryTodos([diaryTask("A", line: "- [ ] 14:00–14:15 A", minutes: 15)])
        let tasks = try store.tasks(day: today)
        #expect(tasks.count == 1)
        #expect(tasks.first?.endAt == slot.addingTimeInterval(900))
    }

    @Test func twoTodosMayShareATitle() throws {
        let store = try makeStore()
        let items = [diaryTask("吃药", line: "- [ ] 09:00–09:05 吃药"), diaryTask("吃药", line: "- [ ] 21:00–21:05 吃药")]
        try store.importDiaryTodos(items)
        try store.importDiaryTodos(items)
        #expect(try store.tasks(day: today).count == 2)
    }

    // MARK: Lineup

    @Test func queueFollowsPickOrderAndIsPromotedWhenCurrentCloses() throws {
        let store = try makeStore()
        let tasks = try store.addTasks(["A", "B", "C", "D"].map { NewTask(title: $0, day: today) }, by: .user)
        var lineup = TaskLineup()
        _ = lineup.arrange(tasks)
        for index in [3, 0, 2, 3] { lineup.enqueue(tasks[index].id) }

        let first = lineup.arrange(tasks)
        #expect(first.current?.title == "A")
        #expect(first.queue.map(\.title) == ["D", "C"])
        #expect(first.upcoming.map(\.title) == ["B"])

        let second = lineup.arrange(Array(tasks.dropFirst()))
        #expect(second.current?.title == "D")
        #expect(second.queue.map(\.title) == ["C"])

        lineup.clearQueue()
        let cleared = lineup.arrange(Array(tasks.dropFirst()))
        #expect(cleared.current?.title == "D")
        #expect(cleared.upcoming.map(\.title) == ["B", "C"])
        #expect(lineup.arrange([tasks[1], tasks[2]]).current?.title == "B")
        #expect(lineup.arrange([]).current == nil)
    }

    @Test func theActiveTaskIsAlwaysCurrent() throws {
        let store = try makeStore()
        let tasks = try store.addTasks(["A", "B"].map { NewTask(title: $0, day: today) }, by: .user)
        var lineup = TaskLineup()
        _ = lineup.arrange(tasks)
        lineup.enqueue(tasks[1].id)
        _ = try store.start(tasks[1].id, by: .user)
        let arrangement = lineup.arrange(try store.tasks(day: today))
        #expect(arrangement.current?.title == "B")
        #expect(arrangement.queue.isEmpty)
        #expect(arrangement.upcoming.map(\.title) == ["A"])
    }
}
