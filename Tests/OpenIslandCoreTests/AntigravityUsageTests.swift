import Foundation
import Testing
@testable import OpenIslandCore

struct AntigravityUsageTests {
    private static let modelsResponse = """
    {
      "models": {
        "gemini-3-flash": {"quotaInfo": {"remainingFraction": 0.95, "resetTime": "2026-12-04T11:11:12Z"}},
        "gemini-3.1-flash-image": {"quotaInfo": {"remainingFraction": 0.6, "resetTime": "2026-12-04T10:00:00Z"}},
        "claude-opus-5-5-high": {"quotaInfo": {"remainingFraction": 1, "resetTime": "2026-12-04T12:01:15Z"}},
        "tab_flash_lite_preview": {"quotaInfo": {"remainingFraction": 0.1}},
        "gemini-no-quota": {"displayName": "No quota"}
      }
    }
    """

    @Test
    func snapshotTakesTheMostUsedModelPerFamily() throws {
        let snapshot = try AntigravityUsageFetcher.snapshot(fromModelsResponse: Data(Self.modelsResponse.utf8))

        #expect(snapshot.windows.map(\.key) == ["gemini", "claude"])
        let gemini = snapshot.windows[0]
        #expect(gemini.label == "Gemini")
        #expect(abs(gemini.usedPercentage - 40) < 0.001)
        #expect(gemini.resetsAt == AntigravityUsageFetcher.parseDate("2026-12-04T10:00:00Z"))
        #expect(snapshot.windows[1].usedPercentage == 0)
    }

    @Test
    func snapshotSkipsFamiliesWithoutQuota() throws {
        let snapshot = try AntigravityUsageFetcher.snapshot(fromModelsResponse: Data(#"{"models":{}}"#.utf8))
        #expect(snapshot.isEmpty)
    }

    @Test
    func fetchSendsBearerTokenAndParsesResponse() async throws {
        let requests = RequestLog()
        let fetcher = AntigravityUsageFetcher(
            readAccessToken: { "agy-token" },
            transport: { request in
                requests.append(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(Self.modelsResponse.utf8), response)
            }
        )

        let snapshot = try #require(try await fetcher.fetch())

        #expect(snapshot.windows.count == 2)
        let request = try #require(requests.all.first)
        #expect(request.url == AntigravityUsageFetcher.modelsURL)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer agy-token")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("antigravity/") == true)
    }

    @Test
    func fetchWithoutLoginMakesNoRequest() async throws {
        let requests = RequestLog()
        let fetcher = AntigravityUsageFetcher(
            readAccessToken: { nil },
            transport: { request in
                requests.append(request)
                throw ClaudeUsageFetchError.malformedResponse
            }
        )

        #expect(try await fetcher.fetch() == nil)
        #expect(requests.all.isEmpty)
    }

    @Test
    func keychainValueDecodesGoKeyringToken() {
        let now = AntigravityUsageFetcher.parseDate("2026-12-04T07:00:00Z")!
        let valid = keychainValue(expiry: "2026-12-04T15:54:53.922606+08:00")
        let expired = keychainValue(expiry: "2026-12-04T14:59:30+08:00")

        #expect(AntigravityKeychainToken.validAccessToken(fromKeychainValue: valid, now: now) == "ya29.test")
        #expect(AntigravityKeychainToken.validAccessToken(fromKeychainValue: expired, now: now) == nil)
        #expect(AntigravityKeychainToken.validAccessToken(fromKeychainValue: "go-keyring-base64:not-base64", now: now) == nil)
    }

    @Test
    func userAgentFallsBackWhenAntigravityIsMissing() {
        let missing = URL(fileURLWithPath: "/nonexistent/Antigravity.app")
        #expect(AntigravityUsageFetcher.userAgent(appURL: missing) == "antigravity/1.0.0 darwin/arm64")
    }

    private func keychainValue(expiry: String) -> String {
        let json = #"{"token":{"access_token":"ya29.test","refresh_token":"r","expiry":"\#(expiry)"},"auth_method":"consumer"}"#
        return "go-keyring-base64:" + Data(json.utf8).base64EncodedString() + "\n"
    }
}

private final class RequestLog: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    func append(_ request: URLRequest) {
        lock.withLock { requests.append(request) }
    }

    var all: [URLRequest] {
        lock.withLock { requests }
    }
}
