import Carbon.HIToolbox
import Foundation
import OpenIslandCore

/// Feeds the opened notch panel: turns live state into `PanelContent` and
/// panel buttons into model calls.
extension AppModel {
    /// An agent asked for something, so the island opened on that row alone.
    var isPanelNotification: Bool {
        guard notchOpenReason == .notification,
              let session = islandSurface.sessionID.flatMap(state.session(id:)) else { return false }
        return session.phase == .waitingForApproval || session.phase == .waitingForAnswer
    }

    var panelContent: PanelContent {
        let row = { (task: TaskItem) in
            PanelContent.TaskRow(id: task.id, title: task.title, minutes: self.taskBoard.minutes(for: task))
        }
        let groups = panelSessionGroups
        return PanelContent(
            current: taskBoard.current.map(row),
            queue: taskBoard.queue.map(row),
            upcoming: taskBoard.upcoming.map(row),
            waiting: groups.waiting.map(panelWaitingRow),
            finished: groups.unseenFinished.map(panelSessionRow),
            running: groups.running.map(panelSessionRow),
            idle: groups.idle.map(panelSessionRow),
            blocks: taskBoard.dayBlocks,
            doneCount: taskBoard.doneCount
        )
    }

    var panelActions: PanelActions {
        PanelActions(
            start: { [weak self] in self?.startPanelBlock(minutes: $0) },
            finishCurrent: { [weak self] in self?.finishPanelTask() },
            complete: { [weak self] id in
                self?.playTaskDone()
                self?.taskBoard.complete(id)
            },
            enqueue: { [weak self] in self?.taskBoard.enqueue($0) },
            clearQueue: { [weak self] in self?.taskBoard.clearQueue() },
            addTask: { [weak self] in self?.taskBoard.add(title: $0) },
            approve: { [weak self] in self?.approvePermission(for: $0, action: $1) },
            answer: { [weak self] in self?.answerQuestion(for: $0, answer: $1) },
            openSession: { [weak self] in self?.openPanelSession($0) },
            markFinishedSeen: { [weak self] in self?.markAllFinishedSeen() },
            dismissReply: { [weak self] in self?.dismissPanelReply($0) },
            pause: { [weak self] in self?.pauseFocusBlock() },
            resume: { [weak self] in self?.resumeFocusBlock() },
            extend: { [weak self] in self?.extendFocusBlock(minutes: $0) }
        )
    }

    /// `sessionGroups`, with questions asked in plain text moved from
    /// "finished" to "waiting": the agent cannot go on without an answer.
    var panelSessionGroups: SessionGroups {
        sessionGroups.movingToWaiting(Set(waitingOnYouSessionIDs))
    }

    func openPanelSession(_ id: String) {
        guard let session = state.session(id: id) else { return }
        jumpToSession(session)
        notchClose()
    }

    /// "知道了" on a plain-text question that needs no reply.
    func dismissPanelReply(_ id: String) {
        guard let session = state.session(id: id) else { return }
        dismissWaitingOnYou(session)
        markFinishedSeen(session)
    }

    var isPanelTimeUp: Bool {
        focusTimerEnabled && focusTimer.phase == .timeUp
    }

    /// Nil minutes: the task's own length.
    func startPanelBlock(minutes: Int?) {
        guard let current = taskBoard.current else { return }
        // Pressing Start is the consent the old on/off switch stood for.
        if !focusTimerEnabled { focusTimerEnabled = true }
        focusDraftTask = ""
        panelTitleFlight = FocusPillContent.compactTask(current.title)
        startFocusBlock(minutes: minutes)
    }

    /// Done, whether a block runs, just ended, or was never started.
    func finishPanelTask() {
        playTaskDone()
        switch focusTimer.phase {
        case .running, .paused: finishFocusBlock()
        case .timeUp: answerFocusBlock(done: true)
        case .idle:
            if let current = taskBoard.current { taskBoard.complete(current.id) }
            return
        }
        closePanelAfterDone()
    }

    /// The day band fills, then the island folds away, unless agents need
    /// the user or a new block or question took over meanwhile.
    private func closePanelAfterDone() {
        let content = panelContent
        guard content.waiting.isEmpty, content.finished.isEmpty else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, self.notchStatus == .opened, self.focusTimer.phase == .idle,
                  !self.isPanelNotification else { return }
            self.notchClose()
        }
    }

    /// Keeps "14:00" in the closed island honest without a per-second tick.
    func startPanelClock() {
        panelClockTask?.cancel()
        panelClockTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let text = FocusPillContent.startText(for: self.taskBoard.current?.startAt, now: .now)
                if text != self.upcomingStartText { self.upcomingStartText = text }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    func playTaskDone() {
        guard !isSoundMuted else { return }
        NotificationSoundService.play("Pop")
    }

    /// Opens with the first row selected, so Return starts the task.
    func togglePanelFromKeyboard() {
        guard notchStatus == .closed else { return notchClose() }
        panelOpenedFromKeyboard = true
        notchOpen(reason: .click)
    }

    /// ⌃⌥N: free in macOS, input methods and the usual editors.
    func registerPanelHotKey() {
        panelHotKey = GlobalHotKey(keyCode: kVK_ANSI_N, modifiers: controlKey | optionKey) { [weak self] in
            self?.togglePanelFromKeyboard()
        }
    }

    // MARK: Rows

    func panelWaitingRow(_ session: AgentSession) -> PanelContent.WaitingRow {
        PanelContent.WaitingRow(id: session.id, name: displayName(for: session), kind: panelWaitingKind(session))
    }

    private func panelWaitingKind(_ session: AgentSession) -> PanelContent.WaitingKind {
        if let request = session.permissionRequest {
            let text = request.fullText ?? session.currentCommandPreviewText ?? request.summary
            return .approval(
                command: Self.panelCommand(text, toolName: request.toolName),
                toolName: request.toolName,
                isWhole: request.fullText != nil,
                inTerminal: request.requiresTerminalApproval
            )
        }
        if let prompt = session.questionPrompt {
            return .question(prompt)
        }
        return .reply
    }

    /// Shell commands read as they are; other tools need their name in front.
    static func panelCommand(_ text: String, toolName: String?) -> String {
        guard let toolName, !["bash", "shell"].contains(toolName.lowercased()) else { return text }
        return "\(toolName) \(text)"
    }

    private func panelSessionRow(_ session: AgentSession) -> PanelContent.SessionRow {
        PanelContent.SessionRow(
            id: session.id,
            name: displayName(for: session),
            detail: panelDetail(session),
            origin: "\(session.sourceLabel)\(lang.t("panel.join"))\(session.spotlightAgeBadge)"
        )
    }

    private func panelDetail(_ session: AgentSession) -> String {
        guard session.phase == .completed else {
            return session.spotlightActivityLineText ?? ""
        }
        return resultLine(for: session) ?? ""
    }
}
