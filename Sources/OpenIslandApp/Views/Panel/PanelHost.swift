import AppKit
import SwiftUI
import OpenIslandCore

/// Connects the live model to the panel views and picks which one shows.
struct PanelHost: View {
    static let maxHeight: CGFloat = 560
    static let topPadding: CGFloat = 10
    private static let settleDelay: Duration = .milliseconds(350)

    var model: AppModel
    var sideInset: CGFloat
    var width: CGFloat
    @State private var fold: PanelFold?
    @State private var selection: PanelTarget?
    /// Lags the real blocks a little, so a finished block is seen dropping in.
    @State private var settledBlocks: [TaskBoard.DayBlock] = []
    @State private var keyMonitor: Any?

    private var contentWidth: CGFloat { max(0, width - sideInset * 2) }

    var body: some View {
        let content = liveContent
        ScrollView {
            screen(content)
                .padding(.horizontal, sideInset)
                .padding(.top, Self.topPadding)
                .padding(.bottom, 18)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PanelHeightKey.self, value: proxy.size.height)
                    }
                )
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.never)
        .frame(maxHeight: Self.maxHeight)
        .onPreferenceChange(PanelHeightKey.self) { height in
            if height > 0 { model.measuredPanelContentHeight = min(height, Self.maxHeight) }
        }
        .onAppear(perform: opened)
        .onDisappear(perform: stopKeys)
        .onChange(of: model.notchStatus) { _, status in
            if status == .opened { opened() } else { stopKeys() }
        }
        .task(id: model.taskBoard.dayBlocks) {
            guard settledBlocks != model.taskBoard.dayBlocks else { return }
            try? await Task.sleep(for: Self.settleDelay)
            guard !Task.isCancelled else { return }
            settledBlocks = model.taskBoard.dayBlocks
        }
    }

    private var liveContent: PanelContent {
        var content = model.panelContent
        content.blocks = settledBlocks
        return content
    }

    @ViewBuilder
    private func screen(_ content: PanelContent) -> some View {
        if model.isPanelNotification {
            notification(content)
        } else if model.isInFocusMode {
            PanelFocusRunning(
                task: model.focusTimer.task, phase: model.focusTimer.phase,
                actions: model.panelActions, lang: model.lang
            )
        } else if model.isPanelTimeUp {
            PanelTimeUp(
                task: model.focusTimer.task, content: content, actions: model.panelActions,
                lang: model.lang, width: contentWidth, fold: $fold
            )
        } else {
            NotchPanelView(
                content: content, actions: model.panelActions, lang: model.lang,
                width: contentWidth, fold: $fold, selection: selection
            )
        }
    }

    /// Only the row that asked, so an interruption stays one line tall.
    @ViewBuilder
    private func notification(_ content: PanelContent) -> some View {
        if let row = content.waiting.first(where: { $0.id == model.islandSurface.sessionID }) {
            VStack(alignment: .leading, spacing: 0) {
                PanelWaitingRow(
                    row: row, isOpen: fold == .waiting(row.id), isSelected: false,
                    textWidth: NotchPanelView.commandWidth(in: contentWidth),
                    actions: model.panelActions, lang: model.lang,
                    toggle: { fold = fold == .waiting(row.id) ? nil : .waiting(row.id) }
                )
            }
            .frame(width: contentWidth, alignment: .leading)
        }
    }

    // MARK: Keyboard

    private func opened() {
        fold = nil
        selection = model.panelOpenedFromKeyboard ? .start : nil
        settledBlocks = model.taskBoard.dayBlocks
        model.taskBoard.refresh()
        model.refreshSessionSources()
        startKeys()
    }

    private func startKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { handle(event) } ? nil : event
        }
    }

    private func stopKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// True when the panel used the key.
    private func handle(_ event: NSEvent) -> Bool {
        // Other windows of this app, and text being typed, keep their keys.
        guard model.notchStatus == .opened,
              event.window?.level == .statusBar,
              !(event.window?.firstResponder is NSText),
              let key = PanelKeyboard.Key(event) else {
            return false
        }
        let showsRows = !model.isPanelNotification && !model.isInFocusMode && !model.isPanelTimeUp
        guard showsRows || key == .escape else { return false }
        guard let effect = PanelKeyboard.effect(
            of: key, content: model.panelContent, selection: selection, fold: fold
        ) else {
            return false
        }
        apply(effect)
        return true
    }

    private func apply(_ effect: PanelKeyboard.Effect) {
        let actions = model.panelActions
        switch effect {
        case let .select(target): selection = target
        case let .toggle(target): fold = fold == target ? nil : target
        case .start: actions.start(nil)
        case let .enqueue(id): actions.enqueue(id)
        case let .openSession(id): actions.openSession(id)
        case let .answer(sessionID, option):
            guard case let .question(prompt)? = model.panelContent.waiting.first(where: { $0.id == sessionID })?.kind,
                  let item = prompt.panelItems.first else { return }
            actions.answer(sessionID, .single(option, to: item))
        case .closeFold: fold = nil
        case .closePanel: model.notchClose()
        }
    }
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
