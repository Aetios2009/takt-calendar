import Foundation
import GRDB

/// Manages the local SQLite database via GRDB (`DatabasePool` in WAL mode for
/// production, `DatabaseQueue` in-memory for fast unit tests).
public final class DatabaseManager: Sendable {
    public let dbWriter: any DatabaseWriter

    public init(path: String) throws {
        if path != ":memory:" {
            let parentURL = URL(fileURLWithPath: path).deletingLastPathComponent()
            if !parentURL.path.isEmpty {
                try FileManager.default.createDirectory(
                    at: parentURL,
                    withIntermediateDirectories: true
                )
            }
        }
        let pool = try DatabasePool(path: path, configuration: Self.makeConfiguration(isWALPool: true))
        try CalendarMigrations.migrator.migrate(pool)
        self.dbWriter = pool
    }

    public init(inMemory: Bool = true) throws {
        let queue = try DatabaseQueue(configuration: Self.makeConfiguration(isWALPool: false))
        try CalendarMigrations.migrator.migrate(queue)
        self.dbWriter = queue
    }

    private static func makeConfiguration(isWALPool: Bool) -> Configuration {
        var config = Configuration()
        config.busyMode = .timeout(5.0)
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            if isWALPool && !db.configuration.readonly {
                try db.execute(sql: "PRAGMA synchronous = NORMAL")
            }
        }
        return config
    }

    public static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = appSupport.appendingPathComponent("Takt", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("calendar.sqlite")
    }
}
