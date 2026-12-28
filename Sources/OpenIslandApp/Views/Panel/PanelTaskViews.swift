import SwiftUI

/// Top of the resting panel: the one thing to do now, or the picked queue.
struct PanelCurrentTask: View {
    var content: PanelContent
    var actions: PanelActions
    var lang: LanguageManager

    var body: some View {
        if let current = content.current {
            HStack(spacing: PanelStyle.gap) {
                title(content.queue.isEmpty ? current.title : lang.t("panel.queue", content.queue.count + 1))
                if content.queue.isEmpty {
                    Button(lang.t("panel.finish"), action: actions.finishCurrent)
                        .buttonStyle(PanelButtonStyle())
                } else {
                    Button(lang.t("panel.cancel"), action: actions.clearQueue)
                        .buttonStyle(PanelButtonStyle())
                }
                Button(lang.t("panel.start", current.minutes)) { actions.start(nil) }
                    .buttonStyle(PanelButtonStyle(isPrimary: true))
                    .contextMenu {
                        ForEach([10, 15, 25, 45, 60], id: \.self) { minutes in
                            Button(lang.t("panel.start", minutes)) { actions.start(minutes) }
                        }
                    }
            }
            .frame(height: PanelStyle.rowHeight)

            if !content.queue.isEmpty {
                ForEach(Array(([current] + content.queue).enumerated()), id: \.element.id) { index, task in
                    PanelRow {
                        Text(verbatim: "\(index + 1)").foregroundStyle(PanelStyle.dim)
                    } label: {
                        Text(task.title)
                    } trailing: {
                        PanelMinutes(minutes: task.minutes, lang: lang)
                    }
                }
            }
        } else {
            title(lang.t("panel.today.done"))
                .frame(height: PanelStyle.rowHeight)
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(PanelStyle.title)
            .foregroundStyle(PanelStyle.ink)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(text)
    }
}

struct PanelMinutes: View {
    var minutes: Int
    var lang: LanguageManager

    var body: some View {
        Text(lang.t("panel.minutes", minutes))
            .foregroundStyle(PanelStyle.dim)
            .fixedSize()
    }
}

/// Circle completes the task; "+" (on hover) queues it.
struct PanelTaskRow: View {
    var task: PanelContent.TaskRow
    var isSelected: Bool
    var actions: PanelActions
    var lang: LanguageManager

    var body: some View {
        PanelRow(isSelected: isSelected) {
            CompleteCircle(label: lang.t("panel.complete", task.title)) { actions.complete(task.id) }
        } label: {
            Text(task.title).help(task.title)
        } trailing: {
            PanelMinutes(minutes: task.minutes, lang: lang)
            EnqueueButton(label: lang.t("panel.enqueue", task.title)) { actions.enqueue(task.id) }
        }
    }
}

private struct CompleteCircle: View {
    var label: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(isHovered ? PanelStyle.ink : .clear)
                .overlay(Circle().strokeBorder(isHovered ? PanelStyle.ink : PanelStyle.quiet, lineWidth: 1))
                .frame(width: 16, height: 16)
                .contentShape(Circle().inset(by: -6))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityLabel(label)
    }
}

private struct EnqueueButton: View {
    var label: String
    var action: () -> Void
    @Environment(\.isPanelRowHovered) private var isRowHovered

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PanelStyle.ink)
                .frame(width: 20, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isRowHovered ? 1 : 0)
        .accessibilityLabel(label)
    }
}

/// "Add a task" field; the number of folded tasks sits at its right end.
struct PanelAddRow: View {
    @Binding var draft: String
    var hiddenTasks: Int
    var isExpanded: Bool
    var actions: PanelActions
    var lang: LanguageManager
    var toggleMore: () -> Void

    var body: some View {
        PanelRow {
            Color.clear
        } label: {
            ReplyTextField(placeholder: lang.t("panel.add"), text: $draft, onSubmit: submit)
                .frame(height: 20)
        } trailing: {
            if hiddenTasks > 0 || isExpanded {
                Button(action: toggleMore) {
                    HStack(spacing: 6) {
                        if hiddenTasks > 0 {
                            Text(lang.t("panel.moreTasks", hiddenTasks)).fixedSize()
                        }
                        PanelChevron(isOpen: isExpanded)
                    }
                    .foregroundStyle(PanelStyle.dim)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func submit() {
        let title = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        draft = ""
        actions.addTask(title)
    }
}
