import AppKit
import SwiftUI
import OpenIslandCore

/// One agent waiting for the user: approve, answer, or go reply.
struct PanelWaitingRow: View {
    var row: PanelContent.WaitingRow
    var isOpen: Bool
    var isSelected: Bool
    /// Width of the text column when two buttons sit at the right.
    var textWidth: CGFloat
    var actions: PanelActions
    var lang: LanguageManager
    var toggle: () -> Void

    var body: some View {
        switch row.kind {
        case let .approval(command, toolName, isWhole, inTerminal):
            // Without the whole text there is nothing to approve from here.
            approval(command: command, toolName: toolName, inTerminal: inTerminal || !isWhole)
        case let .question(prompt):
            question(prompt)
        case .reply:
            PanelRow(isSelected: isSelected) {
                PanelDot(kind: .waiting)
            } label: {
                Text(lang.t("panel.replies", row.name))
            } trailing: {
                openButton
            }
            .contextMenu {
                Button(lang.t("panel.seen")) { actions.dismissReply(row.id) }
            }
        }
    }

    private var openButton: some View {
        Button(lang.t("panel.open")) { actions.openSession(row.id) }
            .buttonStyle(PanelButtonStyle())
    }

    // MARK: Approval

    @ViewBuilder
    private func approval(command: String, toolName: String?, inTerminal: Bool) -> some View {
        let lead = lang.t("panel.runs", row.name)
        let fits = PanelCommandFit.fits(lead: lead, command: command, width: textWidth)
        PanelRow(isSelected: isSelected) {
            PanelDot(kind: .waiting)
        } label: {
            Button(action: toggle) {
                (Text(lead + " ") + Text(PanelCommandFit.singleLine(command)).font(PanelStyle.mono))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } trailing: {
            if inTerminal {
                openButton
            } else if isOpen {
                PanelChevron(isOpen: true)
            } else {
                denyButton
                if fits {
                    allowButton
                } else {
                    Button(lang.t("panel.review"), action: toggle).buttonStyle(PanelButtonStyle())
                }
            }
        }
        if isOpen {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    Text(command)
                        .font(PanelStyle.mono)
                        .foregroundStyle(PanelStyle.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
                if !inTerminal {
                    HStack(spacing: PanelStyle.gap) {
                        Spacer(minLength: 0)
                        denyButton
                        if let toolName {
                            Button(lang.t("panel.always", toolName)) {
                                actions.approve(row.id, .alwaysAllow(toolName: toolName))
                            }
                            .buttonStyle(PanelButtonStyle())
                        }
                        allowButton
                    }
                }
            }
            .padding(.leading, PanelStyle.markWidth + PanelStyle.gap)
            .padding(.vertical, 6)
        }
    }

    private var denyButton: some View {
        Button(lang.t("panel.deny")) { actions.approve(row.id, .deny) }
            .buttonStyle(PanelButtonStyle())
    }

    private var allowButton: some View {
        Button(lang.t("panel.allow")) { actions.approve(row.id, .allowOnce) }
            .buttonStyle(PanelButtonStyle())
    }

    // MARK: Question

    @ViewBuilder
    private func question(_ prompt: QuestionPrompt) -> some View {
        let text = lang.t("panel.asks", row.name, prompt.panelTitle)
        if let options = prompt.panelInlineOptions, let item = prompt.panelItems.first, !isOpen {
            PanelRow(isSelected: isSelected) {
                PanelDot(kind: .waiting)
            } label: {
                Text(text).help(text)
            } trailing: {
                ForEach(options, id: \.self) { option in
                    Button(option) { actions.answer(row.id, .single(option, to: item)) }
                        .buttonStyle(PanelButtonStyle())
                }
                Button(action: toggle) {
                    Image(systemName: "pencil").font(.system(size: 12)).foregroundStyle(PanelStyle.dim)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lang.t("panel.write"))
            }
        } else {
            Button(action: toggle) {
                PanelRow(isSelected: isSelected) {
                    PanelDot(kind: .waiting)
                } label: {
                    Text(text).help(text)
                } trailing: {
                    PanelChevron(isOpen: isOpen)
                }
            }
            .buttonStyle(.plain)
            if isOpen {
                PanelQuestionView(prompt: prompt, lang: lang) { actions.answer(row.id, $0) }
            }
        }
    }
}

extension ApprovalAction {
    static func alwaysAllow(toolName: String) -> ApprovalAction {
        .allowWithUpdates([
            .addRules(destination: .session, rules: [ClaudePermissionRuleValue(toolName: toolName)], behavior: .allow),
        ])
    }
}

/// "Allow" only shows beside a command the user can read in full.
enum PanelCommandFit {
    static func singleLine(_ command: String) -> String {
        command.split(whereSeparator: \.isNewline).joined(separator: " ⏎ ")
    }

