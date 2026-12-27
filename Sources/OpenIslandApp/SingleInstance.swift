import AppKit
import Foundation
import os

/// Keeps one notch app running at a time: the release and dev builds would
/// otherwise draw over the same notch and write the same task database.
enum SingleInstance {
    /// Set to `1` to run a second copy on purpose.
    static let allowMultipleEnvironmentKey = "OPEN_ISLAND_ALLOW_MULTIPLE_INSTANCES"
    static let bundleIDPrefix = "app.openisland"

    struct RunningApp: Equatable {
        var pid: pid_t
        var bundleID: String?
        var launchedAt: Date?
    }

    /// The already-running copy this process should yield to, or nil to keep
    /// running. Only the newer copy yields, so two launched together never
    /// both quit.
    static func appToYieldTo(
        current: RunningApp,
        running: [RunningApp],
        environment: [String: String],
        isHarnessRun: Bool
    ) -> RunningApp? {
        guard !isHarnessRun, environment[allowMultipleEnvironmentKey] != "1" else { return nil }
        return running.first { other in
            other.pid != current.pid
                && other.bundleID?.hasPrefix(bundleIDPrefix) == true
                && isOlder(other, than: current)
        }
    }

    /// A missing launch date (`swift run` has none) means the other is older.
    private static func isOlder(_ other: RunningApp, than current: RunningApp) -> Bool {
        guard let otherDate = other.launchedAt, let currentDate = current.launchedAt else { return true }
        if otherDate == currentDate { return other.pid < current.pid }
        return otherDate < currentDate
    }

    @MainActor
    static func quitIfAnotherIsRunning(isHarnessRun: Bool) {
        let older = appToYieldTo(
            current: RunningApp(.current),
            running: NSWorkspace.shared.runningApplications.filter { !$0.isTerminated }.map(RunningApp.init),
            environment: ProcessInfo.processInfo.environment,
            isHarnessRun: isHarnessRun
        )
        guard let older else { return }
        let reason = "\(older.bundleID ?? "Open Island") (pid \(older.pid)) is already running; quitting. "
            + "Set \(allowMultipleEnvironmentKey)=1 to run both."
        Logger(subsystem: "app.openisland", category: "launch").notice("\(reason, privacy: .public)")
        FileHandle.standardError.write(Data("Open Island: \(reason)\n".utf8))
        // Nothing has started yet, so there is no state to wind down.
        exit(0)
    }
}

private extension SingleInstance.RunningApp {
    init(_ app: NSRunningApplication) {
        self.init(pid: app.processIdentifier, bundleID: app.bundleIdentifier, launchedAt: app.launchDate)
    }
}
