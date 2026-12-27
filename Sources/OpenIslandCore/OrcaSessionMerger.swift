import Foundation

/// Folds `orca agent list` into the session list.
///
/// An agent Orca runs usually reports through its own hooks too. Such an agent
/// keeps its hook session, which knows more, and only gets linked to Orca's
/// entry. An agent without a hook session gets a row of its own.
public struct OrcaSessionMerger {
    public struct Result: Equatable, Sendable {
        public var sessions: [AgentSession]
        /// Sessions Orca still lists, whether or not their process is visible.
        public var aliveSessionIDs: Set<String> = []
        /// Orca's chat titles by session id.
        public var titles: [String: String] = [:]
        /// Requests that just appeared, to apply as events so they notify like
        /// any other request.
        public var newRequests: [PermissionRequested] = []
    }

    /// Orca keeps chats forever; older ones that are done are left out.
    static let listingWindow: TimeInterval = 24 * 60 * 60

    public static func merge(_ agents: [OrcaAgent], into sessions: [AgentSession], now: Date) -> Result {
        let agents = listed(agents, now: now)
        let previousRows = Dictionary(
            sessions.filter(\.isListedByOrcaOnly).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var result = Result(sessions: linked(sessions.filter { !$0.isListedByOrcaOnly }, to: agents))
        let indexByReference = Dictionary(
            result.sessions.indices.compactMap { index in
                activeReference(of: result.sessions[index]).map { ($0, index) }
            },
            uniquingKeysWith: { first, _ in first }
        )

        for agent in agents {
            guard let reference = agent.reference else { continue }
            let id: String
            if let index = indexByReference[reference] {
                updatePhase(of: &result.sessions[index], from: agent)
                result.sessions[index].isProcessAlive = true
                result.sessions[index].processNotSeenCount = 0
                id = result.sessions[index].id
            } else {
                id = AgentSession.orcaListedIDPrefix + reference
                let previous = previousRows[id]
                result.sessions.append(row(for: agent, id: id, reference: reference, previous: previous))
                if agent.needsUser, previous?.permissionRequest == nil {
                    result.newRequests.append(request(for: agent, sessionID: id))
                }
            }
            result.aliveSessionIDs.insert(id)
            result.titles[id] = agent.title
        }
        return result
    }

    private static func listed(_ agents: [OrcaAgent], now: Date) -> [OrcaAgent] {
        var references: Set<String> = []
        return agents
            .sorted { $0.updatedAt > $1.updatedAt }
            .filter { agent in
                guard let reference = agent.reference else { return false }
                let isCurrent = agent.isWorking || agent.needsUser
                    || now.timeIntervalSince(agent.updatedDate) < listingWindow
                return isCurrent && references.insert(reference).inserted
            }
    }

    // MARK: - Linking hook sessions

    private static func activeReference(of session: AgentSession) -> String? {
        session.isSessionEnded ? nil : session.orcaReference
    }

    /// Sessions that started before the hooks reported Orca's id, or that were
    /// recovered from a transcript, are recognised by their last reply, then
    /// by being the only candidate in the worktree.
    private static func linked(_ sessions: [AgentSession], to agents: [OrcaAgent]) -> [AgentSession] {
        var sessions = sessions
        let known = Set(sessions.compactMap(activeReference))
        var unclaimed = agents.filter { agent in agent.reference.map { !known.contains($0) } ?? false }

        for isSame in [hasSameReply, isInSameWorktree] {
            for index in sessions.indices where needsLink(sessions[index]) {
                let candidates = unclaimed.indices.filter { isSame(sessions[index], unclaimed[$0]) }
                guard candidates.count == 1, let match = candidates.first else { continue }
                let rivals = sessions.filter { needsLink($0) && isSame($0, unclaimed[match]) }
                guard rivals.count == 1 else { continue }
                sessions[index].jumpTarget?.terminalSessionID = unclaimed[match].reference
                unclaimed.remove(at: match)
            }
        }
        return sessions
    }

    private static func needsLink(_ session: AgentSession) -> Bool {
        session.isHostedByOrca && session.orcaReference == nil
            && !session.isSessionEnded && !session.isSubagentSession
    }

    private static func hasSameReply(_ session: AgentSession, _ agent: OrcaAgent) -> Bool {
        guard session.tool == agent.tool, let message = agent.lastAssistantMessage else { return false }
        let reply = SessionAttentionLog.replyFingerprint(of: session)
        return !reply.isEmpty
            && SessionAttentionLog.isSameReply(reply, SessionAttentionLog.replyFingerprint(ofMessage: message))
    }

    private static func isInSameWorktree(_ session: AgentSession, _ agent: OrcaAgent) -> Bool {
        guard session.tool == agent.tool, let path = agent.worktreePath,
              let directory = session.jumpTarget?.workingDirectory else { return false }
        return directory == path || directory.hasPrefix(path + "/")
    }

    // MARK: - Phases

    private static func updatePhase(of session: inout AgentSession, from agent: OrcaAgent) {
        if session.isHookManaged {
            // Hooks are faster and more precise, except that stopping an agent
            // by hand fires none, which would leave it running here forever.
            guard session.phase == .running, agent.state == "done",
                  agent.updatedDate > session.updatedAt else { return }
            session.phase = .completed
            session.updatedAt = agent.updatedDate
        } else if !session.phase.requiresAttention {
            session.phase = agent.isWorking ? .running : .completed
            session.updatedAt = max(session.updatedAt, agent.updatedDate)
        }
    }

    // MARK: - Rows without a hook session

    private static func row(
        for agent: OrcaAgent,
        id: String,
        reference: String,
        previous: AgentSession?
    ) -> AgentSession {
        let workspace = agent.workspace ?? OrcaHost.appName
        let openRequest = agent.needsUser ? previous?.permissionRequest : nil
        var session = AgentSession(
            id: id,
            title: "\(agent.tool.displayName) · \(workspace)",
            tool: agent.tool,
            origin: .live,
            attachmentState: .attached,
            phase: phase(for: agent, openRequest: openRequest),
            summary: agent.lastAssistantMessage ?? "",
            updatedAt: agent.updatedDate,
            firstSeenAt: previous?.firstSeenAt,
            permissionRequest: openRequest,
            jumpTarget: JumpTarget(
                terminalApp: OrcaHost.appName,
                workspaceName: workspace,
                paneTitle: agent.title ?? "",
                workingDirectory: agent.worktreePath,
                terminalSessionID: reference
            ),
            claudeMetadata: agent.lastAssistantMessage.map { ClaudeSessionMetadata(lastAssistantMessage: $0) }
        )
        session.isProcessAlive = true
        return session
    }

    private static func phase(for agent: OrcaAgent, openRequest: PermissionRequest?) -> SessionPhase {
        if openRequest != nil { return .waitingForApproval }
        // A new request arrives as an event right after this.
        return agent.isWorking || agent.needsUser ? .running : .completed
    }

    /// Orca does not say what is asked, and it can only be answered there.
    private static func request(for agent: OrcaAgent, sessionID: String) -> PermissionRequested {
        PermissionRequested(
            sessionID: sessionID,
            request: PermissionRequest(
                title: agent.title ?? agent.tool.displayName,
                summary: agent.lastAssistantMessage ?? "",
                affectedPath: "",
                requiresTerminalApproval: true
            ),
            timestamp: agent.updatedDate
        )
    }
}
