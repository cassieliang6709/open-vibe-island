import AppKit
import SwiftUI
import OpenIslandCore

// MARK: - Closed island

/// What the closed island shows while a focus block is active.
struct FocusPillContent: Equatable {
    /// Task as shown in the closed island; see `compactTask(_:)`.
    var task: String
    var phase: FocusTimerState.Phase
    /// Localized "Done?" shown once the block has ended.
    var timeUpText: String
    /// "14:00", only in the last minutes before the task's own start time.
    var startText: String?

    static var font: NSFont { NSFont.systemFont(ofSize: 11.5, weight: .medium) }
    static let countdownWidth: CGFloat = 40
    /// Narrowest wing beside a physical notch while focusing (default wing is 44).
    static let macbookMinWingWidth: CGFloat = 124
    /// Widest task beside a physical notch; longer tasks truncate.
    static let macbookTaskMaxWidth: CGFloat = 260
    static let externalTaskMaxWidth: CGFloat = 170
    /// At rest the pill stays narrow, to leave the menu bar alone.
    static let restingTaskMaxWidth: CGFloat = 120
    static let startNotice: TimeInterval = 5 * 60

    /// The start time to show at `now`, or nil outside the notice window.
    static func startText(for start: Date?, now: Date) -> String? {
        guard let start, start >= now, start.timeIntervalSince(now) <= startNotice else { return nil }
        return DayBand.clock(start)
    }

    init(task: String, phase: FocusTimerState.Phase, timeUpText: String, startText: String? = nil) {
        self.startText = startText
        self.task = Self.compactTask(task)
        self.phase = phase
        self.timeUpText = timeUpText
    }

    /// Drops a leading schedule like `14:00–14:15` from daily-note todos:
    /// the wing beside the notch only fits a few words.
    static func compactTask(_ task: String) -> String {
        let pattern = #"^\d{1,2}:\d{2}\s*[–—\-~～]\s*\d{1,2}:\d{2}\s*"#
        guard let range = task.range(of: pattern, options: .regularExpression) else { return task }
        let rest = task[range.upperBound...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? task : rest
    }

    var measuredTaskWidth: CGFloat {
        ceil((task as NSString).size(withAttributes: [.font: Self.font]).width)
    }

    var taskWidth: CGFloat {
        min(measuredTaskWidth, phase == .idle ? Self.restingTaskMaxWidth : Self.externalTaskMaxWidth)
    }

    /// Width of each wing beside a physical notch, sized so the whole task
    /// fits in the right wing (both wings match to keep the pill centered).
    func macbookWingWidth(pad: CGFloat, waitingCount: Int) -> CGFloat {
        let badge = waitingCount > 0 ? 5 + WaitingOnYouBadge.intrinsicWidth(of: waitingCount) : 0
        // The right wing is `Spacer + 5 + task`, so the stack spacing counts too.
        let widest = phase == .idle ? Self.restingTaskMaxWidth : Self.macbookTaskMaxWidth
        let right = 5 + min(measuredTaskWidth, widest) + badge + pad
        let left = 24 + 6 + leadingWidth + pad
        return max(phase == .idle ? 44 : Self.macbookMinWingWidth, right, left)
    }

    var leadingWidth: CGFloat {
        if phase == .timeUp {
            return ceil((timeUpText as NSString).size(withAttributes: [.font: Self.font]).width) + 2
        }
        if phase == .idle, startText == nil { return 0 }
        return Self.countdownWidth
    }
}

/// Countdown (`12:34`), paused countdown, or the orange "Done?" cue.
struct FocusPillCountdown: View {
    let content: FocusPillContent

    var body: some View {
        switch content.phase {
        case let .running(endsAt):
            FocusRunningCountdown(endsAt: endsAt)
        case let .paused(remaining):
            countdownText(remaining, opacity: 0.45)
        case .timeUp:
            Text(content.timeUpText)
                .font(Font(FocusPillContent.font))
                .foregroundStyle(V6Palette.paper)
                .lineLimit(1)
                .fixedSize()
        case .idle:
            if let startText = content.startText {
                Text(startText)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.92))
                    .fixedSize()
            }
        }
    }

    private func countdownText(_ seconds: TimeInterval, opacity: Double) -> some View {
        Text(FocusTimerFormat.countdown(seconds))
            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(V6Palette.paper.opacity(opacity))
            .lineLimit(1)
            .fixedSize()
    }
}

/// Ticks once a second from a task rather than `TimelineView`, which stops
/// updating while the overlay panel's window is not considered visible.
private struct FocusRunningCountdown: View {
    let endsAt: Date
    @State private var now = Date.now

