import Foundation
import Testing
@testable import OpenIslandCore

struct TaskStoreTests {
    private let day = "2026-12-27"
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("task-store-\(UUID().uuidString)/tasks.sqlite")
    }

    private func makeStore(_ url: URL? = nil) throws -> TaskStore {
        let t0 = t0
        return try TaskStore(url: url ?? makeURL(), now: { t0 })
    }

    @Test func aiTasksWaitForReviewAndUserTasksDoNot() throws {
        let store = try makeStore()
        let mine = try store.addTasks([NewTask(title: " Email ", day: day)], by: .user)
        let theirs = try store.addTasks([NewTask(title: "Read paper", day: day)], by: .ai("claude"))
        #expect(mine.first?.status == .todo)
        #expect(mine.first?.title == "Email")
        #expect(theirs.first?.status == .pendingReview)
        #expect(theirs.first?.source == .ai("claude"))
        #expect(try store.tasks(day: day).map(\.sortOrder) == [0, 1])
    }

    @Test func onlyTheUserCanAcceptOrReopen() throws {
        let store = try makeStore()
        let task = try #require(try store.addTasks([NewTask(title: "Plan", day: day)], by: .ai("codex")).first)
        #expect(throws: TaskStoreError.self) { try store.accept(task.id, by: .ai("codex")) }
        #expect(throws: TaskStoreError.self) { try store.complete(task.id, by: .ai("codex")) }
        #expect(try store.accept(task.id, by: .user).status == .todo)
        _ = try store.complete(task.id, by: .ai("codex"))
        #expect(throws: TaskStoreError.self) { try store.reopen(task.id, by: .ai("codex")) }
        #expect(try store.reopen(task.id, by: .user).status == .todo)
    }

    @Test func completeStampsDoneAtAndSkipIsTheOnlyRemoval() throws {
        let store = try makeStore()
        let task = try #require(try store.addTasks([NewTask(title: "Run", day: day)], by: .user).first)
        let done = try store.complete(task.id, by: .user)
        #expect(done.status == .done && done.doneAt == t0)
        #expect(throws: TaskStoreError.self) { try store.skip(task.id, by: .user) }
        let other = try #require(try store.addTasks([NewTask(title: "Swim", day: day)], by: .user).first)
        #expect(try store.skip(other.id, by: .ai("claude")).status == .skipped)
        #expect(try store.tasks(day: day).count == 2)
    }

    @Test func diaryImportIsIdempotent() throws {
        let store = try makeStore()
        let line = "- [ ] **14:00–14:15** 学校三件套 ⚠️：安全签到"
        let items = [NewTask(title: "学校三件套", day: day, diaryLine: line)]
        #expect(try store.addTasks(items, by: .diary).count == 1)
        #expect(try store.addTasks(items, by: .diary).isEmpty)
        let nextDay = [NewTask(title: "学校三件套", day: "2026-12-28", diaryLine: line)]
        #expect(try store.addTasks(nextDay, by: .diary).count == 1)
    }

    @Test func scheduleReportsOverlapsButStillSaves() throws {
        let store = try makeStore()
        let added = try store.addTasks(
            [NewTask(title: "A", day: day), NewTask(title: "B", day: day), NewTask(title: "C", day: day)],
            by: .user
        )
        #expect(try store.schedule(added[0].id, start: t0, minutes: 30, by: .user).isEmpty)
        let adjacent = try store.schedule(added[1].id, start: t0.addingTimeInterval(1800), minutes: 15, by: .user)
        #expect(adjacent.isEmpty)
        let clash = try store.schedule(added[2].id, start: t0.addingTimeInterval(600), minutes: 30, by: .ai("claude"))
        #expect(Set(clash.map(\.title)) == ["A", "B"])
        #expect(try store.task(id: added[2].id).endAt == t0.addingTimeInterval(2400))
    }

    @Test func everyChangeIsLoggedWithItsActor() throws {
        let store = try makeStore()
        let task = try #require(try store.addTasks([NewTask(title: "Log", day: day)], by: .ai("claude")).first)
        _ = try store.accept(task.id, by: .user)
        _ = try store.updateTask(task.id, TaskPatch(title: "Log it"), by: .user)
        _ = try store.setReminder(task.id, at: t0, by: .ai("claude"))
        let events = try store.events(taskID: task.id)
        #expect(events.map(\.action) == ["remind", "update", "accept", "add"])
        #expect(events.last?.actor == .ai("claude"))
    }

    @Test func rejectsBadInput() throws {
        let store = try makeStore()
        #expect(throws: TaskStoreError.self) { try store.addTasks([NewTask(title: "  ", day: day)], by: .user) }
        #expect(throws: TaskStoreError.self) { try store.addTasks([NewTask(title: "x", day: "12/27")], by: .user) }
        #expect(throws: TaskStoreError.notFound(UUID(uuid: UUID_NULL))) {
            try store.task(id: UUID(uuid: UUID_NULL))
        }
    }

    @Test func focusBlocksRoundTrip() throws {
        let store = try makeStore()
        let block = try store.beginFocusBlock(taskID: nil, title: "Deep work", plannedMinutes: 25, at: t0)
        try store.endFocusBlock(block.id, outcome: .done, at: t0.addingTimeInterval(1500))
        let saved = try #require(try store.focusBlocks(since: t0).first)
        #expect(saved.outcome == .done && saved.endedAt == t0.addingTimeInterval(1500))
    }

    @Test func reopeningKeepsDataAndTwoConnectionsCanWriteAtOnce() async throws {
        let url = makeURL()
        let first = try makeStore(url)
        let second = try makeStore(url)
        await withTaskGroup(of: Void.self) { group in
            for (store, actor) in [(first, TaskActor.user), (second, TaskActor.ai("mcp"))] {
                group.addTask {
                    for index in 0..<50 {
                        _ = try? store.addTasks([NewTask(title: "\(actor.rawValue) \(index)", day: "2026-12-27")], by: actor)
                    }
                }
            }
        }
        let reopened = try makeStore(url)
        let all = try reopened.tasks(day: day)
        #expect(all.count == 100)
        #expect(Set(all.map(\.sortOrder)).count == 100)
        #expect(try reopened.tasks(day: day, statuses: [.pendingReview]).count == 50)
    }
}
