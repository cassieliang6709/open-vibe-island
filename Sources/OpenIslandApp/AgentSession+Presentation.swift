import Foundation
import OpenIslandCore

enum SpotlightActivityTone {
    case live
    case idle
    case ready
    case attention
}

enum IslandSessionPresence: Equatable {
    case running
    case active
    case inactive
}

extension AgentSession {
    private static let collapsedDetailAgeThreshold: TimeInterval = 20 * 60
    private static let islandActivityThreshold: TimeInterval = 20 * 60
    static let staleCompletedDisplayThreshold: TimeInterval = 5 * 60

    /// Whether this session represents a subagent (worktree agent) that should
    /// not appear as a separate entry in the session list.  The parent session
    /// already tracks subagents via `claudeMetadata.activeSubagents`.
    ///
    /// Note: `claudeMetadata.agentID` is NOT a reliable signal here because
    /// SubagentStart hooks set `agent_id` on the *parent* session's metadata.
    var isSubagentSession: Bool {
        if let path = claudeMetadata?.transcriptPath, path.contains("/subagents/") {
            return true
        }
        return false
    }

    var islandActivityDate: Date {
        updatedAt
    }

    var spotlightPrimaryText: String {
        if let request = permissionRequest {
            return request.summary
        }

        if let prompt = questionPrompt {
            return prompt.title
        }

        if let assistantMessage = lastAssistantMessageText?.trimmedForSurface,
           !assistantMessage.isEmpty {
            return assistantMessage
        }

        return summary
    }

    var spotlightSecondaryText: String? {
        if let request = permissionRequest {
            return request.affectedPath.isEmpty ? nil : request.affectedPath
        }

        if let currentTool = displayCurrentToolName {
            return phase == .completed
                ? summary
                : "Running \(currentTool)"
        }

        let normalizedPrimary = spotlightPrimaryText.trimmedForSurface
        let normalizedSummary = summary.trimmedForSurface
        guard normalizedSummary != normalizedPrimary else {
            return nil
        }

        return summary
    }

    var spotlightCurrentToolLabel: String? {
        displayCurrentToolName
    }

    var spotlightTrackingLabel: String? {
        guard let transcriptPath = trackingTranscriptPath?.trimmedForSurface,
              !transcriptPath.isEmpty else {
            return nil
        }

        return URL(fileURLWithPath: transcriptPath).lastPathComponent
    }

    var spotlightStatusLabel: String {
        switch phase {
        case .running:
            if let currentTool = spotlightCurrentToolLabel {
                return "Live · \(currentTool)"
            }
            return "Live"
        case .waitingForApproval:
            return "Approval"
        case .waitingForAnswer:
            return "Question"
        case .completed:
            return jumpTarget != nil ? "Idle" : "Completed"
        }
    }

    var spotlightTerminalLabel: String? {
        guard let jumpTarget else {
            return nil
        }

        return "\(jumpTarget.terminalApp) · \(jumpTarget.workspaceName)"
    }

    /// Host app shown next to the agent badge. Hidden when the host is the
    /// agent's own desktop app (Claude in Claude.app), which the agent badge
    /// already says via `isHostedInOwnDesktopApp`.
    var spotlightTerminalBadge: String? {
        guard let host = hostAppDisplayName, !isHostedInOwnDesktopApp else {
            return nil
        }
        return host
    }

    var isHostedInOwnDesktopApp: Bool {
        guard let host = hostAppDisplayName?.lowercased() else { return false }
        let agentNames = [tool.displayName, tool.shortName]
            .map { $0.lowercased() }
            + (tool == .claudeCode ? ["claude"] : [])
        return agentNames.contains { $0 == host || $0.hasPrefix(host + " ") }
    }

    private var hostAppDisplayName: String? {
        guard var name = jumpTarget?.terminalApp.trimmedForSurface, !name.isEmpty,
              name != "Unknown" else {
            return nil
        }
        if name.lowercased().hasSuffix(".app") {
            name = String(name.dropLast(4))
        }
        return name
    }

    var spotlightWorkspaceName: String {
        if let workspaceName = jumpTarget?.workspaceName.trimmedForSurface,
           !workspaceName.isEmpty {
            // Cover already-persisted titles that still contain `\xHH` dumps.
            return HexEscapedUTF8.decodeIfNeeded(workspaceName)
        }

        let trimmedTitle = title.trimmedForSurface
        let pieces = trimmedTitle.split(separator: "·", maxSplits: 1).map {
            String($0).trimmedForSurface
        }
        if pieces.count == 2, !pieces[1].isEmpty {
            return HexEscapedUTF8.decodeIfNeeded(pieces[1])
        }

        return HexEscapedUTF8.decodeIfNeeded(trimmedTitle)
    }