    var body: some View {
        Text(FocusTimerFormat.countdown(endsAt.timeIntervalSince(now)))
            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(V6Palette.paper.opacity(0.92))
            .lineLimit(1)
            .fixedSize()
            .task(id: endsAt) {
                while !Task.isCancelled {
                    now = .now
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }
}

struct FocusPillTask: View {
    let content: FocusPillContent

    var body: some View {
        Text(content.task)
            .font(Font(FocusPillContent.font))
            .foregroundStyle(V6Palette.paper.opacity(0.72))
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

// MARK: - Opened island card

/// Card at the top of the opened island: pick the next task, watch the
/// running block, or answer "Done?" when it ends.
struct FocusTimerSection: View {
    let model: AppModel
    let sideInset: CGFloat

    private var lang: LanguageManager { model.lang }

    static let idleHeight: CGFloat = 80
    static let runningHeight: CGFloat = 46
    static let timeUpHeight: CGFloat = 84

    static func height(for phase: FocusTimerState.Phase) -> CGFloat {
        switch phase {
        case .idle: idleHeight
        case .running, .paused: runningHeight
        case .timeUp: timeUpHeight
        }
    }

    var body: some View {
        content
            .padding(.horizontal, sideInset)
            .frame(height: Self.height(for: model.focusTimer.phase))
            .frame(maxWidth: .infinity)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(.white.opacity(0.055))
                    .frame(height: 1)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.focusTimer.phase {
        case .idle:
            idleContent
        case .running, .paused:
            runningContent
        case .timeUp:
            timeUpContent
        }
    }

    // MARK: Idle: "Next 25 min: <task>  [Start]"

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "timer")
                    .font(.system(size: 11, weight: .semibold))
                Text(lang.t("island.focus.next", model.focusTimerMinutes))
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                iconButton("xmark", label: lang.t("island.focus.turnOff")) {
                    model.focusTimerEnabled = false
                }
            }
            .foregroundStyle(V6Palette.paper.opacity(0.62))

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    ReplyTextField(
                        placeholder: lang.t("island.focus.placeholder"),
                        text: Binding(
                            get: { model.focusDraftTask },
                            set: { model.focusDraftTask = $0 }
                        ),
                        onSubmit: { model.startFocusBlock() }
                    )
                    .frame(height: 20)

                    if !model.focusTodos.isEmpty {
                        todoMenu
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                Button(lang.t("island.focus.start")) {
                    model.startFocusBlock()
                }
                .buttonStyle(FocusPrimaryButtonStyle())
                .disabled(model.focusDraftTask.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var todoMenu: some View {
        Menu {
            ForEach(Array(model.focusTodos.enumerated()), id: \.offset) { _, todo in
                Button(todo) { model.focusDraftTask = todo }
            }
        } label: {
            Image(systemName: "list.bullet")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.55))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(lang.t("island.focus.todos"))
    }

    // MARK: Running / paused: "12:34  task  [pause] [end]"

    private var runningContent: some View {
        let pill = pillContent
        let isPaused: Bool = {
            if case .paused = model.focusTimer.phase { return true }
            return false
        }()

        return HStack(spacing: 10) {
            Image(systemName: isPaused ? "pause.circle.fill" : "timer")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.55))
            FocusPillCountdown(content: pill)
            Text(model.focusTimer.task)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(V6Palette.paper.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if isPaused {
                iconButton("play.fill", label: lang.t("island.focus.resume")) {
                    model.resumeFocusBlock()
                }
            } else {
                iconButton("pause.fill", label: lang.t("island.focus.pause")) {
                    model.pauseFocusBlock()
                }
            }
            iconButton("forward.end.fill", label: lang.t("island.focus.skip")) {
                model.skipFocusBlock()
            }
        }
    }

    // MARK: Time up: "Done?  [Done] [Not yet]"

    private var timeUpContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: "bell.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(WaitingOnYouBadge.fill)
                Text(lang.t("island.focus.timeUp"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WaitingOnYouBadge.fill)
                Text(model.focusTimer.task)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(V6Palette.paper.opacity(0.72))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Text(lang.t("island.focus.doneQuestion"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(V6Palette.paper.opacity(0.95))
                Spacer(minLength: 0)
                Button(lang.t("island.focus.notYet")) {
                    model.answerFocusBlock(done: false)
                }
                .buttonStyle(FocusSecondaryButtonStyle())
                .focusable(false)
                Button(lang.t("island.focus.done")) {
                    model.answerFocusBlock(done: true)
                }
                .buttonStyle(FocusPrimaryButtonStyle())
                .focusable(false)
            }
        }
    }

    // MARK: Helpers

    private var pillContent: FocusPillContent {
        FocusPillContent(
            task: model.focusTimer.task,
            phase: model.focusTimer.phase,
            timeUpText: lang.t("island.focus.doneQuestion")
        )
    }

    private func iconButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(V6Palette.paper.opacity(0.7))
                .frame(width: 24, height: 24)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct FocusPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.black.opacity(isEnabled ? 0.88 : 0.4))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(
                V6Palette.paper.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 0.92) : 0.3),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
    }
}

private struct FocusSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(V6Palette.paper.opacity(0.8))
            .padding(.horizontal, 14)
            .frame(height: 30)
            .background(
                .white.opacity(configuration.isPressed ? 0.06 : 0.1),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
    }
}
