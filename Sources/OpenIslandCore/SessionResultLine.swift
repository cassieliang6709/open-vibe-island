import Foundation

/// Cuts an agent's final reply down to the one line the notch shows.
public enum SessionResultLine {
    /// Plain text without Markdown or line breaks; nil when nothing is worth showing.
    ///
    /// Agents nearly always open with the result, so the first real sentence
    /// wins. Only when it is a plan ("I'll start with…") does the first
    /// later sentence that states a result replace it. Never truncates:
    /// width is the view's job.
    public static func make(from reply: String) -> String? {
        let blocks = MarkdownPlainText.blocks(from: String(reply.prefix(maximumLength)))
        let sentences = blocks
            .filter { $0.kind == .text }
            .flatMap { SentenceSplitter.sentences(in: $0.text) }
            .prefix(maximumSentences)
            .compactMap(Candidate.init(sentence:))

        if let sentence = bestSentence(in: sentences) {
            return sentence.text
        }
        return blocks
            .filter { $0.kind == .heading }
            .compactMap { Candidate(sentence: $0.text)?.text }
            .first
    }

    /// Results sit near the top; reading further only costs time.
    private static let maximumSentences = 12
    private static let maximumLength = 6_000

    private static func bestSentence(in sentences: [Candidate]) -> Candidate? {
        guard let first = sentences.first(where: { $0.role != .filler }) else {
            return sentences.first
        }
        guard first.role == .preamble else { return first }
        return sentences.first { $0.role == .result } ?? first
    }
}

/// One sentence of a reply, cleaned up and classified.
private struct Candidate {
    enum Role {
        /// "Here is what changed:" or a bare "Done.": only stands in for
        /// real content when there is nothing else.
        case filler
        /// Plans, conditions and "I looked at…" narration.
        case preamble
        case result
        case statement
    }

    var text: String
    var role: Role

    init?(sentence: String) {
        let withoutGreeting = sentence
            .replacing(Self.leadingSymbols, with: "")
            .replacing(Self.acknowledgementPrefix, with: "")
        let unlabelled = withoutGreeting.replacing(Self.resultLabel, with: "")
        let hasResultLabel = unlabelled != withoutGreeting && !unlabelled.isEmpty
        let body = hasResultLabel ? unlabelled : withoutGreeting

        text = body.trimmingCharacters(in: Self.trailingPunctuation)
        guard text.contains(where: { $0.isLetter || $0.isNumber }),
              !text.trimmingCharacters(in: Self.exclamationMarks).contains(Self.emptyTalk) else {
            return nil
        }
        role = hasResultLabel ? .result : Self.role(of: body, text: text)
    }

    private static func role(of body: String, text: String) -> Role {
        if body.hasSuffix(":") || body.hasSuffix("：") || text.trimmingCharacters(in: exclamationMarks).contains(bareDone) {
            return .filler
        }
        if text.contains(preamble) {
            return .preamble
        }
        let isQuestion = body.hasSuffix("?") || body.hasSuffix("？")
        if !isQuestion, text.contains(chineseResult) || text.contains(englishResult) {
            return .result
        }
        return .statement
    }
}

private extension Candidate {
    static let trailingPunctuation = CharacterSet(charactersIn: " 。.；;:：,，")

    static let exclamationMarks = CharacterSet(charactersIn: "!！~～ ")

    static let leadingSymbols = Pattern(#"^[^\p{L}\p{N}"'“‘「『《(（/~.$@-]+|^\d{1,3}[.)、]\s+"#)

    static let acknowledgementPrefix = Pattern(
        #"^(好的|好|收到|明白了?|没问题|当然|可以|搞定了?|sure|certainly|of course|absolutely|great|perfect|got it|okay|ok|done|all set|you're (absolutely )?right|good (question|catch|point))\s*[,，!！—-]+\s*"#
    )

    static let resultLabel = Pattern(
        #"^(结论|结果|总结|小结|一句话(总结|结论)?|状态|tl;?dr|summary|result|results|outcome|status|bottom line|conclusion)\s*[:：]\s*"#
    )

    /// Whole sentences that say nothing about the work.
    static let emptyTalk = Pattern(
        #"^((你好|您好|嗨|早上好|晚上好|hi|hello|hey)([\s,，]?[^\s,，]{0,12})?|好的?|好了|收到|明白了?|没问题|当然(可以)?|可以|谢谢.{0,6}|辛苦了|sure( thing)?|certainly|of course|absolutely|great( question| idea| catch)?|good (question|catch|point)|perfect|got it|understood|okay|ok|thanks.{0,20}|thank you.{0,20}|no problem|you're (absolutely )?right|no response requested|no_reply|let me know if .*|希望(这)?(能)?(对你)?有(所)?帮助.*|有(任何)?(问题|需要).{0,6}(随时)?(告诉|找|问)我.*|(i )?hope (this|that) helps)$"#
    )

    static let bareDone = Pattern(#"^(all )?(done|set|finished|complete)$|^(都|全部)?(搞定|完成|做完|改好|弄好)了?$"#)

    static let preamble = Pattern(
        #"^(我(先|来|会|将|现在|准备|打算|看了|查了|读了|检查了)|接下来|下一步|首先|如果|要是|等你?|让我|i'll |i will |i'm going to |let me |next[, ]|now i|first[, ]|if |once |when |to |i('ve| have)? (looked|checked|read|reviewed|went|searched) )"#
    )

    static let chineseResult = Pattern(
        #"已(经|完成|修|改|加|删|提交|合并|推送|更新|写|做|跑|停|恢复|部署|发布|生成|导出)|完成了?|(修|改|做|写|加|装|跑|弄|搞|画|查|测|删|整理|配置|更新|替换|拆|接)(好|完|通|清楚|掉|出来)了?|修复了|(新增|删除|更新|修改|添加|移除|替换|重写|生成|提交|合并|部署|发布|升级)了|通过|失败|成功|找到了|发现|原因(是|在于|找到)|根因|问题出在|结论|没有(问题|发现|找到|变化|改动|冲突)|无法|不能|没法|报错|不存在|卡在|正常(运行|工作)|可以用了|不需要"#
    )

    static let englishResult = Pattern(
        #"\b(fixed|added|removed|deleted|updated|created|implemented|completed?|finished|done|passed|pass|passes|passing|failed|fails|failing|succeeded|merged|committed|pushed|deployed|released|published|installed|built|wrote|written|rewrote|refactored|renamed|replaced|moved|migrated|reverted|resolved|verified|confirmed|found|identified|works|working|ready|in place|root cause|caused by|because|no (issues|errors|changes|conflicts|failures)|can't|cannot|couldn't|unable to|blocked|is now|are now|now (uses|supports|returns|shows|runs|works))\b"#
    )
}

/// A case-insensitive regular expression, compiled once.
private struct Pattern: Sendable {
    let regex: NSRegularExpression

    init(_ source: String) {
        // Patterns are literals in this file; a typo should fail loudly in tests.
        regex = try! NSRegularExpression(pattern: source, options: [.caseInsensitive])
    }
}

private extension String {
    func contains(_ pattern: Pattern) -> Bool {
        pattern.regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)) != nil
    }

    func replacing(_ pattern: Pattern, with template: String) -> String {
        pattern.regex.stringByReplacingMatches(
            in: self,
            range: NSRange(startIndex..., in: self),
            withTemplate: template
        )
    }
}
