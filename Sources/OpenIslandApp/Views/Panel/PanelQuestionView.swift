import SwiftUI
import OpenIslandCore

/// Answers a multiple-choice question in place, one option per line. One
/// single-choice question sends on click; anything else gets "Submit".
struct PanelQuestionView: View {
    var prompt: QuestionPrompt
    var lang: LanguageManager
    var onAnswer: (QuestionPromptResponse) -> Void

    @State private var picked: [String: Set<String>] = [:]
    @State private var typed = ""
    @State private var typedOptions: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.question) { item in
                if items.count > 1 || item.question != prompt.title {
                    Text(item.question)
                        .font(PanelStyle.text)
                        .foregroundStyle(PanelStyle.ink)
                        .lineLimit(2)
                        .padding(.vertical, 6)
                        .padding(.leading, PanelStyle.markWidth + PanelStyle.gap)
                }
                ForEach(Array(item.options.enumerated()), id: \.element.id) { index, option in
                    optionRow(option, number: index + 1, item: item)
                }
            }
            if !hasFreeformOption {
                writeRow
            }
            if !sendsOnClick, !items.isEmpty {
                HStack {
                    Spacer()
                    Button(lang.t("panel.submit"), action: submit)
                        .buttonStyle(PanelButtonStyle(isPrimary: true))
                        .disabled(!isComplete)
                        .opacity(isComplete ? 1 : 0.4)
                }
                .frame(height: PanelStyle.rowHeight + 4)
            }
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func optionRow(_ option: QuestionOption, number: Int, item: QuestionPromptItem) -> some View {
        let isPicked = picked[item.question]?.contains(option.label) == true
        Button { pick(option, in: item) } label: {
            PanelRow(isSelected: isPicked) {
                if isPicked {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                } else {
                    Text(verbatim: "\(number)").foregroundStyle(PanelStyle.dim)
                }
            } label: {
                HStack(spacing: PanelStyle.gap) {
                    Text(option.label).layoutPriority(1)
                    Text(option.description).foregroundStyle(PanelStyle.dim)
                }
            } trailing: {
                EmptyView()
            }
        }
        .buttonStyle(.plain)
        .help(option.description.isEmpty ? option.label : "\(option.label): \(option.description)")

        if option.allowsFreeform, isPicked {
            field(
                text: Binding(
                    get: { typedOptions[key(item, option)] ?? "" },
                    set: { typedOptions[key(item, option)] = $0 }
                ),
                onSubmit: { if isComplete { submit() } }
            )
        }
    }

    private var writeRow: some View {
        field(text: $typed) {
            let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            onAnswer(QuestionPromptResponse(answer: text))
        }
    }

    private func field(text: Binding<String>, onSubmit: @escaping () -> Void) -> some View {
        PanelRow {
            Image(systemName: "pencil").font(.system(size: 11)).foregroundStyle(PanelStyle.dim)
        } label: {
            ReplyTextField(placeholder: lang.t("panel.write"), text: text, onSubmit: onSubmit)
                .frame(height: 20)
        } trailing: {
            EmptyView()
        }
    }

    // MARK: Answers

    private var items: [QuestionPromptItem] { prompt.panelItems }
    private var hasFreeformOption: Bool { items.contains { $0.options.contains(where: \.allowsFreeform) } }
    private var sendsOnClick: Bool { items.count == 1 && items[0].multiSelect == false && !hasFreeformOption }

    private func key(_ item: QuestionPromptItem, _ option: QuestionOption) -> String {
        "\(item.question)|\(option.label)"
    }

    private func pick(_ option: QuestionOption, in item: QuestionPromptItem) {
        if sendsOnClick {
            onAnswer(.single(option.label, to: item))
            return
        }
        var labels = picked[item.question] ?? []
        if labels.contains(option.label) {
            labels.remove(option.label)
        } else if item.multiSelect {
            labels.insert(option.label)
        } else {
            labels = [option.label]
        }
        picked[item.question] = labels
    }

    private func values(for item: QuestionPromptItem) -> [String] {
        let labels = picked[item.question] ?? []
        return item.options.filter { labels.contains($0.label) }.map { option in
            guard option.allowsFreeform else { return option.label }
            return (typedOptions[key(item, option)] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var isComplete: Bool {
        items.allSatisfy { item in
            let answers = values(for: item)
            return !answers.isEmpty && !answers.contains("")
        }
    }

    private func submit() {
        let answers = Dictionary(
            items.map { ($0.question, values(for: $0).joined(separator: ", ")) },
            uniquingKeysWith: { first, _ in first }
        )
        onAnswer(QuestionPromptResponse(rawAnswer: items.count == 1 ? answers.values.first : nil, answers: answers))
    }
}

extension QuestionPrompt {
    /// Structured questions, or the plain title and options as one question.
    var panelItems: [QuestionPromptItem] {
        if !questions.isEmpty { return questions }
        guard !options.isEmpty else { return [] }
        return [QuestionPromptItem(question: title, header: "", options: options.map { QuestionOption(label: $0) })]
    }

    /// The question text for the row; a lone question beats a generic title.
    var panelTitle: String {
        guard questions.count == 1 else { return title }
        return questions[0].question
    }

    /// Two or three short answers without explanations fit in the row itself.
    var panelInlineOptions: [String]? {
        guard panelItems.count == 1, let item = panelItems.first, !item.multiSelect,
              (2...3).contains(item.options.count),
              item.options.allSatisfy({ $0.description.isEmpty && !$0.allowsFreeform && $0.label.count <= 6 }) else {
            return nil
        }
        return item.options.map(\.label)
    }
}

extension QuestionPromptResponse {
    static func single(_ label: String, to item: QuestionPromptItem) -> QuestionPromptResponse {
        QuestionPromptResponse(rawAnswer: label, answers: [item.question: label])
    }
}
