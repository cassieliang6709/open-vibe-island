import Foundation
import Observation
import OpenIslandCore

/// Periodically reads what hooks do not report: conversation titles from
/// Claude's and Codex's own files, and the agents Orca runs.
@MainActor
@Observable
final class SessionSourceCoordinator {
    /// Everything one refresh reads off the main thread.
    struct Snapshot: Sendable {
        /// Titles by session id.
        var titles: [String: String] = [:]
        /// Nil when the list could not be read; keep what is there.
        var orcaAgents: [OrcaAgent]?
    }

    private struct Request: Sendable {
        var claudeTranscripts: [String: String]
        var readsCodexTitles: Bool
        var isOrcaRunning: Bool
    }

    private static let pollInterval: Duration = .seconds(30)
    /// Opening and closing the panel repeatedly must not start a process each time.
    private static let minimumRefreshGap: TimeInterval = 5

    @ObservationIgnored
    var sessionsAccessor: (() -> [AgentSession])?

    @ObservationIgnored
    var onRefreshed: ((Snapshot) -> Void)?

    /// Conversation titles by session id.
    private(set) var titles: [String: String] = [:]

    @ObservationIgnored private let reader = ConversationTitleReader()
    @ObservationIgnored private let claudeTitles = ClaudeTitleCache()
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private var lastRefreshAt = Date.distantPast

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.pollInterval)
            }
        }
    }

    /// Brings titles and Orca up to date ahead of the next poll. Does nothing
    /// before `start()`, so tests and harness runs never read real data.
    func refreshSoon() {
        guard pollTask != nil, Date.now.timeIntervalSince(lastRefreshAt) > Self.minimumRefreshGap else { return }
        Task { await refresh() }
    }

    func setTitles(_ newTitles: [String: String]) {
        if newTitles != titles {
            titles = newTitles
        }
    }

    private func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        lastRefreshAt = .now

        let request = makeRequest(for: sessionsAccessor?() ?? [])
        let (reader, cache) = (reader, claudeTitles)
        let snapshot = await Task.detached(priority: .utility) {
            Self.load(request, reader: reader, claudeTitles: cache)
        }.value
        onRefreshed?(snapshot)
    }

    private func makeRequest(for sessions: [AgentSession]) -> Request {
        let transcripts = sessions.compactMap { session in
            session.claudeMetadata?.transcriptPath.map { (session.id, $0) }
        }
        return Request(
            claudeTranscripts: Dictionary(transcripts, uniquingKeysWith: { first, _ in first }),
            readsCodexTitles: sessions.contains { $0.tool == .codex },
            isOrcaRunning: ProcessMonitoringCoordinator.isOrcaAppRunning()
        )
    }

    nonisolated private static func load(
        _ request: Request,
        reader: ConversationTitleReader,
        claudeTitles: ClaudeTitleCache
    ) -> Snapshot {
        var snapshot = Snapshot()
        if request.readsCodexTitles {
            snapshot.titles = reader.codexTitles()
        }
        for (sessionID, path) in request.claudeTranscripts {
            snapshot.titles[sessionID] = claudeTitles.title(at: path, reader: reader)
        }
        // Without Orca there is nothing to list, and asking would start it.
        snapshot.orcaAgents = request.isOrcaRunning ? OrcaCLI.installed()?.agents() : []
        return snapshot
    }
}

/// Rereads a transcript only after it changed. Used by one refresh at a time.
private final class ClaudeTitleCache: @unchecked Sendable {
    private var entries: [String: (modifiedAt: Date, title: String?)] = [:]

    func title(at path: String, reader: ConversationTitleReader) -> String? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        guard let modifiedAt = attributes?[.modificationDate] as? Date else { return nil }
        if let entry = entries[path], entry.modifiedAt == modifiedAt {
            return entry.title
        }
        // The title can scroll out of the part that is read.
        let title = reader.claudeTitle(transcriptPath: path) ?? entries[path]?.title
        entries[path] = (modifiedAt, title)
        return title
    }
}
