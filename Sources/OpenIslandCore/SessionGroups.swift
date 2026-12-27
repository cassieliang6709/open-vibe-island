import Foundation

/// Sessions sorted by whether the user has to act.
public struct SessionGroups: Equatable, Sendable {
    /// Needs an approval or an answer; longest wait first.
    public var waiting: [AgentSession] = []
    /// Finished a turn the user has not looked at; newest first.
    public var unseenFinished: [AgentSession] = []
    /// Working; most recently started first, so rows do not jump on activity.
    public var running: [AgentSession] = []
    /// Nothing going on; most recently active first.
    public var idle: [AgentSession] = []

    public init(sessions: [AgentSession], log: SessionAttentionLog) {
        for session in sessions {
            if session.phase.requiresAttention {
                waiting.append(session)
            } else if session.phase == .running {
                running.append(session)
            } else if log.isUnseen(session) {
                unseenFinished.append(session)
            } else {
                idle.append(session)
            }
        }
        waiting = Self.sorted(waiting, by: log.waitingSince, <)
        unseenFinished = Self.sorted(unseenFinished, by: \.updatedAt, >)
        running = Self.sorted(running, by: \.firstSeenAt, >)
        idle = Self.sorted(idle, by: \.updatedAt, >)
    }

    /// Ties fall back to the id so equal dates never reorder between renders.
    private static func sorted(
        _ sessions: [AgentSession],
        by date: (AgentSession) -> Date,
        _ precedes: (Date, Date) -> Bool
    ) -> [AgentSession] {
        sessions.sorted { lhs, rhs in
            let (left, right) = (date(lhs), date(rhs))
            return left == right ? lhs.id < rhs.id : precedes(left, right)
        }
    }
}
