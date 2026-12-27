import SwiftUI
import OpenIslandCore

/// Shown once when focus mode ends: the agent interruptions held during
/// the block, approvals first. Tapping a row jumps to that session.
struct FocusSummaryCard: View {
    let model: AppModel
    let sideInset: CGFloat

    static let maxVisibleRows = 6
    static let rowHeight: CGFloat = 30
    private static let headerHeight: CGFloat = 18
    private static let verticalPadding: CGFloat = 8
    /// Gap to the next card (the opened island's VStack spacing).
    private static let stackSpacing: CGFloat = 8

    /// Height the card takes in the opened island; zero when empty.
    static func height(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else { return 0 }
        let rows = CGFloat(min(itemCount, maxVisibleRows))
        return verticalPadding * 2 + headerHeight + 4 + rows * rowHeight + stackSpacing
    }

    private var lang: LanguageManager { model.lang }

    private var items: [DeferredInbox.Item] {
        Array(model.focusSummaryItems.prefix(Self.maxVisibleRows))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            ForEach(items) { item in
                FocusSummaryRow(model: model, item: item)
            }
        }
        .padding(.vertical, Self.verticalPadding)
        .padding(.horizontal, sideInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height(itemCount: items.count) - Self.stackSpacing)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.white.opacity(0.055))
                .frame(height: 1)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "tray.full.fill")
                .font(.system(size: 11, weight: .semibold))
            Text(lang.t("island.focusSummary.title", model.focusSummaryItems.count))
                .font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                model.dismissFocusSummary()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(V6Palette.paper.opacity(0.6))
                    .frame(width: 18, height: 18)
                    .background(.white.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help(lang.t("island.focusSummary.dismiss"))
            .accessibilityLabel(lang.t("island.focusSummary.dismiss"))
        }
        .foregroundStyle(V6Palette.paper.opacity(0.62))
        .frame(height: Self.headerHeight)
    }
}

private struct FocusSummaryRow: View {
    let model: AppModel
    let item: DeferredInbox.Item

    private var lang: LanguageManager { model.lang }
    private var session: AgentSession? { model.state.session(id: item.sessionID) }

    var body: some View {
        Button {
            model.openFocusSummaryItem(item)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: style.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(style.tint)
                    .frame(width: 16)
                Text(lang.t(style.labelKey))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(style.tint)
                    .fixedSize()
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(V6Palette.paper.opacity(0.88))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(waited)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(V6Palette.paper.opacity(0.45))
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(V6Palette.paper.opacity(0.35))
            }
            .padding(.horizontal, 8)
            .frame(height: FocusSummaryCard.rowHeight - 2)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .frame(height: FocusSummaryCard.rowHeight)
    }

    private var title: String {
        guard let session else { return item.sessionID }
        let trimmed = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? session.tool.displayName : trimmed
    }

    /// How long the session has waited since its first held event.
    private var waited: String {
        let minutes = max(0, Int(Date.now.timeIntervalSince(item.firstReceivedAt) / 60))
        guard minutes > 0 else { return lang.t("island.focusSummary.justNow") }
        return lang.t("island.focusSummary.minutesAgo", minutes)
    }

    private var style: FocusSummaryRowStyle {
        FocusSummaryRowStyle.of(item.kind)
    }
}

private struct FocusSummaryRowStyle {
    let symbol: String
    let tint: Color
    let labelKey: String

    static func of(_ kind: InterruptionKind) -> FocusSummaryRowStyle {
        switch kind {
        case .permission:
            FocusSummaryRowStyle(
                symbol: "hand.raised.fill",
                tint: WaitingOnYouBadge.fill,
                labelKey: "island.focusSummary.permission"
            )
        case .question:
            FocusSummaryRowStyle(
                symbol: "questionmark.bubble.fill",
                tint: Color(red: 0.55, green: 0.75, blue: 1.0),
                labelKey: "island.focusSummary.question"
            )
        case .completion:
            FocusSummaryRowStyle(
                symbol: "checkmark.circle.fill",
                tint: V6Palette.paper.opacity(0.6),
                labelKey: "island.focusSummary.completion"
            )
        }
    }
}
