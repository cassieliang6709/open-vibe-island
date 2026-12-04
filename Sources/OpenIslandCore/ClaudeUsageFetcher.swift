import Foundation

/// Where Claude Code keeps its OAuth credentials: a JSON blob whose
/// `claudeAiOauth` entry holds the access token, refresh token and expiry.
public protocol ClaudeCredentialStore: Sendable {
    /// The raw credentials JSON, or nil when no Claude login exists.
    func readRaw() throws -> Data?
    func writeRaw(_ data: Data) throws
}

/// Reads and writes Claude Code's login through `/usr/bin/security`, the same
/// way Claude Code does. The Keychain item's access list trusts that binary,
/// so going through it avoids an access prompt for Open Island.
public struct KeychainClaudeCredentialStore: ClaudeCredentialStore {
    public static let serviceName = "Claude Code-credentials"
    private static let itemNotFoundExitStatus: Int32 = 44

    public init() {}

    public func readRaw() throws -> Data? {
        let result = try SecurityCLI.run(
            arguments: ["find-generic-password", "-s", Self.serviceName, "-w"]
        )
        if result.status == Self.itemNotFoundExitStatus {
            return nil
        }
        guard result.status == 0 else {
            throw ClaudeUsageFetchError.keychain(status: result.status)
        }
        let trimmed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : Data(trimmed.utf8)
    }

    /// Writes through `security -i` so the secret goes over stdin rather than
    /// argv, where any process could read it from `ps`.
    public func writeRaw(_ data: Data) throws {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        let command = "add-generic-password -U -a \"\(NSUserName())\" -s \"\(Self.serviceName)\" -X \"\(hex)\"\n"
        let result = try SecurityCLI.run(arguments: ["-i"], standardInput: Data(command.utf8))
        guard result.status == 0 else {
            throw ClaudeUsageFetchError.keychain(status: result.status)
        }
    }
}

/// Runs `/usr/bin/security`. Claude Code and Antigravity both store their
/// logins through it, so their Keychain items trust this binary and reading
/// them here raises no access prompt.
enum SecurityCLI {
    static let path = "/usr/bin/security"

    static func run(
        arguments: [String],
        standardInput: Data? = nil
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        let inputPipe = standardInput.map { _ in Pipe() }
        process.standardInput = inputPipe ?? FileHandle.nullDevice

        try process.run()
        if let inputPipe, let standardInput {
            inputPipe.fileHandleForWriting.write(standardInput)
            try inputPipe.fileHandleForWriting.close()
        }
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

public enum ClaudeUsageFetchError: Error, Equatable {
    case keychain(status: Int32)
    case httpStatus(Int)
    case malformedResponse
}

/// Fetches Claude subscription usage from Anthropic's OAuth usage endpoint.
///
/// The statusLine bridge only sees usage when Claude Code runs in a terminal,
/// and some plans never include `rate_limits` there at all. Polling the
/// endpoint covers Claude desktop sessions too. When the stored access token
/// has expired, the fetcher refreshes it the way Claude Code does and writes
/// the new tokens back, so Claude Code keeps working with them.
public struct ClaudeUsageFetcher: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    public static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    public static let tokenURL = URL(string: "https://platform.claude.com/v1/oauth/token")!
    public static let clientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    static let oauthBetaHeader = "oauth-2025-04-20"
    static let credentialsKey = "claudeAiOauth"
    /// Refresh a little early so a token never expires mid-request.
    static let expiryMargin: TimeInterval = 60
    /// The usage windows the island renders; the response carries many more.
    static let windowKeys = ["five_hour", "seven_day"]

    private let store: any ClaudeCredentialStore
    private let transport: Transport
    private let isTerminalClaudeRunning: @Sendable () -> Bool
    private let now: @Sendable () -> Date

    public init(
        store: any ClaudeCredentialStore,
        transport: @escaping Transport,
        isTerminalClaudeRunning: @escaping @Sendable () -> Bool,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.transport = transport
        self.isTerminalClaudeRunning = isTerminalClaudeRunning
        self.now = now
    }

    public static func live() -> ClaudeUsageFetcher {
        ClaudeUsageFetcher(
            store: KeychainClaudeCredentialStore(),
            transport: { request in
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw ClaudeUsageFetchError.malformedResponse
                }
                return (data, http)
            },
            isTerminalClaudeRunning: { terminalClaudeIsRunning() }
        )
    }

    /// Returns the usage windows in the statusLine cache format, or nil when
    /// there is no usable login (none stored, or expired while a terminal
    /// Claude Code owns the refresh).
    public func fetch() async throws -> [String: Any]? {
        guard var credentials = try loadCredentials() else {
            return nil
        }

        var refreshed = false
        if credentials.isExpired(at: now(), margin: Self.expiryMargin) {
            guard let renewed = try await refresh(credentials) else {
                return nil
            }
            credentials = renewed
            refreshed = true
        }

        let (data, response) = try await transport(usageRequest(accessToken: credentials.accessToken))
        if response.statusCode == 401, !refreshed {
            guard let renewed = try await refresh(credentials) else {
                return nil
            }
            let (retryData, retryResponse) = try await transport(usageRequest(accessToken: renewed.accessToken))
            return try Self.usagePayload(data: retryData, response: retryResponse)
        }
        return try Self.usagePayload(data: data, response: response)
    }

