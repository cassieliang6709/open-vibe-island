import AppKit
import Foundation
import OpenIslandCore
import UserNotifications

/// Notch focus timer: "Next 25 min: <task>" → countdown in the closed
/// island → "Done?" when the block ends, then the next task. Tasks are
/// prefilled from today's Obsidian daily note, which is only ever read.
extension AppModel {
    static let focusTimerEnabledDefaultsKey = "feature.focusTimer.enabled"
    static let focusTimerMinutesDefaultsKey = "feature.focusTimer.minutes"
    static let focusTimerStateDefaultsKey = "feature.focusTimer.state"
    /// Optional override of the daily-notes root (`defaults write`).
    static let focusTimerDailyNoteDirectoryKey = "feature.focusTimer.dailyNoteDirectory"
    static let focusTimerMinutesRange = 1...120

    static var focusTimerDailyNoteDirectory: URL {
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

    var focusTimerBlockDuration: TimeInterval {
        TimeInterval(focusTimerMinutes * 60)
    }

    // MARK: - Lifecycle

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
        guard focusTimerEnabled else {
            focusTimer.stop()
            return
        }
        if case .idle = focusTimer.phase {
            focusDraftTask = ""
        } else {
            focusDraftTask = focusTimer.task
        }
        scheduleFocusTimerExpiry()
        refreshFocusTodos()
    }

    func focusTimerEnabledDidChange(from oldValue: Bool) {
        guard hasFinishedInit, focusTimerEnabled != oldValue else { return }
        UserDefaults.standard.set(focusTimerEnabled, forKey: Self.focusTimerEnabledDefaultsKey)
        // DEBUG-FOCUS
        try? ("enabled=\(focusTimerEnabled) \(Date())\n" + Thread.callStackSymbols.prefix(14).joined(separator: "\n")).write(toFile: "/tmp/focus-debug.log", atomically: true, encoding: .utf8)
        if focusTimerEnabled {
            refreshFocusTodos()
        } else {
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
        UserDefaults.standard.set(focusTimerMinutes, forKey: Self.focusTimerMinutesDefaultsKey)
    }

    // MARK: - Daily note

    /// Re-reads today's todos off the main thread and prefills the draft
    /// when it is empty and no block is running.
    func refreshFocusTodos(now: Date = .now) {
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
               self.focusDraftTask.trimmingCharacters(in: .whitespaces).isEmpty,
               let suggestion = self.focusTimer.suggestedTask(from: todos, day: FocusTimerFormat.dayString(now)) {
                self.focusDraftTask = suggestion
            }
        }
    }

    // MARK: - Actions

    func startFocusBlock(now: Date = .now) {
        focusTimer.start(task: focusDraftTask, duration: focusTimerBlockDuration, now: now)
        guard case .running = focusTimer.phase else { return }
        focusDraftTask = focusTimer.task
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
    func skipFocusBlock() {
        focusTimer.skip()
        scheduleFocusTimerExpiry()
        persistFocusTimer()
        flushDeferredInterruptions(announce: true)
        refreshOverlayPlacementIfVisible()
    }

    func answerFocusBlock(done: Bool, now: Date = .now) {
        focusDraftTask = focusTimer.answer(
            done: done,
            todos: focusTodos,
            day: FocusTimerFormat.dayString(now)
        )
        persistFocusTimer()
        refreshOverlayPlacementIfVisible()
        // The note may have changed during the block.
        refreshFocusTodos(now: now)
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
    /// Focus block shown in the closed island, or nil when no block is active.
    var closedFocusPillContent: FocusPillContent? {
        guard focusTimerEnabled, focusTimer.isActive else { return nil }
        return FocusPillContent(
            task: focusTimer.task,
            phase: focusTimer.phase,
            timeUpText: lang.t("island.focus.doneQuestion")
        )
    }
}
