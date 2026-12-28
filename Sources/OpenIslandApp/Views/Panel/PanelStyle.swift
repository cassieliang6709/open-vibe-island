import AppKit
import SwiftUI

enum PanelStyle {
    static let ink = V6Palette.paper
    static let dim = Color(red: 161 / 255, green: 156 / 255, blue: 144 / 255)
    static let quiet = Color(red: 119 / 255, green: 115 / 255, blue: 106 / 255)
    /// Orange means one thing only: an agent is waiting for the user.
    static let waiting = Color(red: 240 / 255, green: 169 / 255, blue: 74 / 255)
    static let raised = Color(red: 42 / 255, green: 42 / 255, blue: 44 / 255)
    static let hover = Color(red: 31 / 255, green: 31 / 255, blue: 33 / 255)

    static let rowHeight: CGFloat = 34
    static let markWidth: CGFloat = 16
    static let gap: CGFloat = 10
    static let text = Font.system(size: 13)
    static let mono = Font.system(size: 12, design: .monospaced)
    static let title = Font.system(size: 20, weight: .semibold)
}

struct PanelButtonStyle: ButtonStyle {
    var isPrimary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: isPrimary ? .semibold : .regular))
            .foregroundStyle(isPrimary ? Color(red: 27 / 255, green: 26 / 255, blue: 23 / 255) : PanelStyle.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(isPrimary ? PanelStyle.ink : PanelStyle.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

struct PanelDot: View {
    enum Kind { case waiting, finished, quiet }
    var kind: Kind

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 8, height: 8)
            .frame(width: PanelStyle.markWidth)
            .accessibilityHidden(true)
    }

    private var color: Color {
        switch kind {
        case .waiting: PanelStyle.waiting
        case .finished: PanelStyle.ink
        case .quiet: PanelStyle.quiet
        }
    }
}

/// The one row shape used everywhere: mark, one line of text, one action.
struct PanelRow<Mark: View, Label: View, Trailing: View>: View {
    var isSelected = false
    @ViewBuilder var mark: Mark
    @ViewBuilder var label: Label
    @ViewBuilder var trailing: Trailing
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: PanelStyle.gap) {
            mark.frame(width: PanelStyle.markWidth)
            label
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .font(PanelStyle.text)
        .foregroundStyle(PanelStyle.ink)
        .padding(.horizontal, 8)
        .frame(height: PanelStyle.rowHeight)
        .background(
            isHovered || isSelected ? PanelStyle.hover : .clear,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .padding(.horizontal, -8)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .environment(\.isPanelRowHovered, isHovered || isSelected)
    }
}

private struct PanelRowHoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isPanelRowHovered: Bool {
        get { self[PanelRowHoveredKey.self] }
        set { self[PanelRowHoveredKey.self] = newValue }
    }
}

struct PanelChevron: View {
    var isOpen: Bool

    var body: some View {
        Image(systemName: isOpen ? "chevron.up" : "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(PanelStyle.dim)
            .frame(width: 16)
            .accessibilityHidden(true)
    }
}
