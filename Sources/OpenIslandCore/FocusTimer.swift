import Foundation

/// Pure state machine for the notch focus timer: pick a task, run a fixed
/// block (25 minutes by default), ask "Done?" when it ends, offer the next
/// task. Time is always passed in so the logic stays deterministic.
public struct FocusTimerState: Codable, Equatable, Sendable {
    public enum Phase: Codable, Equatable, Sendable {
        /// Waiting for the user to start the next block.
        case idle
        case running(endsAt: Date)
        case paused(remaining: TimeInterval)
        /// The block ended; waiting for "Done?" / "Not yet".
        case timeUp
    }

    public static let defaultDurationMinutes = 25

    public var phase: Phase
    /// Task of the current or last block.
    public var task: String
    /// Tasks marked done on `completedDay`, so the next suggestion skips
    /// them without writing anything back to the daily note.
    public var completedTasks: [String]
    /// `YYYY-MM-DD` the completed list belongs to.
    public var completedDay: String?

    public init(
        phase: Phase = .idle,
        task: String = "",
        completedTasks: [String] = [],
        completedDay: String? = nil
    ) {
        self.phase = phase
        self.task = task
        self.completedTasks = completedTasks
        self.completedDay = completedDay
    }

    // MARK: - Queries

    public var isActive: Bool {
        phase != .idle
    }

    /// Seconds left in the block; zero once time is up or when idle.
    public func remaining(at now: Date) -> TimeInterval {
        switch phase {
        case .idle, .timeUp:
            return 0
        case let .running(endsAt):
            return max(0, endsAt.timeIntervalSince(now))
        case let .paused(remaining):
            return remaining
        }
    }

    /// First todo not yet done today. Falls back to nil when every todo
    /// has been handled.
    public func suggestedTask(from todos: [String], day: String) -> String? {
        let done = Set(completedTasks(on: day))
        return todos.first { !done.contains($0) }
    }

    public func completedTasks(on day: String) -> [String] {
        completedDay == day ? completedTasks : []
    }

    // MARK: - Transitions

    /// Starts a block. Ignored when the task is blank.
    public mutating func start(task: String, duration: TimeInterval, now: Date) {
        let trimmed = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, duration > 0 else { return }
        self.task = trimmed
        phase = .running(endsAt: now.addingTimeInterval(duration))
    }

    public mutating func pause(now: Date) {
        guard case let .running(endsAt) = phase else { return }
        phase = .paused(remaining: max(0, endsAt.timeIntervalSince(now)))
    }

    public mutating func resume(now: Date) {
        guard case let .paused(remaining) = phase else { return }
        phase = .running(endsAt: now.addingTimeInterval(remaining))
    }

    /// Ends the block early and goes straight to the "Done?" question.
    public mutating func skip() {
        switch phase {
        case .running, .paused:
            phase = .timeUp
        case .idle, .timeUp:
            break
        }
    }

    /// Moves a running block to `.timeUp` once its end has passed.
    /// Returns true only on the transition, so callers notify once.
    @discardableResult
    public mutating func expireIfDue(now: Date) -> Bool {
        guard case let .running(endsAt) = phase, endsAt <= now else { return false }
        phase = .timeUp
        return true
    }

    /// Answers "Done?". A done task is remembered for `day` so it is not
    /// suggested again. Returns the task to prefill for the next block:
    /// the next open todo when done, the same task when not.
    @discardableResult
    public mutating func answer(done: Bool, todos: [String], day: String) -> String {
        guard phase == .timeUp else { return task }
        phase = .idle
        guard done else { return task }
        if completedDay != day {
            completedDay = day
            completedTasks = []
        }
        if !completedTasks.contains(task) {
            completedTasks.append(task)
        }
        return suggestedTask(from: todos, day: day) ?? ""
    }

    /// Abandons any block (used when the feature is turned off).
    public mutating func stop() {
        phase = .idle
    }
}

/// Formats seconds as `M:SS` (or `H:MM:SS` past an hour), rounding up so a
/// fresh 25-minute block reads `25:00` rather than `24:59`.
public enum FocusTimerFormat {
    public static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    public static func dayString(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
