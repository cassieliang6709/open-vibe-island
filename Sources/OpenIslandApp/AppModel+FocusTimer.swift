import AppKit
import Foundation
import OpenIslandCore
import UserNotifications

/// Notch focus timer: "Next 25 min: <task>" → countdown in the closed
/// island → "Done?" when the block ends, then the next task. Blocks run the
/// task board's current task and are recorded in `focus_blocks`.
extension AppModel {
    static let focusTimerEnabledDefaultsKey = "feature.focusTimer.enabled"
    static let focusTimerMinutesDefaultsKey = "feature.focusTimer.minutes"
    static let focusTimerStateDefaultsKey = "feature.focusTimer.state"
    /// Optional override of the daily-notes root (`defaults write`).
    static let focusTimerDailyNoteDirectoryKey = "feature.focusTimer.dailyNoteDirectory"
    static let focusTimerMinutesRange = 1...120
    /// Environment overrides, so a dev run can stay off the real data.
    static let dailyNoteDirectoryEnvironmentKey = "OPEN_ISLAND_DAILY_NOTE_DIR"
    static let taskDatabaseEnvironmentKey = "OPEN_ISLAND_TASKS_DB"

    static var focusTimerDailyNoteDirectory: URL {
        if let custom = ProcessInfo.processInfo.environment[dailyNoteDirectoryEnvironmentKey], !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if let custom = UserDefaults.standard.string(forKey: focusTimerDailyNoteDirectoryKey),
           !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Cassie Life Archive/99 参考/归档/05 随笔与日记", isDirectory: true)
    }

    /// Whether the focus card belongs at the top of the opened island.
    /// Agent notification cards (approval / question / completion) keep the
    /// panel to themselves.
    var showsFocusTimerCard: Bool {
        guard focusTimerEnabled else { return false }
        return !(notchOpenReason == .notification && islandSurface.sessionID != nil)
    }

    // MARK: - Lifecycle

    static var usesCustomTaskDatabase: Bool {
        !(ProcessInfo.processInfo.environment[taskDatabaseEnvironmentKey] ?? "").isEmpty
    }

    /// Opens the shared task database. Only the running app calls this;
    /// models built in tests and harness scenarios keep an empty board.
    func connectTaskBoard() {
        let custom = ProcessInfo.processInfo.environment[Self.taskDatabaseEnvironmentKey] ?? ""
        taskBoard.connect(
            storeURL: custom.isEmpty ? TaskStore.defaultURL() : URL(fileURLWithPath: custom),
            diaryDirectory: Self.focusTimerDailyNoteDirectory
        )
    }

    func restoreFocusTimer() {
        let defaults = UserDefaults.standard
        focusTimerEnabled = defaults.bool(forKey: Self.focusTimerEnabledDefaultsKey)
        let storedMinutes = defaults.integer(forKey: Self.focusTimerMinutesDefaultsKey)
        if Self.focusTimerMinutesRange.contains(storedMinutes) {
            focusTimerMinutes = storedMinutes
        }
        if let data = defaults.data(forKey: Self.focusTimerStateDefaultsKey),
           let stored = try? JSONDecoder().decode(FocusTimerState.self, from: data) {
            focusTimer = stored
        }
        taskBoard.fallbackMinutes = focusTimerMinutes
        taskBoard.onReload = { [weak self] in self?.syncFocusDraft() }
        guard focusTimerEnabled else {
            focusTimer.stop()
            return
        }
        if case .idle = focusTimer.phase {
            focusDraftTask = ""
        } else {
            focusDraftPrefill = focusTimer.task
            focusDraftTask = focusTimer.task
        }
        scheduleFocusTimerExpiry()
        refreshFocusTodos()
    }

    func focusTimerEnabledDidChange(from oldValue: Bool) {
        guard hasFinishedInit, focusTimerEnabled != oldValue else { return }
        UserDefaults.standard.set(focusTimerEnabled, forKey: Self.focusTimerEnabledDefaultsKey)
        if focusTimerEnabled {
            refreshFocusTodos()
        } else {
            recordBlockEnd(.skipped, now: .now)
            focusTimer.stop()
            scheduleFocusTimerExpiry()
            focusDraftTask = ""
            persistFocusTimer()
            flushDeferredInterruptions(announce: true)
        }
        refreshOverlayPlacementIfVisible()
    }

    func focusTimerMinutesDidChange(from oldValue: Int) {
        guard hasFinishedInit, focusTimerMinutes != oldValue else { return }
        let clamped = min(max(focusTimerMinutes, Self.focusTimerMinutesRange.lowerBound), Self.focusTimerMinutesRange.upperBound)
        if clamped != focusTimerMinutes {
            focusTimerMinutes = clamped
            return
        }
        taskBoard.fallbackMinutes = focusTimerMinutes
        UserDefaults.standard.set(focusTimerMinutes, forKey: Self.focusTimerMinutesDefaultsKey)
    }

