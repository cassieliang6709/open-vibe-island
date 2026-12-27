import Foundation

/// One entry of `orca agent list --json`.
public struct OrcaAgent: Equatable, Decodable, Sendable {
    /// Set for chats. Orca's own id, not the agent's session id.
    public var orcaSessionId: String?
    /// Set for agents in a terminal: `<tab>:<leaf>`.
    public var paneKey: String?
    public var agent: String
    public var state: String
    public var title: String?
    public var lastAssistantMessage: String?
    /// Milliseconds since 1970.
    public var updatedAt: Double
    /// `<repo id>::<path>`, or `folder:<id>` for a workspace without a repo.
    public var worktreeId: String?
    public var workspace: String?
    public var hostId: String?
}

public extension OrcaAgent {
    /// The value hooks report for the same agent; see `OrcaHost.sessionReference`.
    var reference: String? {
        [orcaSessionId, paneKey].compactMap { $0 }.first { !$0.isEmpty }
    }

    var updatedDate: Date {
        Date(timeIntervalSince1970: updatedAt / 1_000)
    }

    /// Orca uses both states for an agent that cannot go on without a person.
    var needsUser: Bool {
        state == "waiting" || state == "blocked"
    }

    var isWorking: Bool {
        state == "working"
    }

    /// Nil for folder workspaces, whose id carries no path.
    var worktreePath: String? {
        guard let worktreeId, let separator = worktreeId.range(of: "::") else { return nil }
        let path = String(worktreeId[separator.upperBound...])
        return path.isEmpty ? nil : path
    }

    var tool: AgentTool {
        Self.toolByAgentID[agent] ?? .other
    }

    private static let toolByAgentID: [String: AgentTool] = [
        "claude": .claudeCode,
        "claude-agent-teams": .claudeCode,
        "codex": .codex,
        "gemini": .geminiCLI,
        "opencode": .openCode,
        "cursor": .cursor,
        "kimi": .kimiCLI,
        "grok": .grokBuild,
        "pi": .pi,
        "omp": .ohMyPi,
        "hermes": .hermes,
        "antigravity": .antigravity,
    ]
}

/// The parts of Orca's command line Open Island uses. Listing is read-only;
/// the two focus commands run only when the user opens a session.
public struct OrcaCLI: Sendable {
    /// Returns standard output, or nil when the command failed or timed out.
    public typealias Runner = @Sendable (_ arguments: [String]) -> String?

    /// Listing takes about 0.2 s; past this Orca is stuck.
    private static let timeout: TimeInterval = 5

    private static let executablePaths = [
        "/opt/homebrew/bin/orca",
        "/usr/local/bin/orca",
        "/Applications/Orca.app/Contents/Resources/bin/orca",
    ]

    private let run: Runner

    public init(run: @escaping Runner) {
        self.run = run
    }

    /// Nil when Orca's command line is not installed.
    public static func installed() -> OrcaCLI? {
        guard let path = executablePaths.first(where: FileManager.default.isExecutableFile) else {
            return nil
        }
        return OrcaCLI { arguments in
            SubprocessRunner.output(executablePath: path, arguments: arguments, timeout: timeout)
        }
    }

    /// Agents on this Mac, or nil when the list could not be read, which is
    /// not the same as an empty list.
    public func agents() -> [OrcaAgent]? {
        struct Response: Decodable {
            struct Result: Decodable { var agents: [OrcaAgent] }
            var result: Result
        }
        return decode(Response.self, from: ["agent", "list", "--json"])?
            .result.agents
            .filter { ($0.hostId ?? "local") == "local" }
    }

    /// Asks Orca to show the agent as precisely as its command line allows:
    /// the exact terminal, or for a chat the worktree it lives in. Chats in
    /// folder workspaces have no supported command and return false.
    public func focusAgent(reference: String) -> Bool {
        guard let agent = agents()?.first(where: { $0.reference == reference }) else { return false }
        if let paneKey = agent.paneKey, agent.orcaSessionId?.isEmpty ?? true,
           let handle = terminalHandle(paneKey: paneKey) {
            return run(["terminal", "switch", "--terminal", handle, "--json"]) != nil
        }
        guard agent.worktreePath != nil, let worktreeId = agent.worktreeId else { return false }
        return run(["worktree", "activate", "--worktree", "id:\(worktreeId)", "--json"]) != nil
    }

    private func terminalHandle(paneKey: String) -> String? {
        struct Response: Decodable {
            struct Terminal: Decodable {
                var handle: String
                var tabId: String?
                var leafId: String?
            }
            struct Result: Decodable { var terminals: [Terminal] }
            var result: Result
        }
        return decode(Response.self, from: ["terminal", "list", "--json"])?
            .result.terminals
            .first { "\($0.tabId ?? ""):\($0.leafId ?? "")" == paneKey }?
            .handle
    }

    private func decode<Response: Decodable>(_ type: Response.Type, from arguments: [String]) -> Response? {
        run(arguments).flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }
}