    /// Writes the payload where `ClaudeUsageLoader` reads statusLine data.
    public static func writeCache(_ payload: [String: Any], to url: URL = ClaudeUsageLoader.defaultCacheURL) throws {
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    /// True when a Claude Code CLI runs in a terminal. It refreshes the shared
    /// token on its own, so the fetcher leaves the refresh to it. Claude
    /// desktop spawns Claude Code with `--output-format`, which never refreshes
    /// the Keychain copy, so those processes do not count.
    public static func terminalClaudeIsRunning(psOutput: String) -> Bool {
        psOutput.split(separator: "\n").contains { line in
            let command = line.trimmingCharacters(in: .whitespaces)
            guard let executable = command.split(separator: " ").first else {
                return false
            }
            let name = executable.split(separator: "/").last.map(String.init) ?? ""
            return name == "claude" && !command.contains("--output-format")
        }
    }

    static func terminalClaudeIsRunning() -> Bool {
        guard let result = SubprocessRunner.run(executablePath: "/bin/ps", arguments: ["-axo", "command="]),
              result.exitStatus == 0,
              let output = result.standardOutput else {
            // Unknown: assume a terminal session so we never race its refresh.
            return true
        }
        return terminalClaudeIsRunning(psOutput: output)
    }

    // MARK: - Credentials

    struct Credentials {
        var root: [String: Any]
        var oauth: [String: Any]
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date?
        var scopes: [String]

        func isExpired(at date: Date, margin: TimeInterval) -> Bool {
            guard let expiresAt else { return false }
            return expiresAt.timeIntervalSince(date) <= margin
        }
    }

    private func loadCredentials() throws -> Credentials? {
        guard let data = try store.readRaw(),
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root[Self.credentialsKey] as? [String: Any],
              let accessToken = oauth["accessToken"] as? String,
              !accessToken.isEmpty else {
            return nil
        }
        return Credentials(
            root: root,
            oauth: oauth,
            accessToken: accessToken,
            refreshToken: oauth["refreshToken"] as? String,
            expiresAt: (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) },
            scopes: oauth["scopes"] as? [String] ?? []
        )
    }

    /// Exchanges the refresh token for new tokens and saves them. Returns nil
    /// when a terminal Claude Code is running and should refresh instead.
    private func refresh(_ stale: Credentials) async throws -> Credentials? {
        guard !isTerminalClaudeRunning() else {
            return nil
        }
        // Another client may have refreshed since we read; refreshing again
        // would revoke the token it just saved.
        if let latest = try loadCredentials(),
           latest.accessToken != stale.accessToken,
           !latest.isExpired(at: now(), margin: Self.expiryMargin) {
            return latest
        }
        guard let refreshToken = stale.refreshToken, !refreshToken.isEmpty else {
            return nil
        }

        var body: [String: Any] = [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": Self.clientID,
        ]
        if !stale.scopes.isEmpty {
            body["scope"] = stale.scopes.joined(separator: " ")
        }
        var request = URLRequest(url: Self.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.timeoutInterval = 30

        let (data, response) = try await transport(request)
        guard response.statusCode == 200 else {
            throw ClaudeUsageFetchError.httpStatus(response.statusCode)
        }
        guard let token = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = token["access_token"] as? String,
              let expiresIn = token["expires_in"] as? NSNumber else {
            throw ClaudeUsageFetchError.malformedResponse
        }

        let issuedAt = now()
        var oauth = stale.oauth
        oauth["accessToken"] = accessToken
        oauth["refreshToken"] = token["refresh_token"] as? String ?? refreshToken
        oauth["expiresAt"] = Self.milliseconds(issuedAt.addingTimeInterval(expiresIn.doubleValue))
        if let refreshExpiresIn = token["refresh_token_expires_in"] as? NSNumber {
            oauth["refreshTokenExpiresAt"] = Self.milliseconds(issuedAt.addingTimeInterval(refreshExpiresIn.doubleValue))
        }
        if let scope = token["scope"] as? String {
            let scopes = scope.split(separator: " ").map(String.init)
            if !scopes.isEmpty {
                oauth["scopes"] = scopes
            }
        }

        var root = stale.root
        root[Self.credentialsKey] = oauth
        try store.writeRaw(JSONSerialization.data(withJSONObject: root))

        return try loadCredentials()
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    // MARK: - Usage request

    private func usageRequest(accessToken: String) -> URLRequest {
        var request = URLRequest(url: Self.usageURL)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.oauthBetaHeader, forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 20
        return request
    }

    static func usagePayload(data: Data, response: HTTPURLResponse) throws -> [String: Any] {
        guard response.statusCode == 200 else {
            throw ClaudeUsageFetchError.httpStatus(response.statusCode)
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ClaudeUsageFetchError.malformedResponse
        }
        return object.filter { key, value in
            windowKeys.contains(key) && value is [String: Any]
        }
    }
}
