import Foundation

/// Lifecycle of a task in the shared task table.
///
/// AI-added tasks start in `pendingReview` and only the user can move them
/// to `todo`; see `TaskActor.mayAccept`.
public enum TaskStatus: String, Codable, Sendable, CaseIterable {
    case pendingReview = "pending_review"
    case todo
    case active
    case done
    case skipped
}

/// Who performed a change. Stored as text: `user`, `diary`, `ai:<agent>`.
public enum TaskActor: Equatable, Hashable, Sendable {
    case user
    case diary
    case ai(String)

    public var rawValue: String {
        switch self {
        case .user: return "user"
        case .diary: return "diary"
        case let .ai(agent): return "ai:\(agent)"
        }
    }

    public init?(rawValue: String) {
        if rawValue == "user" {
            self = .user
            return
        }
        if rawValue == "diary" {
            self = .diary
            return
        }
        guard rawValue.hasPrefix("ai:") else { return nil }
        let agent = String(rawValue.dropFirst(3))
        guard !agent.isEmpty else { return nil }
        self = .ai(agent)
    }

    public var isAI: Bool {
        if case .ai = self { return true }
        return false
    }

    /// Status a new task from this actor starts in.
    var initialStatus: TaskStatus {
        isAI ? .pendingReview : .todo
    }
}

public struct TaskItem: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var notes: String?
    public var status: TaskStatus
    public var source: TaskActor
    /// Calendar day the task belongs to, `yyyy-MM-dd` in the local time zone.
    public var day: String
    public var startAt: Date?
    public var endAt: Date?
    public var remindAt: Date?
    public var sortOrder: Int
    /// Original daily-note line, used to dedupe imports and to write back.
    public var diaryLine: String?
    public var reminderID: String?
    public var createdAt: Date
    public var updatedAt: Date
    public var doneAt: Date?
}

/// Input for `TaskStore.addTasks`.
public struct NewTask: Equatable, Sendable {
    public var title: String
    public var notes: String?
    public var day: String
    public var startAt: Date?
    public var endAt: Date?
    public var remindAt: Date?
    public var diaryLine: String?

    public init(
        title: String,
        notes: String? = nil,
        day: String,
        startAt: Date? = nil,
        endAt: Date? = nil,
        remindAt: Date? = nil,
        diaryLine: String? = nil
    ) {
        self.title = title
        self.notes = notes
        self.day = day
        self.startAt = startAt
        self.endAt = endAt
        self.remindAt = remindAt
        self.diaryLine = diaryLine
    }
}

/// Editable fields for `TaskStore.updateTask`; nil leaves a field unchanged.
public struct TaskPatch: Equatable, Sendable {
    public var title: String?
    public var notes: String?
    public var sortOrder: Int?

    public init(title: String? = nil, notes: String? = nil, sortOrder: Int? = nil) {
        self.title = title
        self.notes = notes
        self.sortOrder = sortOrder
    }
}

public enum FocusBlockOutcome: String, Codable, Sendable {
    case done
    case notYet = "not_yet"
    case skipped
}

public struct FocusBlockRecord: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var taskID: UUID?
    public var title: String
    public var startedAt: Date
    public var plannedMinutes: Int
    public var endedAt: Date?
    public var outcome: FocusBlockOutcome?
}

/// One row of the change log, used for undo and "which AI added this".
public struct TaskEvent: Equatable, Sendable {
    public var id: Int64
    public var taskID: UUID?
    public var actor: TaskActor
    public var action: String
    public var detail: String?
    public var at: Date
}

public enum TaskStoreError: Error, Equatable, LocalizedError {
    case notFound(UUID)
    case notAllowed(String)
    case invalidInput(String)
    case sqlite(String)

    public var errorDescription: String? {
        switch self {
        case let .notFound(id): return "Task \(id.uuidString) not found"
        case let .notAllowed(reason): return "Not allowed: \(reason)"
        case let .invalidInput(reason): return "Invalid input: \(reason)"
        case let .sqlite(message): return "SQLite error: \(message)"
        }
    }
}

public enum TaskDay {
    /// `yyyy-MM-dd` for `date` in the current calendar's time zone.
    public static func string(for date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    public static func isValid(_ day: String) -> Bool {
        day.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }
}