    var spotlightWorktreeBranch: String? {
        // This is a SwiftUI computed property read on every layout
        // pass. It MUST stay free of filesystem IO. Calling
        // `WorkspaceNameResolver.gitBranch` here previously walked
        // parent directories every layout, which combined with
        // SwiftUI's measure/layout convergence cycle pinned the
        // process at 99 % CPU during session-list rendering even
        // with the resolver result cached.
        //
        // Read order: hook-supplied metadata wins (already resolved
        // by `BridgeServer` from the hook payload), then the pure
        // string-based worktree-path detector (no IO). Other
        // sessions surface the workspace name without a branch
        // suffix; for branch info on arbitrary `cwd` values to
        // come back, it has to be resolved when the session is
        // created or updated, not from the view body.
        if let branch = claudeMetadata?.worktreeBranch?.trimmedForSurface,
           !branch.isEmpty {
            return branch
        }

        guard let workingDirectory = jumpTarget?.workingDirectory?.trimmedForSurface,
              !workingDirectory.isEmpty else {
            return nil
        }

        return WorkspaceNameResolver.worktreeBranch(for: workingDirectory)
    }

    var spotlightSubagentLabel: String? {
        guard let subagents = claudeMetadata?.activeSubagents, !subagents.isEmpty else {
            return nil
        }
        return "Subagents (\(subagents.count))"
    }

    var spotlightHeadlineText: String {
        let workspaceName = spotlightWorkspaceName
        var headline = workspaceName

        if let branch = spotlightWorktreeBranch {
            headline += " (\(branch))"
        }

        guard let prompt = spotlightHeadlinePromptText else {
            return headline
        }

        guard workspaceName != "/" else {
            return prompt
        }

        return "\(headline) · \(prompt)"
    }

    var spotlightHeadlinePromptText: String? {
        // Headline shows the initial prompt (session topic), not the latest.
        // The latest prompt is shown separately in the "You:" line.
        initialPromptText ?? latestPromptText
    }

    var spotlightPromptText: String? {
        latestPromptText
    }

    var spotlightPromptLineText: String? {
        guard spotlightShowsDetailLines,
              let prompt = spotlightPromptText else {
            return nil
        }

        return "You: \(prompt)"
    }

    var completionReplyRecipientName: String {
        switch tool {
        case .claudeCode:
            return "Claude"
        case .codex:
            return "Codex"
        case .geminiCLI:
            return "Gemini"
        case .openCode:
            return "OpenCode"
        case .qoder:
            return "Qoder"
        case .qwenCode:
            return "Qwen Code"
        case .factory:
            return "Factory"
        case .codebuddy:
            return "CodeBuddy"
        case .cursor:
            return "Cursor"
        case .kimiCLI:
            return "Kimi"
        case .grokBuild:
            return "Grok"
        case .pi:
            return "Pi"
        case .ohMyPi:
            return "Oh My Pi"
        case .zcode:
            return "ZCode"
        case .hermes:
            return "Hermes"
        }
    }

    var notificationHeaderPromptLineText: String? {
        guard phase != .completed else {
            return nil
        }

        return spotlightPromptLineText
    }

    var spotlightActivityLineText: String? {
        guard spotlightShowsDetailLines else {
            return nil
        }

        if let request = permissionRequest?.summary.trimmedForSurface,
           !request.isEmpty {
            return request
        }

        if let prompt = questionPrompt?.title.trimmedForSurface,
           !prompt.isEmpty {
            return prompt
        }

        switch phase {
        case .running:
            if let activity = spotlightRunningActivityText {
                return activity
            }
            return spotlightPromptLineText == nil ? "Running" : "Thinking"
        case .waitingForApproval:
            return permissionRequest?.summary.trimmedForSurface ?? "Approval needed"
        case .waitingForAnswer:
            return questionPrompt?.title.trimmedForSurface ?? "Answer needed"
        case .completed:
            if let assistantMessage = lastAssistantMessageText?.trimmedForSurface,
               !assistantMessage.isEmpty {
                return assistantMessage
            }

            return jumpTarget != nil ? "Ready" : "Completed"
        }
    }

