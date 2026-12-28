import AppKit

/// What a key press does in the opened panel. Return never approves a
/// command: on an approval row it only unfolds the full text.
enum PanelKeyboard {
    enum Key: Equatable {
        case up, down, enter, escape
        case digit(Int)

        init?(_ event: NSEvent) {
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return nil }
            switch event.keyCode {
            case 126: self = .up
            case 125: self = .down
            case 36, 76: self = .enter
            case 53: self = .escape
            default:
                guard let digit = event.charactersIgnoringModifiers.flatMap(Int.init), digit > 0 else { return nil }
                self = .digit(digit)
            }
        }
    }

    enum Effect: Equatable {
        case select(PanelTarget)
        case toggle(PanelFold)
        case start
        case enqueue(UUID)
        case openSession(String)
        case answer(sessionID: String, option: String)
        case closeFold
        case closePanel
    }

    static func effect(
        of key: Key, content: PanelContent, selection: PanelTarget?, fold: PanelFold?
    ) -> Effect? {
        switch key {
        case .up: move(by: -1, content: content, selection: selection)
        case .down: move(by: 1, content: content, selection: selection)
        case .enter: selection.flatMap { activate($0, content: content) }
        case .escape: fold == nil ? .closePanel : .closeFold
        case let .digit(number): answer(number, content: content, selection: selection, fold: fold)
        }
    }

    private static func move(by step: Int, content: PanelContent, selection: PanelTarget?) -> Effect? {
        let targets = PanelTarget.all(in: content)
        guard let first = targets.first else { return nil }
        guard let selection, let index = targets.firstIndex(of: selection) else { return .select(first) }
        return .select(targets[min(max(index + step, 0), targets.count - 1)])
    }

    private static func activate(_ target: PanelTarget, content: PanelContent) -> Effect? {
        switch target {
        case .start:
            return content.current == nil ? nil : .start
        case .finished:
            return .toggle(.finished)
        case .rest:
            return .toggle(.rest)
        case let .task(id):
            return .enqueue(id)
        case let .waiting(id):
            guard let row = content.waiting.first(where: { $0.id == id }) else { return nil }
            return row.kind == .reply ? .openSession(id) : .toggle(.waiting(id))
        }
    }

    /// Digits pick an answer only while that question's one-tap options are in view.
    private static func answer(
        _ number: Int, content: PanelContent, selection: PanelTarget?, fold: PanelFold?
    ) -> Effect? {
        guard case let .waiting(id)? = selection, fold != .waiting(id),
              case let .question(prompt)? = content.waiting.first(where: { $0.id == id })?.kind,
              let options = prompt.panelInlineOptions, options.indices.contains(number - 1) else {
            return nil
        }
        return .answer(sessionID: id, option: options[number - 1])
    }
}
