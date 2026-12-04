import Foundation
import OpenIslandCore

/// Finished sessions that need nothing from the user collapse into one
/// "Done N" line at the bottom of the list, so running work and open
/// questions stay on top.
extension AppModel {
    /// Folding a single session saves no space, so it stays a normal row.
    static let minimumFoldedCompletedSessions = 2

    /// Completed sessions hidden behind the "Done N" line, in list order.
    var islandFoldedCompletedSessions: [AgentSession] {
        let waitingIDs = Set(waitingOnYouSessionIDs)
        let surfacedID = islandSurface.sessionID
        let folded = islandListSessions.filter { session in
            session.phase == .completed
                && !waitingIDs.contains(session.id)
                && session.id != surfacedID
        }
        return folded.count >= Self.minimumFoldedCompletedSessions ? folded : []
    }

    /// Regular list sections minus sessions shown under "waiting on you" or
    /// folded into "Done N"; sections left empty are dropped.
    var islandUnfoldedSections: [IslandSessionSection] {
        let hiddenIDs = Set(waitingOnYouSessionIDs)
            .union(islandFoldedCompletedSessions.map(\.id))
        guard !hiddenIDs.isEmpty else { return islandSessionSections }
        return islandSessionSections.compactMap { section in
            let remaining = section.sessions.filter { !hiddenIDs.contains($0.id) }
            guard !remaining.isEmpty else { return nil }
            return IslandSessionSection(id: section.id, title: section.title, sessions: remaining)
        }
    }

    /// Sessions that take up a row in the opened list right now, for sizing.
    var islandRowSessions: [AgentSession] {
        guard !showsFoldedCompletedSessions else { return islandListSessions }
        let foldedIDs = Set(islandFoldedCompletedSessions.map(\.id))
        return islandListSessions.filter { !foldedIDs.contains($0.id) }
    }
}