    // MARK: - Daily note

    /// Re-reads today's todos off the main thread and prefills the draft
    /// when it is empty and no block is running. Refreshes the board too.
    func refreshFocusTodos(now: Date = .now) {
        taskBoard.refresh()
        let directory = Self.focusTimerDailyNoteDirectory
        Task { @MainActor [weak self] in
            let todos = await Task.detached(priority: .utility) {
                DailyNoteTodos.load(from: directory, date: now)
            }.value
            guard let self else { return }
            if todos != self.focusTodos {
                self.focusTodos = todos
            }
            if case .idle = self.focusTimer.phase,
               self.taskBoard.current == nil,
               self.focusDraftTask.trimmingCharacters(in: .whitespaces).isEmpty,
               let suggestion = self.focusTimer.suggestedTask(from: todos, day: FocusTimerFormat.dayString(now)) {
                self.focusDraftPrefill = suggestion
                self.focusDraftTask = suggestion
            }
        }
    }

    // MARK: - Actions

    /// Starts the board's current task for its own minutes. Text typed into
    /// `focusDraftTask` wins: it runs as that task, added to today if new.
    /// `minutes` overrides the task's own length for this block.
    func startFocusBlock(minutes: Int? = nil, now: Date = .now) {
        guard !FocusModePolicy.isFocusPhase(focusTimer.phase) else { return }
        let draft = focusDraftTask.trimmingCharacters(in: .whitespacesAndNewlines)
        let typed = draft.isEmpty || draft == focusDraftPrefill ? nil : draft
        guard let task = typed.map(boardTask(forDraft:)) ?? taskBoard.current else {
            beginFocusBlock(title: draft, task: nil, minutes: focusTimerMinutes, now: now)
            return
        }
        beginFocusBlock(title: task.title, task: task, minutes: minutes ?? taskBoard.minutes(for: task), now: now)
    }

    /// "再来 15 分钟": runs the task that just ended for `minutes` more.
    /// Works only while the "Done?" question shows.
    func extendFocusBlock(minutes: Int = 15, now: Date = .now) {
        guard focusTimer.phase == .timeUp, minutes > 0 else { return }
        let task = focusTimer.taskID.flatMap(taskBoard.openTask(id:))
            ?? openTask(matching: focusTimer.task)
        beginFocusBlock(title: focusTimer.task, task: task, minutes: minutes, now: now)
    }

    private func beginFocusBlock(title: String, task: TaskItem?, minutes: Int, now: Date) {
        guard !title.isEmpty else { return }
        // Starting over an unanswered "Done?" means it was not done yet.
        recordBlockEnd(.notYet, now: now)
        focusTimer.start(task: title, taskID: task?.id, duration: TimeInterval(minutes * 60), now: now)
        if let task {
            focusTimer.blockID = taskBoard.beginBlock(task: task, minutes: minutes, at: now)
        }
        focusDraftPrefill = title
        focusDraftTask = title
        dismissFocusSummary()
        persistFocusTimer()
        scheduleFocusTimerExpiry()
        requestFocusNotificationAuthorization()
        refreshOverlayPlacementIfVisible()
        // Collapse so the countdown in the closed island takes over.
        if notchStatus == .opened {
            notchClose()
        }
        overlay.overlayPanelController.relinquishKeyFocus()
    }

    /// The board task a typed draft refers to, added to today when new.
    private func boardTask(forDraft draft: String) -> TaskItem? {
        openTask(matching: draft) ?? taskBoard.addTask(title: draft)
    }

    /// Finds a task by title. Titles taken straight from the note may still
    /// carry the time slot that board titles leave out.
    private func openTask(matching title: String) -> TaskItem? {
        taskBoard.openTask(titled: title)
            ?? taskBoard.openTask(titled: FocusPillContent.compactTask(title))
    }

    /// Keeps the draft on the board's current task until the user types.
    private func syncFocusDraft() {
        guard case .idle = focusTimer.phase, taskBoard.isConnected else { return }
        let title = taskBoard.current?.title ?? ""
        let isUntouched = focusDraftTask.isEmpty || focusDraftTask == focusDraftPrefill
        focusDraftPrefill = title
        if isUntouched, focusDraftTask != title {
            focusDraftTask = title
        }
    }

    func pauseFocusBlock(now: Date = .now) {
        focusTimer.pause(now: now)
        scheduleFocusTimerExpiry()
        persistFocusTimer()
    }

    func resumeFocusBlock(now: Date = .now) {
        focusTimer.resume(now: now)
        persistFocusTimer()
        scheduleFocusTimerExpiry()
    }

    /// Ends the block now and asks "Done?" without a notification.
    func skipFocusBlock(now: Date = .now) {
        focusTimer.skip(now: now)
        scheduleFocusTimerExpiry()
        persistFocusTimer()
        flushDeferredInterruptions(announce: true)
        refreshOverlayPlacementIfVisible()
    }

