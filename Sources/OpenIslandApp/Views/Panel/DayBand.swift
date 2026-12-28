import SwiftUI

/// The day as a strip: filled where focus blocks finished, gray where they
/// are planned. Empty stretches carry no mark; nothing here scolds.
struct DayBand: View {
    var blocks: [TaskBoard.DayBlock]
    var day: Date
    var height: CGFloat = 10
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// 9:00–21:00, widened to whole hours when a block falls outside.
    struct Span: Equatable {
        var start: Date
        var end: Date

        init(blocks: [TaskBoard.DayBlock], day: Date, calendar: Calendar = .current) {
            let midnight = calendar.startOfDay(for: day)
            let hour: (Int) -> Date = { calendar.date(byAdding: .hour, value: $0, to: midnight) ?? midnight }
            let first = blocks.map(\.start).min() ?? hour(9)
            let last = blocks.map(\.end).max() ?? hour(21)
            start = min(hour(9), max(midnight, hour(Int(first.timeIntervalSince(midnight) / 3600))))
            end = max(hour(21), min(hour(24), hour(Int((last.timeIntervalSince(midnight) / 3600).rounded(.up)))))
        }

        func fraction(_ date: Date) -> CGFloat {
            let total = end.timeIntervalSince(start)
            guard total > 0 else { return 0 }
            return CGFloat(min(1, max(0, date.timeIntervalSince(start) / total)))
        }

        var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
    }

    var body: some View {
        let span = Span(blocks: blocks, day: day)
        VStack(spacing: 4) {
            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    PanelStyle.hover
                    ForEach(blocks) { block in
                        let x = span.fraction(block.start) * proxy.size.width
                        let width = max(3, (span.fraction(block.end) - span.fraction(block.start)) * proxy.size.width)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(block.isPlanned ? PanelStyle.quiet.opacity(0.7) : PanelStyle.ink)
                            .frame(width: width, height: height)
                            .offset(x: x)
                            .transition(blockTransition)
                    }
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.62), value: blocks)

            HStack {
                hour(span.start)
                Spacer()
                hour(span.middle)
                Spacer()
                hour(span.end)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(blocks.count { !$0.isPlanned })"))
    }

    /// Falls into place from above with a little weight.
    private var blockTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .top)
    }

    /// `15:00` whatever the system clock style, so the labels stay narrow.
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    private func hour(_ date: Date) -> some View {
        Text(verbatim: Self.clock(date))
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(PanelStyle.dim)
    }
}
