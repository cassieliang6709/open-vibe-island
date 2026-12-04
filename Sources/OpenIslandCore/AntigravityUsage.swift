import Foundation

public struct AntigravityUsageWindow: Equatable, Sendable, Identifiable {
    /// Model family the quota pool covers, e.g. "gemini" or "claude".
    public var key: String
    public var label: String
    public var usedPercentage: Double
    public var resetsAt: Date?

    public init(key: String, label: String, usedPercentage: Double, resetsAt: Date?) {
        self.key = key
        self.label = label
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
    }

    public var id: String { key }
}

public struct AntigravityUsageSnapshot: Equatable, Sendable {
    public var windows: [AntigravityUsageWindow]

    public init(windows: [AntigravityUsageWindow]) {
        self.windows = windows
    }

    public var isEmpty: Bool { windows.isEmpty }
}

/// Reads Antigravity's model quotas from Google's Cloud Code endpoint, using
/// the login Antigravity keeps in the Keychain. Antigravity refreshes that
/// token itself while it runs; this only reads it and never writes, so once
/// the token expires (Antigravity closed for about an hour) it reports nothing.
public struct AntigravityUsageFetcher: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    public typealias AccessTokenReader = @Sendable () throws -> String?

    public static let modelsURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels")!

    /// Quota pools in display order, matched by model ID prefix. Models in one
    /// pool share a quota, so the pool shows its most-used model.
    static let families: [(key: String, label: String)] = [
        ("gemini", "Gemini"),
        ("claude", "Claude"),
    ]

    private let readAccessToken: AccessTokenReader
    private let transport: Transport

    public init(readAccessToken: @escaping AccessTokenReader, transport: @escaping Transport) {
        self.readAccessToken = readAccessToken
        self.transport = transport
    }

    public static func live() -> AntigravityUsageFetcher {
        AntigravityUsageFetcher(
            readAccessToken: { try AntigravityKeychainToken.readValidAccessToken() },
            transport: { request in
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ClaudeUsageFetchError.malformedResponse
                }
                return (data, http)
            }
        )
    }

    /// Returns nil when Antigravity has no valid login to borrow.
    public func fetch() async throws -> AntigravityUsageSnapshot? {
        guard let accessToken = try readAccessToken() else {
            return nil
        }

        var request = URLRequest(url: Self.modelsURL)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent(), forHTTPHeaderField: "User-Agent")
        request.httpBody = Data("{}".utf8)
        request.timeoutInterval = 20

        let (data, response) = try await transport(request)
        guard response.statusCode == 200 else {
            throw ClaudeUsageFetchError.httpStatus(response.statusCode)
        }
        return try Self.snapshot(fromModelsResponse: data)
    }

    /// Cloud Code rejects requests that do not identify as Antigravity.
    static func userAgent(appURL: URL = URL(fileURLWithPath: "/Applications/Antigravity.app")) -> String {
        let version = Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        return "antigravity/\(version ?? "1.0.0") darwin/arm64"
    }

    static func snapshot(fromModelsResponse data: Data) throws -> AntigravityUsageSnapshot {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeUsageFetchError.malformedResponse
        }
        let models = root["models"] as? [String: Any] ?? [:]

        let windows = families.compactMap { family -> AntigravityUsageWindow? in
            let quotas = models.compactMap { id, value -> (remaining: Double, resetsAt: Date?)? in
                guard id.hasPrefix(family.key),
                      let quota = (value as? [String: Any])?["quotaInfo"] as? [String: Any],
                      let remaining = (quota["remainingFraction"] as? NSNumber)?.doubleValue else {
                    return nil
                }
                return (remaining, (quota["resetTime"] as? String).flatMap(parseDate))
            }
            guard let tightest = quotas.min(by: { $0.remaining < $1.remaining }) else {
                return nil
            }
            return AntigravityUsageWindow(
                key: family.key,
                label: family.label,
                usedPercentage: max(0, min(100, (1 - tightest.remaining) * 100)),
                resetsAt: tightest.resetsAt
            )
        }
        return AntigravityUsageSnapshot(windows: windows)
    }

    static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) {
            return date
        }
        return ISO8601DateFormatter().date(from: value)
    }
}

/// Antigravity stores its OAuth token with go-keyring: service "gemini",
/// account "antigravity", value `go-keyring-base64:<base64 JSON>`.
enum AntigravityKeychainToken {
    static let service = "gemini"
    static let account = "antigravity"
    static let valuePrefix = "go-keyring-base64:"
    private static let itemNotFoundExitStatus: Int32 = 44

    static func readValidAccessToken(now: Date = Date()) throws -> String? {
        let result = try SecurityCLI.run(arguments: ["find-generic-password", "-s", service, "-a", account, "-w"])
        if result.status == itemNotFoundExitStatus {
            return nil
        }
        guard result.status == 0 else {
            throw ClaudeUsageFetchError.keychain(status: result.status)
        }
        return validAccessToken(fromKeychainValue: result.output, now: now)
    }

    static func validAccessToken(fromKeychainValue value: String, now: Date) -> String? {
        var encoded = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if encoded.hasPrefix(valuePrefix) {
            encoded.removeFirst(valuePrefix.count)
        }
        guard let data = Data(base64Encoded: encoded),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = root["token"] as? [String: Any],
              let accessToken = token["access_token"] as? String,
              !accessToken.isEmpty else {
            return nil
        }
        if let expiry = (token["expiry"] as? String).flatMap(AntigravityUsageFetcher.parseDate),
           expiry.timeIntervalSince(now) <= 60 {
            return nil
        }
        return accessToken
    }
}
