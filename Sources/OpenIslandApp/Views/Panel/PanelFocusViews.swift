import SwiftUI
import OpenIslandCore

/// Focus mode: the countdown, the task, two buttons, nothing else.
struct PanelFocusRunning: View {
    var task: String
    var phase: FocusTimerState.Phase
    var actions: PanelActions
    var lang: LanguageManager

    var body: some View {
        VStack(spacing: 6) {
            PanelCountdown(phase: phase)
            Text(task)
                .font(.system(size: 16))
                .lineLimit(1)
                .truncationMode(.tail)
            HStack(spacing: PanelStyle.gap) {
                if case .paused = phase {
                    Button(lang.t("panel.resume"), action: actions.resume).buttonStyle(PanelButtonStyle())
                } else {
                    Button(lang.t("panel.pause"), action: actions.pause).buttonStyle(PanelButtonStyle())
                }
                Button(lang.t("panel.finish"), action: actions.finishCurrent)
                    .buttonStyle(PanelButtonStyle(isPrimary: true))
            }
            .padding(.top, 10)
        }
        .foregroundStyle(PanelStyle.ink)
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
    }
}

/// Large countdown. Ticks from a task: `TimelineView` stops while the
/// overlay window does not count as visible.
private struct PanelCountdown: View {
    var phase: FocusTimerState.Phase
    @State private var now = Date.now

    var body: some View {
        Text(FocusTimerFormat.countdown(remaining))
            .font(.system(size: 44, weight: .semibold).monospacedDigit())
            .opacity(isPaused ? 0.5 : 1)
            .task(id: phase) {
                while !Task.isCancelled {
                    now = .now
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }

    private var isPaused: Bool {
        if case .paused = phase { return true }
        return false
    }

    private var remaining: TimeInterval {
        FocusTimerState(phase: phase).remaining(at: now)
    }
}

/// Time is up: is it done? Then what the agents need, approvals first.
struct PanelTimeUp: View {
    static let extraMinutes = 15

    var task: String
    var content: PanelContent
    var actions: PanelActions
    var lang: LanguageManager
    var width: CGFloat
    @Binding var fold: PanelFold?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: PanelStyle.gap) {
                Text(task)
                    .font(PanelStyle.title)
                    .foregroundStyle(PanelStyle.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(lang.t("panel.extend", Self.extraMinutes)) { actions.extend(Self.extraMinutes) }
                    .buttonStyle(PanelButtonStyle())
                Button(lang.t("panel.finish"), action: actions.finishCurrent)
                    .buttonStyle(PanelButtonStyle(isPrimary: true))
            }
            .frame(height: PanelStyle.rowHeight)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(content.waiting) { row in
                    PanelWaitingRow(
                        row: row, isOpen: fold == .waiting(row.id), isSelected: false,
                        textWidth: NotchPanelView.commandWidth(in: width),
                        actions: actions, lang: lang,
                        toggle: { fold = fold == .waiting(row.id) ? nil : .waiting(row.id) }
                    )
                }
                PanelFinishedRows(
                    rows: content.finished, isOpen: fold == .finished, isSelected: false,
                    actions: actions, lang: lang,
                    toggle: { fold = fold == .finished ? nil : .finished }
                )
            }
            .padding(.top, content.waiting.isEmpty && content.finished.isEmpty ? 0 : 12)

            DayBand(blocks: content.blocks, day: content.day)
                .padding(.top, 16)
        }
        .frame(width: width, alignment: .leading)
    }
}
