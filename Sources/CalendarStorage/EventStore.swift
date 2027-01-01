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

    public func fetchAccount(id: UUID) async throws -> Account? {
        try await databaseManager.dbWriter.read { db in
            try AccountRecord
                .filter(Column("id") == id.uuidString)
                .fetchOne(db)?
                .toDomain()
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

    public func saveCalendars(_ calendars: [CalendarSource]) async throws {
        let records = calendars.map(CalendarRecord.init(from:))
        try await databaseManager.dbWriter.write { db in
            for record in records {
                try record.save(db)
            }
        }
    }

    public func deleteCalendar(id: UUID) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM calendars WHERE id = ?", arguments: [id.uuidString])
        }
    }

    public func fetchCalendar(id: UUID) async throws -> CalendarSource? {
        try await databaseManager.dbWriter.read { db in
            try CalendarRecord
                .filter(Column("id") == id.uuidString)
                .fetchOne(db)?
                .toDomain()
        }
    }

    public func updateCalendarSyncToken(calendarID: UUID, syncToken: String?) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE calendars SET sync_token = ? WHERE id = ?",
                arguments: [syncToken, calendarID.uuidString]
            )
        }
    }

    public func updateCalendarVisibility(calendarID: UUID, isVisible: Bool) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE calendars SET is_visible = ? WHERE id = ?",
                arguments: [isVisible, calendarID.uuidString]
            )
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

    public func fetchEvent(id: UUID) async throws -> Event? {
        try await databaseManager.dbWriter.read { db in
            try EventRecord
                .filter(Column("id") == id.uuidString)
                .fetchOne(db)?
                .toDomain()
        }
    }

    public func fetchEvent(calendarID: UUID, remoteID: String) async throws -> Event? {
        try await databaseManager.dbWriter.read { db in
            try EventRecord
                .filter(Column("calendar_id") == calendarID.uuidString && Column("remote_id") == remoteID)
                .fetchOne(db)?
                .toDomain()
        }
    }

    public func fetchEvents(calendarID: UUID) async throws -> [Event] {
        try await databaseManager.dbWriter.read { db in
            try EventRecord
                .filter(Column("calendar_id") == calendarID.uuidString)
                .order(Column("start_timestamp").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func fetchAllEvents(limit: Int = 500) async throws -> [Event] {
        try await databaseManager.dbWriter.read { db in
            try EventRecord
                .order(Column("start_timestamp").asc)
                .limit(limit)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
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

    public func fetchAllPendingMutations() async throws -> [PendingMutation] {
        try await databaseManager.dbWriter.read { db in
            try PendingMutationRecord
                .order(Column("created_at").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func updateMutationRetry(id: Int64, retryCount: Int) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE pending_mutations SET retry_count = ? WHERE id = ?",
                arguments: [retryCount, id]
            )
        }
    }

    public func updateMutationPayload(id: Int64, payloadJSON: String) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE pending_mutations SET payload_json = ? WHERE id = ?",
                arguments: [payloadJSON, id]
            )
        }
    }

    public func commitCalendarSync(
        calendar: CalendarSource,
        upsertedEvents: [Event],
        deletedEventIDs: [UUID],
        attendeesByEventID: [UUID: [EventAttendee]],
        recentAttendees: [RecentAttendee],
        deleteNonDirtyBeforeCommit: Bool
    ) async throws {
        let calendarRecord = CalendarRecord(from: calendar)
        let eventRecords = upsertedEvents.map(EventRecord.init(from:))
        try await databaseManager.dbWriter.write { db in
            if deleteNonDirtyBeforeCommit {
                try db.execute(
                    sql: "DELETE FROM events WHERE calendar_id = ? AND is_dirty = 0",
                    arguments: [calendar.id.uuidString]
                )
            }

            for deletedID in deletedEventIDs {
                try db.execute(
                    sql: "DELETE FROM events WHERE id = ? OR recurring_master_id = ?",
                    arguments: [deletedID.uuidString, deletedID.uuidString]
                )
            }

            for record in eventRecords {
                try record.save(db)
            }

            for (eventID, attendees) in attendeesByEventID {
                try db.execute(
                    sql: "DELETE FROM event_attendees WHERE event_id = ?",
                    arguments: [eventID.uuidString]
                )
                for attendee in attendees {
                    try EventAttendeeRecord(from: attendee).save(db)
                }
            }

            for attendee in recentAttendees {
                let normalized = attendee.email.lowercased()
                try db.execute(
                    sql: """
                        INSERT INTO recent_attendees (email, display_name, last_seen_at, use_count)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT(email) DO UPDATE SET
                            display_name = COALESCE(excluded.display_name, recent_attendees.display_name),
                            last_seen_at = MAX(recent_attendees.last_seen_at, excluded.last_seen_at),
                            use_count = recent_attendees.use_count + 1
                    """,
                    arguments: [
                        normalized,
                        attendee.displayName,
                        attendee.lastSeenAt.timeIntervalSince1970,
                        attendee.useCount
                    ]
                )
            }

            try calendarRecord.save(db)
        }
    }

    public func deleteMutation(id: Int64) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM pending_mutations WHERE id = ?", arguments: [id])
        }
    }

    public func countPendingMutations(accountID: UUID) async throws -> Int {
        try await databaseManager.dbWriter.read { db in
            try PendingMutationRecord
                .filter(Column("account_id") == accountID.uuidString)
                .fetchCount(db)
        }
    }

    // MARK: - Attendees & Autocomplete

    public func replaceAttendees(_ attendees: [EventAttendee], forEventID eventID: UUID) async throws {
        let records = attendees.map(EventAttendeeRecord.init(from:))
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM event_attendees WHERE event_id = ?", arguments: [eventID.uuidString])
            for record in records {
                try record.save(db)
            }
        }
    }

    public func fetchAttendees(forEventID eventID: UUID) async throws -> [EventAttendee] {
        try await databaseManager.dbWriter.read { db in
            try EventAttendeeRecord
                .filter(Column("event_id") == eventID.uuidString)
                .order(Column("is_organizer").desc, Column("email").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func upsertRecentAttendees(_ attendees: [RecentAttendee]) async throws {
        try await databaseManager.dbWriter.write { db in
            for attendee in attendees {
                let normalized = attendee.email.lowercased()
                try db.execute(
                    sql: """
                        INSERT INTO recent_attendees (email, display_name, last_seen_at, use_count)
                        VALUES (?, ?, ?, ?)
                        ON CONFLICT(email) DO UPDATE SET
                            display_name = COALESCE(excluded.display_name, recent_attendees.display_name),
                            last_seen_at = MAX(recent_attendees.last_seen_at, excluded.last_seen_at),
                            use_count = recent_attendees.use_count + 1
                    """,
                    arguments: [
                        normalized,
                        attendee.displayName,
                        attendee.lastSeenAt.timeIntervalSince1970,
                        attendee.useCount
                    ]
                )
            }
        }
    }

    public func searchRecentAttendees(prefix: String, limit: Int = 10) async throws -> [RecentAttendee] {
        let pattern = "%\(prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())%"
        return try await databaseManager.dbWriter.read { db in
            try RecentAttendeeRecord
                .fetchAll(
                    db,
                    sql: """
                        SELECT * FROM recent_attendees
                        WHERE LOWER(email) LIKE ? OR LOWER(COALESCE(display_name, '')) LIKE ?
                        ORDER BY use_count DESC, last_seen_at DESC
                        LIMIT ?
                    """,
                    arguments: [pattern, pattern, limit]
                )
                .map { $0.toDomain() }
        }
    }

    // MARK: - Sign-Out & Cache Reset

    /// Atomically removes an account, its cascaded calendars/events/attendees,
    /// and its unlinked `pending_mutations` rows (per `LIFECYCLE_AND_OPERATIONS.md` §4.1).
    public func deleteAccountAndData(accountID: UUID) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM pending_mutations WHERE account_id = ?", arguments: [accountID.uuidString])
            try db.execute(sql: "DELETE FROM accounts WHERE id = ?", arguments: [accountID.uuidString])
        }
    }

    /// Safe cloud cache reset: clears remote calendars/events/pending_mutations while
    /// preserving local/ICS accounts, calendars, and events (per `LIFECYCLE_AND_OPERATIONS.md` §4.2).
    public func resetCloudCache() async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(sql: """
                DELETE FROM pending_mutations
                WHERE account_id IN (SELECT id FROM accounts WHERE provider != 'local')
            """)
            try db.execute(sql: """
                DELETE FROM calendars
                WHERE account_id IN (SELECT id FROM accounts WHERE provider != 'local')
            """)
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
        var calendarArgs: [String] = []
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
        var singleArgs: StatementArguments = [endEpoch, startEpoch]
        singleArgs += StatementArguments(calendarArgs)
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
        var recurringArgs: StatementArguments = [endEpoch, startEpoch]
        recurringArgs += StatementArguments(calendarArgs)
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
