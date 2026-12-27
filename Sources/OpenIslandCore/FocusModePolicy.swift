import Foundation

/// Agent events that would interrupt the user. Higher `priority` sorts
/// first in the end-of-focus summary.
public enum InterruptionKind: String, Codable, Equatable, Sendable, CaseIterable {
    case permission
    case question
    case completion

    public var priority: Int {
        switch self {
        case .permission: 3
        case .question: 2
        case .completion: 1
        }
    }

    /// Kind of an agent event, or nil for events that never interrupt.
    /// Interrupted (user-cancelled) completions do not count.
    public init?(event: AgentEvent) {
        switch event {
        case .permissionRequested:
            self = .permission
        case .questionAsked:
            self = .question
        case let .sessionCompleted(payload):
            guard payload.isInterrupt != true else { return nil }
            self = .completion
        default:
            return nil
        }
    }
}

/// Decides whether an interruption reaches the user now or waits for the
/// end of the focus block. Every kind is held in focus mode, approvals
/// included: the session stays blocked until the summary shows.
public enum FocusModePolicy {
    public enum Decision: Equatable, Sendable {
        case present
        case `defer`
    }

    public static func decide(isInFocusMode: Bool, kind: InterruptionKind) -> Decision {
        isInFocusMode ? .defer : .present
    }

    /// Whether a phase counts as focus mode. `.timeUp` does not: the
    /// summary and the "Done?" question show right away.
    public static func isFocusPhase(_ phase: FocusTimerState.Phase) -> Bool {
        switch phase {
        case .running, .paused:
            return true
        case .idle, .timeUp:
            return false
        }
    }
}
