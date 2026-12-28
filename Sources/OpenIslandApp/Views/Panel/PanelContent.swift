import Foundation
import OpenIslandCore

/// Everything the opened panel draws, as plain values. The views never read
/// `AppModel`, so previews and tests can render any state.
struct PanelContent: Equatable {
    struct TaskRow: Equatable, Identifiable {
        var id: UUID
        var title: String
        var minutes: Int
    }

    struct SessionRow: Equatable, Identifiable {
        var id: String
        var name: String
        /// Result line, activity, or empty.
        var detail: String = ""
        /// "Orca, 3 min": only shown in the expanded list.
        var origin: String = ""
    }

    enum WaitingKind: Equatable {
        /// `inTerminal`: the agent only accepts the answer in its own window.
        /// `isWhole`: the text is everything that will run, not a preview.
        case approval(command: String, toolName: String?, isWhole: Bool, inTerminal: Bool)
        case question(QuestionPrompt)
        /// The agent ended its turn with a question in plain text.
        case reply
    }

    struct WaitingRow: Equatable, Identifiable {
        var id: String
        var name: String
        var kind: WaitingKind
    }

    var current: TaskRow?
    var queue: [TaskRow] = []
    var upcoming: [TaskRow] = []
    var waiting: [WaitingRow] = []
    var finished: [SessionRow] = []
    var running: [SessionRow] = []
    var idle: [SessionRow] = []
    var blocks: [TaskBoard.DayBlock] = []
    var doneCount = 0
    var day = Date.now
}

/// Which fold is open. One at a time, so the panel stays short.
enum PanelFold: Hashable {
    case waiting(String)
    case finished
    case rest
    case moreTasks
}

struct PanelActions {
    /// Minutes, or nil for the task's own length.
    var start: (Int?) -> Void = { _ in }
    var finishCurrent: () -> Void = {}
    var complete: (UUID) -> Void = { _ in }
    var enqueue: (UUID) -> Void = { _ in }
    var clearQueue: () -> Void = {}
    var addTask: (String) -> Void = { _ in }
    var approve: (String, ApprovalAction) -> Void = { _, _ in }
    var answer: (String, QuestionPromptResponse) -> Void = { _, _ in }
    var openSession: (String) -> Void = { _ in }
    var markFinishedSeen: () -> Void = {}
    var dismissReply: (String) -> Void = { _ in }
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var extend: (Int) -> Void = { _ in }
}

/// Keeps the resting panel at seven rows: current task, agents waiting,
/// finished line, tasks, add line, running/idle line. Waiting agents take
/// room from the task list, never from the current task.
struct PanelRowBudget: Equatable {
    static let maxRows = 7
    static let maxTasks = 2
    static let maxWaiting = 3

    var waiting: Int
    var tasks: Int
    var hiddenWaiting: Int
    var hiddenTasks: Int
    var totalRows: Int

    init(content: PanelContent) {
        let total = content.waiting.count
        // The "N more" line takes one of the three waiting rows.
        waiting = total > Self.maxWaiting ? Self.maxWaiting - 1 : total
        hiddenWaiting = total - waiting
        let waitingRows = waiting + (hiddenWaiting > 0 ? 1 : 0)
        let finishedRow = content.finished.isEmpty ? 0 : 1
        let restRow = content.running.isEmpty && content.idle.isEmpty ? 0 : 1
        let addRow = 1
        let free = Self.maxRows - 1 - waitingRows - finishedRow - restRow - addRow
        tasks = min(content.upcoming.count, max(0, min(Self.maxTasks, free)))
        hiddenTasks = content.upcoming.count - tasks
        totalRows = 1 + waitingRows + finishedRow + restRow + addRow + tasks
    }
}