    var spotlightActivityTone: SpotlightActivityTone {
        if phase.requiresAttention {
            return .attention
        }

        switch phase {
        case .running:
            return .live
        case .completed:
            if lastAssistantMessageText?.trimmedForSurface.isEmpty == false {
                return .idle
            }
            return .ready
        case .waitingForApproval, .waitingForAnswer:
            return .attention
        }
    }

    var spotlightShowsDetailLines: Bool {
        spotlightShowsDetailLines(at: .now)
    }

    func spotlightShowsDetailLines(at referenceDate: Date) -> Bool {
        if phase == .running || phase.requiresAttention {
            return true
        }

        if referenceDate.timeIntervalSince(islandActivityDate) >= Self.collapsedDetailAgeThreshold {
            return false
        }

        return spotlightPromptText != nil || lastAssistantMessageText?.trimmedForSurface.isEmpty == false
    }

    var spotlightAgeBadge: String {
        let age = max(0, Int(Date.now.timeIntervalSince(islandActivityDate)))

        if age < 60 {
            return "<1m"
        }

        if age < 3_600 {
            return "\(max(1, age / 60))m"
        }

        if age < 86_400 {
            return "\(max(1, age / 3_600))h"
        }

        return "\(max(1, age / 86_400))d"
    }

    func islandPresence(at referenceDate: Date) -> IslandSessionPresence {
        if phase == .running {
            return .running
        }

        if phase.requiresAttention {
            return .active
        }

        if referenceDate.timeIntervalSince(islandActivityDate) <= Self.islandActivityThreshold {
            return .active
        }

        return .inactive
    }

    /// v8 UI-only staleness: keep `SessionPhase.completed` unchanged, but
    /// visually fold older completed rows into the low-priority presentation.
    func isStaleCompletedForIsland(
        at referenceDate: Date,
        threshold: TimeInterval = Self.staleCompletedDisplayThreshold
    ) -> Bool {
        phase == .completed
            && referenceDate.timeIntervalSince(islandActivityDate) >= threshold
    }

    private var spotlightRunningActivityText: String? {
        guard let currentTool = currentToolName?.trimmedForSurface,
              !currentTool.isEmpty else {
            return nil
        }

        let label = Self.currentToolDisplayName(for: currentTool)
        guard let preview = currentCommandPreviewText?.trimmedForSurface,
              !preview.isEmpty else {
            return label
        }

        return "\(label) \(preview)"
    }

    var displayCurrentToolName: String? {
        guard let currentTool = currentToolName?.trimmedForSurface,
              !currentTool.isEmpty else {
            return nil
        }

        return Self.currentToolDisplayName(for: currentTool)
    }

    /// Localization key for a plain-language verb describing what the tool
    /// is doing, or nil when the tool has no friendlier name.
    static func runningVerbKey(for toolName: String) -> String? {
        switch toolName {
        case "Bash", "exec_command", "run_command", "run_shell_command", "shell", "write_stdin":
            return "island.running.command"
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "apply_patch", "write_file",
             "replace", "edit_file", "write_to_file", "replace_file_content":
            return "island.running.edit"
        case "Read", "read_file", "view_file", "read_many_files", "view_image":
            return "island.running.read"
        case "Grep", "Glob", "LS", "grep_search", "find_by_name", "list_dir",
             "list_directory", "glob", "search_file_content", "codebase_search":
            return "island.running.search"
        case "WebFetch", "WebSearch", "web_fetch", "web_search", "google_web_search", "read_url_content":
            return "island.running.web"
        case "Task", "Agent", "spawn_agent":
            return "island.running.subagent"
        default:
            return nil
        }
    }

    /// Short object of the running tool: a file name for file tools, the
    /// first line of the command otherwise.
    static func runningSubject(toolName: String, preview: String?) -> String? {
        let verbKey = runningVerbKey(for: toolName)
        var preview = preview
        if let text = preview?.trimmingCharacters(in: .whitespacesAndNewlines), text.hasPrefix("{") {
            // Some hosts hand over the raw tool input as JSON.
            guard let value = jsonSubject(text) else {
                return nil
            }
            preview = value
        } else if verbKey == nil {
            // Unknown tools (MCP etc.) preview opaque arguments; the tool
            // name alone reads better.
            return nil
        }
        guard let firstLine = preview?
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else {
            return nil
        }
        if verbKey == "island.running.edit" || verbKey == "island.running.read",
           firstLine.contains("/"), !firstLine.contains(" ") {
            return (firstLine as NSString).lastPathComponent
        }
        return firstLine
    }

