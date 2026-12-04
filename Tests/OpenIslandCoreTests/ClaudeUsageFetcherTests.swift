import Foundation
import Testing
@testable import OpenIslandCore

private final class InMemoryCredentialStore: ClaudeCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var data: Data?
    private(set) var writeCount = 0

    init(json: String?) {
        data = json.map { Data($0.utf8) }
    }

    func readRaw() throws -> Data? {
        lock.withLock { data }
    }

    func writeRaw(_ data: Data) throws {
        lock.withLock {
            self.data = data
            writeCount += 1
        }
    }

    func oauth() throws -> [String: Any] {
        let root = try JSONSerialization.jsonObject(with: readRaw() ?? Data()) as? [String: Any]
        return root?["claudeAiOauth"] as? [String: Any] ?? [:]
    }

    func root() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: readRaw() ?? Data()) as? [String: Any] ?? [:]
    }
}

private final class RecordingTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        try lock.withLock {
            requests.append(request)
            guard !responses.isEmpty else { throw ClaudeUsageFetchError.malformedResponse }
            let (status, body) = responses.removeFirst()
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }
}

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let usageBody = """
{"five_hour":{"utilization":17.0,"resets_at":"2026-12-04T10:59:59.830578+00:00"},"seven_day":null,"extra_usage":{"utilization":null}}
"""

private func credentialsJSON(expiresAt: Date, accessToken: String = "old-access") -> String {
    let millis = Int64(expiresAt.timeIntervalSince1970 * 1000)
    return """
    {"claudeAiOauth":{"accessToken":"\(accessToken)","refreshToken":"old-refresh","expiresAt":\(millis),"scopes":["user:inference","user:profile"],"subscriptionType":"enterprise"},"mcpOAuth":{"keep":"me"}}
    """
}

private func makeFetcher(
    store: InMemoryCredentialStore,
    transport: RecordingTransport,
    terminalRunning: Bool = false
) -> ClaudeUsageFetcher {
    ClaudeUsageFetcher(
        store: store,
        transport: { try transport.send($0) },
        isTerminalClaudeRunning: { terminalRunning },
        now: { now }
    )
}

struct ClaudeUsageFetcherTests {
    @Test
    func validTokenFetchesUsageWithoutRefreshing() async throws {
        let store = InMemoryCredentialStore(json: credentialsJSON(expiresAt: now.addingTimeInterval(3600)))
        let transport = RecordingTransport([(200, usageBody)])

        let payload = try #require(try await makeFetcher(store: store, transport: transport).fetch())

        #expect(Set(payload.keys) == ["five_hour"])
        #expect(transport.requests.count == 1)
        #expect(transport.requests[0].url == ClaudeUsageFetcher.usageURL)
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer old-access")
        #expect(transport.requests[0].value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
        #expect(store.writeCount == 0)
    }

    @Test
    func expiredTokenIsRefreshedAndWrittenBack() async throws {
        let store = InMemoryCredentialStore(json: credentialsJSON(expiresAt: now.addingTimeInterval(-10)))
        let transport = RecordingTransport([
            (200, #"{"access_token":"new-access","refresh_token":"new-refresh","expires_in":28800,"scope":"user:inference user:profile"}"#),
            (200, usageBody),
        ])

        _ = try #require(try await makeFetcher(store: store, transport: transport).fetch())

        let refreshRequest = transport.requests[0]
        #expect(refreshRequest.url == ClaudeUsageFetcher.tokenURL)
        #expect(refreshRequest.httpMethod == "POST")
        let body = try JSONSerialization.jsonObject(with: refreshRequest.httpBody ?? Data()) as? [String: String]
        #expect(body == [
            "grant_type": "refresh_token",
            "refresh_token": "old-refresh",
            "client_id": ClaudeUsageFetcher.clientID,
            "scope": "user:inference user:profile",
        ])
        #expect(transport.requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer new-access")

        let oauth = try store.oauth()
        #expect(oauth["accessToken"] as? String == "new-access")
        #expect(oauth["refreshToken"] as? String == "new-refresh")
        #expect((oauth["expiresAt"] as? NSNumber)?.int64Value == Int64(now.addingTimeInterval(28800).timeIntervalSince1970 * 1000))
        #expect(oauth["subscriptionType"] as? String == "enterprise")
        #expect(try store.root()["mcpOAuth"] as? [String: String] == ["keep": "me"])
    }

    @Test
    func expiredTokenIsLeftToRunningTerminalClaude() async throws {
        let store = InMemoryCredentialStore(json: credentialsJSON(expiresAt: now.addingTimeInterval(-10)))
        let transport = RecordingTransport([])

        let payload = try await makeFetcher(store: store, transport: transport, terminalRunning: true).fetch()

        #expect(payload == nil)
        #expect(transport.requests.isEmpty)
        #expect(store.writeCount == 0)
    }

    @Test
    func unauthorizedUsageTriggersOneRefreshAndRetry() async throws {
        let store = InMemoryCredentialStore(json: credentialsJSON(expiresAt: now.addingTimeInterval(3600)))
        let transport = RecordingTransport([
            (401, "{}"),
            (200, #"{"access_token":"new-access","expires_in":28800}"#),
            (200, usageBody),
        ])

        _ = try #require(try await makeFetcher(store: store, transport: transport).fetch())

        #expect(transport.requests.count == 3)
        // The token endpoint did not rotate the refresh token, so the old one stays.
        #expect(try store.oauth()["refreshToken"] as? String == "old-refresh")
    }

    @Test
    func missingLoginReturnsNil() async throws {
        let transport = RecordingTransport([])
        let payload = try await makeFetcher(store: InMemoryCredentialStore(json: nil), transport: transport).fetch()
        #expect(payload == nil)
        #expect(transport.requests.isEmpty)
    }

    @Test
    func cachedPayloadIsReadableByUsageLoader() throws {
        let response = HTTPURLResponse(url: ClaudeUsageFetcher.usageURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let payload = try ClaudeUsageFetcher.usagePayload(data: Data(usageBody.utf8), response: response)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("oi-usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }

        try ClaudeUsageFetcher.writeCache(payload, to: url)
        let snapshot = try #require(try ClaudeUsageLoader.load(from: url))

        #expect(snapshot.fiveHour?.roundedUsedPercentage == 17)
        #expect(snapshot.fiveHour?.resetsAt != nil)
        #expect(snapshot.sevenDay == nil)
    }

    @Test
    func terminalDetectionIgnoresDesktopSpawnedClaude() {
        let desktopOnly = """
        /Users/me/Library/Application Support/Claude/claude-code/2.1.296/claude --output-format stream-json
        /Applications/Claude.app/Contents/Helpers/disclaimer claude --output-format stream-json
        /usr/bin/login -pf me
        """
        #expect(ClaudeUsageFetcher.terminalClaudeIsRunning(psOutput: desktopOnly) == false)
        #expect(ClaudeUsageFetcher.terminalClaudeIsRunning(psOutput: desktopOnly + "\nclaude") == true)
        #expect(ClaudeUsageFetcher.terminalClaudeIsRunning(psOutput: "/Users/me/.local/bin/claude --resume") == true)
    }
}
