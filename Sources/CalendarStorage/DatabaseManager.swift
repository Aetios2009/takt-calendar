import Foundation
import GRDB

/// Manages the local SQLite database via GRDB (`DatabasePool` in WAL mode for
/// production, `DatabaseQueue` in-memory for fast unit tests).
public final class DatabaseManager: Sendable {
    public let dbWriter: any DatabaseWriter

    public init(path: String) throws {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: path, configuration: config)
        try CalendarMigrations.migrator.migrate(pool)
        self.dbWriter = pool
    }

    public init(inMemory: Bool = true) throws {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let queue = try DatabaseQueue(configuration: config)
        try CalendarMigrations.migrator.migrate(queue)
        self.dbWriter = queue
    }

    public static func defaultDatabaseURL(fileManager: FileManager = .default) throws -> URL {
        let appSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = appSupport.appendingPathComponent("Calendar", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("calendar.sqlite")
    }
}
