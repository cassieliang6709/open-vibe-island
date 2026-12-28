import Foundation
import Testing
@testable import OpenIslandApp
import OpenIslandCore

/// A temp database and diary folder for one test.
struct TaskFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("board-\(UUID().uuidString)")
    var storeURL: URL { root.appendingPathComponent("tasks.sqlite") }
    var diaryDirectory: URL { root.appendingPathComponent("diary") }

    func noteURL(for date: Date) -> URL {
        diaryDirectory.appendingPathComponent(DailyNoteTodos.relativePath(for: date))
    }

    func writeNote(_ text: String, for date: Date) throws {
        let url = noteURL(for: date)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
}

@MainActor
struct TaskBoardTests {
    private let fixture = TaskFixture()
    private let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12))!

    private func makeBoard(at date: Date? = nil) throws -> (board: TaskBoard, store: TaskStore) {
        let store = try TaskStore(url: fixture.storeURL)
        let date = date ?? noon
        return (TaskBoard(store: store, diary: DiarySync(directory: fixture.diaryDirectory), now: { date }), store)
    }

    @Test func staysEmptyWhenTheDatabaseCannotOpen() throws {
        try FileManager.default.createDirectory(at: fixture.storeURL, withIntermediateDirectories: true)
        let board = TaskBoard()
        board.connect(storeURL: fixture.storeURL, diaryDirectory: fixture.diaryDirectory)
        board.add(title: "A")
        board.refresh()
        #expect(!board.isConnected)
        #expect(board.current == nil && board.upcoming.isEmpty && board.totalMinutes == 0)
    }

    @Test func queuedTasksRunAfterCurrentAndPlanTheBand() throws {
        let (board, _) = try makeBoard()
        for title in ["A", "B", "C"] { board.add(title: title) }
        #expect(board.current?.title == "A")
        #expect(board.totalMinutes == 25)
        #expect(board.dayBlocks.isEmpty)

        board.enqueue(board.upcoming[1].id)
        #expect(board.queue.map(\.title) == ["C"])
        #expect(board.upcoming.map(\.title) == ["B"])
        #expect(board.totalMinutes == 50)
        #expect(board.dayBlocks.map(\.isPlanned) == [true, true])
        #expect(board.dayBlocks.first?.start == noon)
        #expect(board.dayBlocks.last?.end == noon.addingTimeInterval(50 * 60))

        board.complete(try #require(board.current).id)
        #expect(board.current?.title == "C")
        #expect(board.doneCount == 1)
        // Ticked off without a focus block, so the band stays empty.
        #expect(board.dayBlocks.isEmpty)
    }

    @Test func bandShowsOnlyBlocksThatEndedDone() throws {
        let (board, _) = try makeBoard()
        board.add(title: "A")
        let task = try #require(board.current)
        let start = noon.addingTimeInterval(-3_600)
        let notYet = try #require(board.beginBlock(task: task, minutes: 25, at: start))
        board.endBlock(notYet, outcome: .notYet, at: start.addingTimeInterval(1_500))
        let done = try #require(board.beginBlock(task: task, minutes: 15, at: start.addingTimeInterval(1_500)))
        #expect(board.dayBlocks.isEmpty)
        board.endBlock(done, outcome: .done, at: start.addingTimeInterval(2_400))
        #expect(board.dayBlocks.map(\.id) == [done.uuidString])
        #expect(board.dayBlocks.first?.isPlanned == false)
    }

    @Test func hidesAIProposalsAndCarriesOverYesterday() throws {
        let (earlier, store) = try makeBoard(at: noon.addingTimeInterval(-86_400))
        earlier.add(title: "Left over")
        _ = try store.addTasks([NewTask(title: "Proposal", day: TaskDay.string(for: noon))], by: .ai("claude"))
        let (board, _) = try makeBoard()
        board.refresh()
        #expect(board.current?.title == "Left over")
        #expect(board.upcoming.isEmpty)
    }

    @Test func importsTheNoteOnceAndWritesCompletionsBack() async throws {
        let note = "## 随手记\n手写\n\n## 今日待办\n- [ ] **14:00–14:15** 三件套\n- [ ] 发消息\n"
        try fixture.writeNote(note, for: noon)
        let (board, _) = try makeBoard()
        for _ in 0..<2 {
            board.refresh()
            await board.diaryWork?.value
        }
        let current = try #require(board.current)
        #expect(current.title == "三件套")
        #expect(board.minutes(for: current) == 15)
        #expect(board.upcoming.map(\.title) == ["发消息"])

        #expect(!board.hasPendingDiaryWork)
        board.complete(current.id)
        #expect(board.hasPendingDiaryWork)
        board.complete(current.id)
        await board.diaryWork?.value
        #expect(!board.hasPendingDiaryWork)
        let written = try String(contentsOf: fixture.noteURL(for: noon), encoding: .utf8)
        #expect(written == note + "\n## 今日完成\n\n- 三件套\n")
    }
}
