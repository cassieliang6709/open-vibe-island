import Foundation
import OpenIslandCore

/// Sessions grouped by whether the user has to act, and what each row shows:
/// a name, a one-line result and the app the session runs in.
extension AppModel {
    static let sessionAttentionDefaultsKey = "feature.sessionGroups.attentionLog"

    var sessionGroups: SessionGroups {
        SessionGroups(sessions: surfacedSessions, log: sessionAttentionLog ?? SessionAttentionLog(trackingStartedAt: .now))
    }

    // MARK: - Seen

    func markFinishedSeen(_ session: AgentSession) {
        updateSessionAttention { $0.markSeen(session, now: .now) }
    }

    func markAllFinishedSeen() {
        let finished = sessionGroups.unseenFinished
        updateSessionAttention { log in
            for session in finished {
                log.markSeen(session, now: .now)
            }
        }
    }

    // MARK: - Rows

    /// Conversation title, else the first prompt as a short phrase, else the
    /// workspace, else the source.
    func displayName(for session: AgentSession) -> String {
        SessionDisplayName.make(
            title: sessionSources.titles[session.id],
            firstPrompt: AgentSession.surfacePromptText(session.initialUserPromptText),
            workspace: session.spotlightWorkspaceName,
            fallback: session.sourceLabel
        )
    }

    /// The finished turn's result in one line; nil when the reply states none.
    func resultLine(for session: AgentSession) -> String? {
        guard session.phase == .completed, let reply = session.completionAssistantMessageText else {
            return nil
        }
        if let cached = resultLineCache[session.id], cached.reply == reply {
            return cached.line
        }
        let line = SessionResultLine.make(from: reply)
        resultLineCache[session.id] = (reply, line)
        return line
    }

    /// Call when the panel opens, so it does not show data up to 30 s old.
    func refreshSessionSources() {
        sessionSources.refreshSoon()
    }

    // MARK: - Tracking

    /// Must run before anything changes `state`.
    func restoreSessionAttention() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.sessionAttentionDefaultsKey),
           let log = try? JSONDecoder().decode(SessionAttentionLog.self, from: data) {
            sessionAttentionLog = log
        } else {
            sessionAttentionLog = SessionAttentionLog(trackingStartedAt: .now)
            persistSessionAttention()
        }
    }

    /// Runs on every state change; writes only when something changed.
    func refreshSessionAttention(now: Date = .now) {
        let sessions = state.sessions.filter { !$0.isSubagentSession && !$0.isDemoSession }
        updateSessionAttention { $0.observe(sessions, now: now) }
        if resultLineCache.count > sessions.count {
            let ids = Set(sessions.map(\.id))
            resultLineCache = resultLineCache.filter { ids.contains($0.key) }
        }
    }

    private func updateSessionAttention(_ change: (inout SessionAttentionLog) -> Void) {
        guard var log = sessionAttentionLog else { return }
        change(&log)
        guard log != sessionAttentionLog else { return }
        sessionAttentionLog = log
        persistSessionAttention()
    }

    private func persistSessionAttention() {
        guard let data = try? JSONEncoder().encode(sessionAttentionLog) else { return }
        UserDefaults.standard.set(data, forKey: Self.sessionAttentionDefaultsKey)
    }

    // MARK: - Sources

    func configureSessionSources() {
        sessionSources.sessionsAccessor = { [weak self] in self?.state.sessions ?? [] }
        sessionSources.onRefreshed = { [weak self] in self?.applySessionSources($0) }
        monitoring.isUnseenFinished = { [weak self] in self?.sessionAttentionLog?.isUnseen($0) ?? false }
    }

    func applySessionSources(_ snapshot: SessionSourceCoordinator.Snapshot, now: Date = .now) {
        guard let agents = snapshot.orcaAgents else {
            // Keep Orca's titles from the last successful read.
            sessionSources.setTitles(sessionSources.titles.merging(snapshot.titles) { _, new in new })
            return
        }
        let merged = OrcaSessionMerger.merge(agents, into: state.sessions, now: now)
        // Orca's title is the one the user sees in its sidebar.
        sessionSources.setTitles(snapshot.titles.merging(merged.titles) { _, orca in orca })
        monitoring.orcaAliveSessionIDs = merged.aliveSessionIDs

        let next = SessionState(sessions: merged.sessions)
        if next != state {
            state = next
            monitoring.onSessionsReconciled?()
        }
        for request in merged.newRequests {
            applyTrackedEvent(.permissionRequested(request), updateLastActionMessage: false, ingress: .rollout)
        }
    }

    /// Orca's list says that an agent waits, not what for, and only Orca can
    /// answer. Returns true when the answer was turned into opening it there.
    func opensInOrcaInsteadOfAnswering(_ session: AgentSession) -> Bool {
        guard session.isListedByOrcaOnly else { return false }
        jumpToSession(session)
        return true
    }
}

extension AgentSession {
    /// The app the session runs in when it hosts agents of its own ("Orca"),
    /// otherwise the agent ("Claude", "Codex", ...).
    var sourceLabel: String {
        isHostedByOrca ? OrcaHost.appName : completionReplyRecipientName
    }
}
