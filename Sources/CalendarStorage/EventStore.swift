import Foundation
import CalendarCore
import GRDB

public final class EventStore: Sendable {
    private let databaseManager: DatabaseManager

    public init(databaseManager: DatabaseManager) {
        self.databaseManager = databaseManager
    }

    // MARK: - Accounts & Calendars

    public func saveAccount(_ account: Account) async throws {
        let record = AccountRecord(from: account)
        try await databaseManager.dbWriter.write { db in
            try record.save(db)
        }
    }

    public func fetchAccounts() async throws -> [Account] {
        try await databaseManager.dbWriter.read { db in
            try AccountRecord.fetchAll(db).compactMap { $0.toDomain() }
        }
    }

    public func saveCalendar(_ calendar: CalendarSource) async throws {
        let record = CalendarRecord(from: calendar)
        try await databaseManager.dbWriter.write { db in
            try record.save(db)
        }
    }

    public func fetchCalendars(accountID: UUID? = nil) async throws -> [CalendarSource] {
        try await databaseManager.dbWriter.read { db in
            if let accountID {
                return try CalendarRecord
                    .filter(Column("account_id") == accountID.uuidString)
                    .fetchAll(db)
                    .compactMap { $0.toDomain() }
            }
            return try CalendarRecord.fetchAll(db).compactMap { $0.toDomain() }
        }
    }

    // MARK: - Events

    public func upsertEvents(_ events: [Event]) async throws {
        let records = events.map(EventRecord.init(from:))
        try await databaseManager.dbWriter.write { db in
            for record in records {
                try record.save(db)
            }
        }
    }

    public func deleteEvent(id: UUID) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM events WHERE id = ?", arguments: [id.uuidString])
        }
    }

    public func fetchOccurrences(
        in window: DateInterval,
        calendarIDs: Set<UUID>? = nil
    ) async throws -> [EventOccurrence] {
        try await databaseManager.dbWriter.read { db in
            try Self.queryOccurrences(db: db, in: window, calendarIDs: calendarIDs)
        }
    }

    public func observeOccurrences(
        in window: DateInterval,
        calendarIDs: Set<UUID>? = nil
    ) -> AsyncThrowingStream<[EventOccurrence], Error> {
        let observation = ValueObservation.tracking { db in
            try Self.queryOccurrences(db: db, in: window, calendarIDs: calendarIDs)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await occurrences in observation.values(in: databaseManager.dbWriter) {
                        continuation.yield(occurrences)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - FTS5 Search

    public func searchEvents(query: String, limit: Int = 50) async throws -> [Event] {
        let ftsQuery = Self.makeFTS5Query(from: query)
        guard !ftsQuery.isEmpty else { return [] }

        return try await databaseManager.dbWriter.read { db in
            let sql = """
                SELECT events.*
                FROM events
                JOIN events_fts ON events_fts.rowid = events.rowid
                WHERE events_fts MATCH ?
                ORDER BY bm25(events_fts), events.start_timestamp DESC
                LIMIT ?
            """
            return try EventRecord
                .fetchAll(db, sql: sql, arguments: [ftsQuery, limit])
                .compactMap { $0.toDomain() }
        }
    }

    // MARK: - Pending Mutations

    public func enqueueMutation(_ mutation: PendingMutation) async throws {
        let record = PendingMutationRecord(from: mutation)
        try await databaseManager.dbWriter.write { db in
            try record.insert(db)
        }
    }

    public func fetchPendingMutations(accountID: UUID) async throws -> [PendingMutation] {
        try await databaseManager.dbWriter.read { db in
            try PendingMutationRecord
                .filter(Column("account_id") == accountID.uuidString)
                .order(Column("created_at").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func deleteMutation(id: Int64) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM pending_mutations WHERE id = ?", arguments: [id])
        }
    }

    // MARK: - Internal Helpers

    private static func queryOccurrences(
        db: Database,
        in window: DateInterval,
        calendarIDs: Set<UUID>?
    ) throws -> [EventOccurrence] {
        let startEpoch = window.start.timeIntervalSince1970
        let endEpoch = window.end.timeIntervalSince1970

        if let calendarIDs, calendarIDs.isEmpty {
            return []
        }

        let calendarFilterSQL: String
        var calendarArgs: [any DatabaseValueConvertible] = []
        if let calendarIDs {
            let placeholders = Array(repeating: "?", count: calendarIDs.count).joined(separator: ", ")
            calendarFilterSQL = "AND calendar_id IN (\(placeholders))"
            calendarArgs = calendarIDs.map(\.uuidString)
        } else {
            calendarFilterSQL = ""
        }

        // 1. Single (non-recurring, non-override) events intersecting the window
        let singleSQL = """
            SELECT * FROM events
            WHERE rrule IS NULL
              AND recurring_master_id IS NULL
              AND status != 'cancelled'
              AND start_timestamp < ?
              AND end_timestamp > ?
              \(calendarFilterSQL)
        """
        let singleArgs = StatementArguments([endEpoch, startEpoch] + calendarArgs)
        let singleEvents = try EventRecord
            .fetchAll(db, sql: singleSQL, arguments: singleArgs)
            .compactMap { $0.toDomain() }

        var occurrences = singleEvents.map {
            EventOccurrence(masterEvent: $0, occurrenceStart: $0.startDate, occurrenceEnd: $0.endDate)
        }

        // 2. Active recurring masters that could intersect the window
        let recurringSQL = """
            SELECT * FROM events
            WHERE rrule IS NOT NULL
              AND status != 'cancelled'
              AND start_timestamp < ?
              AND (recurrence_end_timestamp IS NULL OR recurrence_end_timestamp >= ?)
              \(calendarFilterSQL)
        """
        let recurringArgs = StatementArguments([endEpoch, startEpoch] + calendarArgs)
        let masters = try EventRecord
            .fetchAll(db, sql: recurringSQL, arguments: recurringArgs)
            .compactMap { $0.toDomain() }

        if !masters.isEmpty {
            let masterIDs = masters.map { $0.id.uuidString }
            let placeholders = Array(repeating: "?", count: masterIDs.count).joined(separator: ", ")
            let overrideSQL = "SELECT * FROM events WHERE recurring_master_id IN (\(placeholders))"
            let overrides = try EventRecord
                .fetchAll(db, sql: overrideSQL, arguments: StatementArguments(masterIDs))
                .compactMap { $0.toDomain() }

            let overridesByMaster = Dictionary(grouping: overrides, by: { $0.recurringMasterID })

            for master in masters {
                let masterOverrides = overridesByMaster[master.id] ?? []
                let expanded = RecurrenceEngine.expand(
                    master: master,
                    in: window,
                    overrides: masterOverrides
                )
                occurrences.append(contentsOf: expanded)
            }
        }

        return occurrences.sorted { $0.occurrenceStart < $1.occurrenceStart }
    }

    static func makeFTS5Query(from raw: String) -> String {
        let tokens = raw
            .split(whereSeparator: \.isWhitespace)
            .map { token -> String in
                let escaped = String(token).replacingOccurrences(of: "\"", with: "\"\"")
                return "\"\(escaped)\"*"
            }
        return tokens.joined(separator: " ")
    }
}
