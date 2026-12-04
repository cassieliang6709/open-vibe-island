import SwiftUI
import OpenIslandCore

/// Top-of-panel list of sessions waiting on the user's reply, each with
/// jump back / snooze until tomorrow / dismiss actions.
struct WaitingOnYouSection: View {
    let sessions: [AgentSession]
    let referenceDate: Date
    let sideInset: CGFloat
    let lang: LanguageManager
    let askedAt: (AgentSession) -> Date?
    let onJump: (AgentSession) -> Void
    let onSnooze: (AgentSession) -> Void
    let onDismiss: (AgentSession) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ForEach(sessions) { session in
                WaitingOnYouRow(
                    session: session,
                    waitedText: waitedText(for: session),
                    lang: lang,
                    onJump: { onJump(session) },
                    onSnooze: { onSnooze(session) },
                    onDismiss: { onDismiss(session) }
                )
                .padding(.horizontal, sideInset)
                .overlay(alignment: .top) { divider }
            }
        }
        .overlay(alignment: .bottom) { divider }
    }

    private var header: some View {
        HStack(spacing: 7) {
            WaitingOnYouBadge(count: sessions.count)
            Text(lang.t("island.waitingOnYou.title"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WaitingOnYouBadge.fill)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, sideInset)
        .frame(height: 32)
    }

    private var divider: some View {
        Rectangle()
            .fill(.white.opacity(0.055))
            .frame(height: 1)
    }

    private func waitedText(for session: AgentSession) -> String? {
        guard let askedAt = askedAt(session) else { return nil }
        let minutes = max(0, Int(referenceDate.timeIntervalSince(askedAt) / 60))
        if minutes < 60 {
            return lang.t("island.waitingOnYou.waitedMinutes", minutes)
        }
        return lang.t("island.waitingOnYou.waitedHours", minutes / 60)
    }
}

private struct WaitingOnYouRow: View {
    let session: AgentSession
    let waitedText: String?
    let lang: LanguageManager
    let onJump: () -> Void
    let onSnooze: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(V6Palette.paper.opacity(0.92))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if let waitedText {
                    Text(waitedText)
                        .font(.system(size: 11))
                        .foregroundStyle(V6Palette.paper.opacity(0.5))
                        .lineLimit(1)
                }
            }

            if let question {
                Text(question)
                    .font(.system(size: 12))
                    .foregroundStyle(V6Palette.paper.opacity(0.72))
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                WaitingOnYouActionButton(title: lang.t("island.waitingOnYou.jump"), isPrimary: true, action: onJump)
                WaitingOnYouActionButton(title: lang.t("island.waitingOnYou.snooze"), isPrimary: false, action: onSnooze)
                WaitingOnYouActionButton(title: lang.t("island.waitingOnYou.dismiss"), isPrimary: false, action: onDismiss)
            }
            .padding(.top, 2)
        }
        .padding(.vertical, 10)
    }

    private var title: String {
        session.waitingOnYouTitle
    }

    private var question: String? {
        session.waitingOnYouQuestionLine
    }
}

extension AgentSession {
    /// The closing line of the agent's message, where the question sits.
    var waitingOnYouQuestionLine: String? {
        guard let message = completionAssistantMessageText else { return nil }
        let lines = message
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return nil }
        return last.replacingOccurrences(of: "**", with: "")
    }

    var waitingOnYouTitle: String {
        let workspace = spotlightWorkspaceName
        guard !workspace.isEmpty, workspace != "/" else {
            return tool.displayName
        }
        return "\(tool.displayName) · \(workspace)"
    }
}

private struct WaitingOnYouActionButton: View {
    let title: String
    let isPrimary: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: isPrimary ? .semibold : .regular))
                .foregroundStyle(isPrimary ? WaitingOnYouBadge.ink : V6Palette.paper.opacity(isHovered ? 0.95 : 0.8))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background {
                    if isPrimary {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(WaitingOnYouBadge.fill.opacity(isHovered ? 0.88 : 1))
                    } else {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(V6Palette.paper.opacity(isHovered ? 0.45 : 0.3), lineWidth: 0.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