    private static let jsonSubjectKeys = [
        "command", "cmd", "file_path", "path", "filePath", "url", "query", "pattern", "description",
    ]

    /// First readable field of a JSON tool input, or nil.
    static func jsonSubject(_ json: String) -> String? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Clipped JSON: pull the first `"key":"value"` pair by hand.
            for key in jsonSubjectKeys {
                let pattern = "\"\(key)\"\\s*:\\s*\"((?:[^\"\\\\]|\\\\.)*)"
                if let range = json.range(of: pattern, options: .regularExpression) {
                    let match = String(json[range])
                    if let quote = match.range(of: ":") {
                        let value = match[quote.upperBound...]
                            .trimmingCharacters(in: CharacterSet(charactersIn: " \""))
                        return value.isEmpty ? nil : value.replacingOccurrences(of: "\\n", with: "\n")
                    }
                }
            }
            return nil
        }
        for key in jsonSubjectKeys {
            if let value = object[key] as? String, !value.isEmpty {
                return value
            }
        }
        return nil
    }

    static func currentToolDisplayName(for toolName: String) -> String {
        switch toolName {
        case "exec_command":
            return "Bash"
        case "Bash":
            return "Bash"
        case "AskUserQuestion":
            return "Question"
        case "ExitPlanMode":
            return "Plan"
        case "apply_patch":
            return "Patch"
        case "write_stdin":
            return "Input"
        case "web_search", "tool_search":
            return "Search"
        case "image_generation", "view_image":
            return "Image"
        case "context_compaction":
            return "Compact"
        case "update_plan":
            return "Plan"
        case "request_user_input":
            return "Question"
        case "spawn_agent":
            return "Subagent"
        default:
            return humanizedToolName(toolName)
        }
    }

    private static func humanizedToolName(_ toolName: String) -> String {
        let trimmed = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutPrivatePrefix = String(trimmed.drop(while: { $0 == "_" }))
        let pieces = withoutPrivatePrefix
            .split(separator: "_", omittingEmptySubsequences: true)
            .map { piece -> String in
                let upper = piece.uppercased()
                if ["API", "CI", "ID", "PR", "URL"].contains(upper) {
                    return upper
                }
                return piece.prefix(1).uppercased() + piece.dropFirst().lowercased()
            }
        let label = pieces.joined(separator: " ")
        return label.isEmpty ? toolName : label
    }

    private var initialPromptText: String? {
        Self.surfacePromptText(initialUserPromptText)
    }

    private var latestPromptText: String? {
        Self.surfacePromptText(latestUserPromptText)
    }

    /// What the user actually typed, for one-line previews. Hosts such as the
    /// Claude desktop app prepend machine-written context to every prompt
    /// (`<system-reminder>…</system-reminder>`, `<desktop-app-activity …>`),
    /// which would otherwise make every row start with the same tag.
    static func surfacePromptText(_ raw: String?) -> String? {
        guard var text = raw else { return nil }
        text = text.replacingOccurrences(
            of: injectedBlockPattern,
            with: " ",
            options: .regularExpression
        )
        // A preview clipped mid-block leaves an opening tag with no closer.
        if let range = text.range(of: unclosedInjectedTagPattern, options: .regularExpression) {
            text.removeSubrange(range.lowerBound...)
        }
        text = text.replacingOccurrences(of: attachmentLinePattern, with: " ", options: .regularExpression)
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return collapsed.isEmpty ? nil : collapsed
    }

    /// Tag names with `-` or `_` (system-reminder, desktop-app-activity,
    /// local-command-stdout, ide_selection, pasted_content…) are written by
    /// tools, not people; plain HTML like `<div>` is left alone.
    private static let injectedBlockPattern =
        #"<([A-Za-z][A-Za-z0-9]*[-_][A-Za-z0-9_-]*)\b[^>]*>[\s\S]*?</\1>"#
    private static let unclosedInjectedTagPattern =
        #"<[A-Za-z][A-Za-z0-9]*[-_][A-Za-z0-9_-]*\b[^>]*>"#
    private static let attachmentLinePattern = #"\[(Image|File|Attachment):[^\]]*\]"#

    private var prefersLivePromptHeadline: Bool {
        isProcessAlive || phase == .running || phase.requiresAttention
    }
}

private extension String {
    var trimmedForSurface: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