    static func fits(lead: String, command: String, width: CGFloat) -> Bool {
        guard !command.contains(where: \.isNewline) else { return false }
        let leadWidth = ((lead + " ") as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let commandWidth = (command as NSString).size(withAttributes: [.font: mono]).width
        return ceil(leadWidth + commandWidth) <= width
    }
}

/// "2 finished" and what each one produced; a single one shows directly.
struct PanelFinishedRows: View {
    var rows: [PanelContent.SessionRow]
    var isOpen: Bool
    var isSelected: Bool
    var actions: PanelActions
    var lang: LanguageManager
    var toggle: () -> Void

    var body: some View {
        if rows.count == 1, let row = rows.first {
            result(row) { PanelDot(kind: .finished) }
        } else if !rows.isEmpty {
            Button(action: toggle) {
                PanelRow(isSelected: isSelected) {
                    PanelDot(kind: .finished)
                } label: {
                    Text(lang.t("panel.finished", rows.count))
                } trailing: {
                    PanelChevron(isOpen: isOpen)
                }
            }
            .buttonStyle(.plain)
            .overlay(alignment: .trailing) {
                if isOpen {
                    Button(lang.t("panel.seen"), action: actions.markFinishedSeen)
                        .buttonStyle(PanelButtonStyle())
                        .padding(.trailing, 26)
                }
            }
            if isOpen {
                ForEach(rows) { row in result(row) { Color.clear } }
            }
        }
    }

    private func result(_ row: PanelContent.SessionRow, @ViewBuilder mark: () -> some View) -> some View {
        PanelRow(mark: mark) {
            HStack(spacing: PanelStyle.gap) {
                Text(row.name).layoutPriority(1)
                Text(row.detail).foregroundStyle(PanelStyle.dim)
            }
            .help(row.detail)
        } trailing: {
            Button(lang.t("panel.open")) { actions.openSession(row.id) }
                .buttonStyle(PanelButtonStyle())
        }
    }
}

/// "1 running, 4 idle"; names, source and age only once opened.
struct PanelRestRows: View {
    var running: [PanelContent.SessionRow]
    var idle: [PanelContent.SessionRow]
    var isOpen: Bool
    var isSelected: Bool
    var actions: PanelActions
    var lang: LanguageManager
    var toggle: () -> Void

    var body: some View {
        if !running.isEmpty || !idle.isEmpty {
            Button(action: toggle) {
                PanelRow(isSelected: isSelected) {
                    PanelDot(kind: .quiet)
                } label: {
                    Text(summary).foregroundStyle(PanelStyle.dim)
                } trailing: {
                    PanelChevron(isOpen: isOpen)
                }
            }
            .buttonStyle(.plain)
            if isOpen {
                ForEach(running) { sessionRow($0, isRunning: true) }
                ForEach(idle) { sessionRow($0, isRunning: false) }
            }
        }
    }

    private var summary: String {
        [("panel.running", running.count), ("panel.idle", idle.count)]
            .filter { $0.1 > 0 }
            .map { lang.t($0.0, $0.1) }
            .joined(separator: lang.t("panel.join"))
    }

    private func sessionRow(_ row: PanelContent.SessionRow, isRunning: Bool) -> some View {
        Button { actions.openSession(row.id) } label: {
            PanelRow {
                Color.clear
            } label: {
                HStack(spacing: PanelStyle.gap) {
                    Text(row.name).layoutPriority(1)
                    Text(row.detail).foregroundStyle(PanelStyle.dim)
                }
                .foregroundStyle(isRunning ? PanelStyle.ink : PanelStyle.dim)
            } trailing: {
                Text(row.origin).foregroundStyle(PanelStyle.dim).fixedSize()
            }
        }
        .buttonStyle(.plain)
    }
}
