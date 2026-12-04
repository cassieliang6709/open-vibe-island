import Testing
@testable import OpenIslandApp
import OpenIslandCore

struct SessionSurfaceTextTests {
    @Test(arguments: [
        ("<system-reminder>\nctx\n</system-reminder>\n帮我修一下", "帮我修一下"),
        ("<desktop-app-activity app=\"x\">a</desktop-app-activity> fix <div>it</div>", "fix <div>it</div>"),
        ("看看这个 [Image: source: /tmp/a.png]", "看看这个"),
        ("问题 <system-reminder>clipped", "问题"),
        ("<system-reminder>only</system-reminder>", nil),
    ] as [(String, String?)])
    func stripsInjectedContext(_ raw: String, _ expected: String?) {
        #expect(AgentSession.surfacePromptText(raw) == expected)
    }

    @Test func runningStatusUsesFileNameForEdits() {
        #expect(AgentSession.runningVerbKey(for: "Edit") == "island.running.edit")
        #expect(AgentSession.runningSubject(toolName: "Edit", preview: "/a/b/AppModel.swift") == "AppModel.swift")
        #expect(AgentSession.runningSubject(toolName: "Bash", preview: "\nswift build\nswift test") == "swift build")
        #expect(AgentSession.runningVerbKey(for: "mcp__x") == nil)
        #expect(AgentSession.runningSubject(toolName: "mcp__x", preview: "{observe: false}") == nil)
        #expect(AgentSession.runningSubject(toolName: "Bash", preview: #"{"command":"git status","timeout":5}"#) == "git status")
        #expect(AgentSession.runningSubject(toolName: "Bash", preview: #"{"command":"body='Correction: the 68/120"#) == "body='Correction: the 68/120")
    }
}
