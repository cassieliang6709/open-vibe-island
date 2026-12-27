import Foundation

/// Versioned schema for `tasks.sqlite`. Each entry upgrades from the previous
/// `PRAGMA user_version`; append new steps, never edit shipped ones.
enum TaskStoreSchema {
    static let migrations: [String] = [
        """
        CREATE TABLE tasks (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            notes TEXT,
            status TEXT NOT NULL,
            source TEXT NOT NULL,
            day TEXT NOT NULL,
            start_at REAL,
            end_at REAL,
            remind_at REAL,
            sort_order INTEGER NOT NULL DEFAULT 0,
            diary_line TEXT,
            reminder_id TEXT,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            done_at REAL
        );
        CREATE INDEX tasks_day ON tasks(day, sort_order);
        CREATE UNIQUE INDEX tasks_diary_line ON tasks(day, diary_line) WHERE diary_line IS NOT NULL;

        CREATE TABLE focus_blocks (
            id TEXT PRIMARY KEY,
            task_id TEXT REFERENCES tasks(id),
            title TEXT NOT NULL,
            started_at REAL NOT NULL,
            planned_minutes INTEGER NOT NULL,
            ended_at REAL,
            outcome TEXT
        );

        CREATE TABLE events (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            task_id TEXT,
            actor TEXT NOT NULL,
            action TEXT NOT NULL,
            detail TEXT,
            at REAL NOT NULL
        );
        CREATE INDEX events_task ON events(task_id, at);
        """,
    ]

    static func migrate(_ connection: SQLiteConnection) throws {
        // WAL lets the app read while the MCP process writes.
        try connection.execute("PRAGMA journal_mode = WAL")
        try connection.execute("PRAGMA foreign_keys = ON")
        // Read the version inside the write lock: the app and the MCP server
        // can open a fresh database at the same moment.
        try connection.transaction {
            let current = try connection.query("PRAGMA user_version") { Int($0.int(0)) }.first ?? 0
            guard current < migrations.count else { return }
            for version in current..<migrations.count {
                try connection.execute(migrations[version])
            }
            try connection.execute("PRAGMA user_version = \(migrations.count)")
        }
    }
}
