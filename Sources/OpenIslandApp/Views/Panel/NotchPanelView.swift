import SwiftUI
import OpenIslandCore

/// The opened notch panel: the one thing to do now, agents that need the
/// user, today's other tasks, and everything else folded into one line.
struct NotchPanelView: View {
    var content: PanelContent
    var actions: PanelActions
    var lang: LanguageManager
    var width: CGFloat
    @Binding var fold: PanelFold?
    var selection: PanelTarget?
    @State private var draft = ""
    /// Separate from `fold`: rows past the budget must stay visible while open.
    @State private var showsAllWaiting = false

    /// Two buttons, their gaps and the dot leave this much for a command.
    static func commandWidth(in width: CGFloat) -> CGFloat { width - 16 - 16 - PanelStyle.gap * 3 - 112 }

    var body: some View {
        let budget = PanelRowBudget(content: content)
        VStack(alignment: .leading, spacing: 0) {
            PanelCurrentTask(content: content, actions: actions, lang: lang)
            agents(budget)
            VStack(alignment: .leading, spacing: 0) {
                if content.queue.isEmpty {
                    tasks(budget)
                }
                PanelRestRows(
                    running: content.running, idle: content.idle,
                    isOpen: fold == .rest, isSelected: selection == .rest,
                    actions: actions, lang: lang, toggle: { toggle(.rest) }
                )
            }
            .padding(.top, 12)
            DayBand(blocks: content.blocks, day: content.day)
                .padding(.top, 16)
        }
        .frame(width: width, alignment: .leading)
    }

    @ViewBuilder
    private func agents(_ budget: PanelRowBudget) -> some View {
        if !content.waiting.isEmpty || !content.finished.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(content.waiting.prefix(showsAllWaiting ? content.waiting.count : budget.waiting)) { row in
                    PanelWaitingRow(
                        row: row,
                        isOpen: fold == .waiting(row.id), isSelected: selection == .waiting(row.id),
                        textWidth: Self.commandWidth(in: width),
                        actions: actions, lang: lang, toggle: { toggle(.waiting(row.id)) }
                    )
                }
                if budget.hiddenWaiting > 0, !showsAllWaiting {
                    Button { showsAllWaiting = true } label: {
                        PanelRow {
                            PanelDot(kind: .waiting)
                        } label: {
                            Text(lang.t("panel.moreWaiting", budget.hiddenWaiting))
                        } trailing: {
                            PanelChevron(isOpen: false)
                        }
                    }
                    .buttonStyle(.plain)
                }
                PanelFinishedRows(
                    rows: content.finished,
                    isOpen: fold == .finished, isSelected: selection == .finished,
                    actions: actions, lang: lang, toggle: { toggle(.finished) }
                )
            }
            .padding(.top, 12)
        }
    }

    @ViewBuilder
    private func tasks(_ budget: PanelRowBudget) -> some View {
        let isExpanded = fold == .moreTasks
        ForEach(content.upcoming.prefix(isExpanded ? content.upcoming.count : budget.tasks)) { task in
            PanelTaskRow(task: task, isSelected: selection == .task(task.id), actions: actions, lang: lang)
        }
        PanelAddRow(
            draft: $draft,
            hiddenTasks: isExpanded ? 0 : budget.hiddenTasks,
            isExpanded: isExpanded,
            actions: actions, lang: lang,
            toggleMore: { toggle(.moreTasks) }
        )
    }

    private func toggle(_ target: PanelFold) {
        fold = fold == target ? nil : target
    }
}

/// Rows the arrow keys can reach, top to bottom.
enum PanelTarget: Hashable {
    case start
    case waiting(String)
    case finished
    case task(UUID)
    case rest

    static func all(in content: PanelContent) -> [PanelTarget] {
        let budget = PanelRowBudget(content: content)
        var targets: [PanelTarget] = content.current == nil ? [] : [.start]
        targets += content.waiting.prefix(budget.waiting).map { .waiting($0.id) }
        if !content.finished.isEmpty { targets.append(.finished) }
        if content.queue.isEmpty { targets += content.upcoming.prefix(budget.tasks).map { .task($0.id) } }
        if !content.running.isEmpty || !content.idle.isEmpty { targets.append(.rest) }
        return targets
    }
}
