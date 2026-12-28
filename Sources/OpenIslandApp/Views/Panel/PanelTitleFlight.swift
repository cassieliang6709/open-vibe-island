import AppKit
import SwiftUI

/// After Start, the task title shrinks from the panel into its place beside
/// the notch, so it is clear where the task went.
struct PanelTitleFlight: View {
    static let duration: TimeInterval = 0.38
    private static let titleSize: CGFloat = 20
    private static let titleFont = Font.system(size: titleSize, weight: .semibold)

    var title: String
    /// Leading edge and vertical center of the title, in the island's space.
    var from: CGPoint
    var to: CGPoint
    /// Width of the text once it sits beside the notch.
    var finalWidth: CGFloat
    @State private var hasLanded = false

    private var finalScale: CGFloat { FocusPillContent.font.pointSize / Self.titleSize }

    var body: some View {
        let point = hasLanded ? to : from
        Text(title)
            .font(Self.titleFont)
            .foregroundStyle(PanelStyle.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: finalWidth / finalScale, height: 26, alignment: .leading)
            .scaleEffect(hasLanded ? finalScale : 1, anchor: .leading)
            .opacity(hasLanded ? 0.72 : 1)
            .offset(x: point.x, y: point.y - 13)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear {
                withAnimation(.timingCurve(0.3, 0, 0.1, 1, duration: Self.duration)) { hasLanded = true }
            }
    }
}
