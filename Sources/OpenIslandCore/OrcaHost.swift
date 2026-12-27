import Foundation

/// Orca (com.stablyai.orca) runs agents as chats or terminals inside its own
/// window. Agents it starts still fire the normal Claude/Codex hooks, and
/// their environment names the Orca session they belong to.
public enum OrcaHost {
    public static let appName = "Orca"
    public static let bundleIdentifier = "com.stablyai.orca"

    /// `ORCA_*` variables alone are not proof: an app launched from an Orca
    /// terminal inherits them. These two are set by the host itself.
    static func isHost(of environment: [String: String]) -> Bool {
        environment["TERM_PROGRAM"]?.lowercased() == "orca"
            || environment["__CFBundleIdentifier"]?.lowercased() == bundleIdentifier
    }

    /// Orca's own id for the chat, or the pane key for an agent in a terminal.
    /// Both appear in `orca agent list`.
    static func sessionReference(in environment: [String: String]) -> String? {
        ["ORCA_AGENT_SESSION_ID", "ORCA_PANE_KEY"]
            .compactMap { environment[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

public extension AgentSession {
    /// Id prefix of rows built from `orca agent list`, for agents whose hooks
    /// Open Island does not receive.
    static let orcaListedIDPrefix = "orca:"

    var isHostedByOrca: Bool {
        jumpTarget?.terminalApp == OrcaHost.appName
    }

    var isListedByOrcaOnly: Bool {
        id.hasPrefix(Self.orcaListedIDPrefix)
    }

    /// Orca session id or pane key, when known.
    var orcaReference: String? {
        guard isHostedByOrca, let reference = jumpTarget?.terminalSessionID, !reference.isEmpty else {
            return nil
        }
        return reference
    }
}
