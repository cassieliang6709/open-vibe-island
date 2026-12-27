import Testing
@testable import OpenIslandCore

struct SessionDisplayNameTests {
    private func name(title: String? = nil, prompt: String? = nil, workspace: String? = nil) -> String {
        SessionDisplayName.make(title: title, firstPrompt: prompt, workspace: workspace, fallback: "Claude")
    }

    @Test
    func prefersTitleThenPromptThenWorkspace() {
        #expect(name(title: "刘海面板方案", prompt: "帮我看看这个", workspace: "repo") == "刘海面板方案")
        #expect(name(title: "  ", prompt: "帮我看看这个", workspace: "repo") == "帮我看看这个")
        #expect(name(workspace: "repo") == "repo")
        #expect(name() == "Claude")
    }

    @Test(arguments: [
        "scratch-2026-12-27-325b01", "scratch-workspaces", "2026-12-27", "2026-12-27-325b01",
        "95e3b6a7-328f-497b-b8c6-330c1a338946", "Workspace", "/", "New chat",
    ])
    func skipsMachineMadeNames(machineMade: String) {
        #expect(name(title: machineMade, workspace: machineMade) == "Claude")
    }

    @Test(arguments: ["scratchpad", "scratch-card-game", "2026 roadmap", "task-store"])
    func keepsRealNames(real: String) {
        #expect(name(workspace: real) == real)
    }

    @Test(arguments: [
        ("把登录页改成深色。然后跑一遍测试", "把登录页改成深色"),
        ("hi. Please fix the flaky upload test in CI", "Please fix the flaky upload test in…"),
        ("帮我把这个项目里所有的按钮都统一成同一种样式然后给我看截图", "帮我把这个项目里所有的按钮都统一成…"),
        ("Fix `main.swift`", "Fix main.swift"),
    ])
    func cutsPromptsToAShortPhrase(prompt: String, expected: String) {
        #expect(name(prompt: prompt) == expected)
    }
}