    /// "做完了" while the block is still running or paused: ends it now and
    /// completes the task without asking.
    func finishFocusBlock(now: Date = .now) {
        skipFocusBlock(now: now)
        answerFocusBlock(done: true, now: now)
    }

    /// Done completes the task and moves the next one up without starting
    /// it. Not done keeps the same task current.
    func answerFocusBlock(done: Bool, now: Date = .now) {
        guard focusTimer.phase == .timeUp else { return }
        // State saved by older versions has a title but no ID.
        let taskID = focusTimer.taskID ?? openTask(matching: focusTimer.task)?.id
        recordBlockEnd(done ? .done : .notYet, now: now)
        let next = focusTimer.answer(
            done: done,
            todos: focusTodos,
            day: FocusTimerFormat.dayString(now)
        )
        focusDraftPrefill = next
        focusDraftTask = next
        if done, let taskID {
            taskBoard.complete(taskID)
        }
        syncFocusDraft()
        persistFocusTimer()
        refreshOverlayPlacementIfVisible()
        // The note may have changed during the block.
        refreshFocusTodos(now: now)
    }

    /// Closes the open `focus_blocks` row at the moment work stopped, not
    /// when the question was answered.
    private func recordBlockEnd(_ outcome: FocusBlockOutcome, now: Date) {
        guard let blockID = focusTimer.blockID else { return }
        taskBoard.endBlock(blockID, outcome: outcome, at: focusTimer.endedAt ?? now)
        focusTimer.blockID = nil
    }

    // MARK: - Expiry

    /// Arms the time-up timer for a running block, or cancels it. While a
    /// block runs, an activity assertion keeps App Nap from coalescing the
    /// timer and freezing the countdown in the closed island.
    func scheduleFocusTimerExpiry() {
        focusTimerExpiryTask?.cancel()
        focusTimerExpiryTask = nil
        guard case let .running(endsAt) = focusTimer.phase else {
            endFocusTimerActivity()
            return
        }
        if focusTimerActivity == nil {
            focusTimerActivity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep],
                reason: "Focus timer countdown"
            )
        }
        focusTimerExpiryTask = Task { @MainActor [weak self] in
            let delay = max(0, endsAt.timeIntervalSinceNow)
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            self?.handleFocusTimerDue()
        }
    }

    private func endFocusTimerActivity() {
        guard let focusTimerActivity else { return }
        ProcessInfo.processInfo.endActivity(focusTimerActivity)
        self.focusTimerActivity = nil
    }

    func handleFocusTimerDue(now: Date = .now) {
        focusTimerExpiryTask = nil
        guard focusTimer.expireIfDue(now: now) else {
            // Woke early (clock change); try again.
            scheduleFocusTimerExpiry()
            return
        }
        endFocusTimerActivity()
        persistFocusTimer()
        // The time-up sound and island below also announce the summary.
        flushDeferredInterruptions(announce: false)
        NotificationSoundService.playNotification(isMuted: isSoundMuted)
        postFocusTimeUpNotification()
        presentFocusTimeUp()
    }

    /// Opens the island on the "Done?" card unless an agent card is showing;
    /// that card wins and the closed island keeps the "Done?" cue.
    private func presentFocusTimeUp() {
        if notchStatus == .opened {
            if islandSurface.isNotificationCard { return }
            refreshOverlayPlacementIfVisible()
            if notchOpenReason == .hover {
                notchOpen(reason: .notification, surface: .sessionList())
            }
            return
        }
        notchOpen(reason: .notification, surface: .sessionList())
    }

    // MARK: - macOS notification

    /// `UNUserNotificationCenter` needs a bundle; `swift run` has none.
    private var canUseUserNotifications: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    private func requestFocusNotificationAuthorization() {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postFocusTimeUpNotification() {
        guard canUseUserNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = lang.t("island.focus.notificationTitle")
        content.body = lang.t("island.focus.notificationBody", focusTimer.task)
        let request = UNNotificationRequest(
            identifier: "open-island.focus-timer.time-up",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    // MARK: - Persistence

    private func persistFocusTimer() {
        guard let data = try? JSONEncoder().encode(focusTimer) else { return }
        UserDefaults.standard.set(data, forKey: Self.focusTimerStateDefaultsKey)
    }
}

extension AppModel {
    /// Running block in the closed island, else the task that is up next.
    var closedFocusPillContent: FocusPillContent? {
        guard focusTimerEnabled, focusTimer.isActive else {
            return taskBoard.current.map {
                FocusPillContent(task: $0.title, phase: .idle, timeUpText: "", startText: upcomingStartText)
            }
        }
        return FocusPillContent(
            task: focusTimer.task,
            phase: focusTimer.phase,
            timeUpText: lang.t("island.focus.doneQuestion")
        )
    }
}
