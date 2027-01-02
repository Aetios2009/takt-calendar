import Foundation
import CalendarCore
import GRDB

public enum DebugEventDateFilter: String, CaseIterable, Sendable {
    case upcoming
    case thisMonth
    case allNewestFirst
    case allOldestFirst

    public var displayName: String {
        switch self {
        case .upcoming: return "Upcoming (Today+)"
        case .thisMonth: return "This Month"
        case .allNewestFirst: return "All (newest first)"
        case .allOldestFirst: return "All (oldest first)"
        }
    }
}

public struct DebugEventQuery: Sendable, Equatable {
    public var dateFilter: DebugEventDateFilter
    public var calendarIDs: Set<UUID>?
    public var includeCancelled: Bool
    public var recurringOnly: Bool
    public var searchText: String
    public var referenceDate: Date
    public var limit: Int

    public init(
        dateFilter: DebugEventDateFilter = .upcoming,
        calendarIDs: Set<UUID>? = nil,
        includeCancelled: Bool = false,
        recurringOnly: Bool = false,
        searchText: String = "",
        referenceDate: Date = Date(),
        limit: Int = 500
    ) {
        self.dateFilter = dateFilter
        self.calendarIDs = calendarIDs
        self.includeCancelled = includeCancelled
        self.recurringOnly = recurringOnly
        self.searchText = searchText
        self.referenceDate = referenceDate
        self.limit = limit
    }
}

public struct DebugEventItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let event: Event
    public let sortDate: Date
    public let nextOccurrenceStart: Date?
    public let occurrenceStart: Date?
    public let occurrenceEnd: Date?
    public let isExpandedOccurrence: Bool
    public let isDetachedOverride: Bool

    public init(
        event: Event,
        sortDate: Date,
        nextOccurrenceStart: Date? = nil,
        occurrenceStart: Date? = nil,
        occurrenceEnd: Date? = nil,
        isExpandedOccurrence: Bool = false,
        isDetachedOverride: Bool = false
    ) {
        if let occurrenceStart {
            let epoch = occurrenceStart.timeIntervalSince1970
            let safeSeconds: Int64
            if epoch.isFinite {
                let clamped = max(Double(Int64.min / 2), min(Double(Int64.max / 2), epoch))
                safeSeconds = Int64(clamped)
            } else {
                safeSeconds = 0
            }
            self.id = "\(event.id.uuidString)@\(safeSeconds)"
        } else {
            self.id = event.id.uuidString
        }
        self.event = event
        self.sortDate = sortDate
        self.nextOccurrenceStart = nextOccurrenceStart
        self.occurrenceStart = occurrenceStart
        self.occurrenceEnd = occurrenceEnd
        self.isExpandedOccurrence = isExpandedOccurrence
        self.isDetachedOverride = isDetachedOverride
    }
}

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
            try db.execute(
                sql: """
                    DELETE FROM pending_mutations
                    WHERE entity_type = 'event'
                      AND entity_id IN (SELECT id FROM events WHERE calendar_id = ?)
                """,
                arguments: [id.uuidString]
            )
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
            var idMap: [String: String] = [:]
            for record in records {
                let persistedID = try Self.saveEventRecord(record, idMap: idMap, in: db)
                idMap[record.id] = persistedID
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
        guard limit > 0 else { return [] }
        return try await databaseManager.dbWriter.read { db in
            try EventRecord
                .order(Column("start_timestamp").asc)
                .limit(limit)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func countAllEvents() async throws -> Int {
        try await databaseManager.dbWriter.read { db in
            try EventRecord.fetchCount(db)
        }
    }

    public func fetchDebugEventItems(
        query: DebugEventQuery,
        calendarTitlesByID: [UUID: String] = [:]
    ) async throws -> (items: [DebugEventItem], totalCount: Int) {
        try await databaseManager.dbWriter.read { db in
            let totalCount = try EventRecord.fetchCount(db)
            if let calendarIDs = query.calendarIDs, calendarIDs.isEmpty {
                return ([], totalCount)
            }

            let cal = Calendar.current
            let yesterdayStart = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: query.referenceDate))
                ?? query.referenceDate.addingTimeInterval(-86_400)
            let monthInterval = cal.dateInterval(of: .month, for: query.referenceDate)
                ?? DateInterval(start: yesterdayStart, duration: 30 * 86_400)

            var whereClauses: [String] = []
            var stringArgs: [String] = []
            var doubleArgs: [Double] = []

            if let calendarIDs = query.calendarIDs {
                let placeholders = Array(repeating: "?", count: calendarIDs.count).joined(separator: ", ")
                whereClauses.append("calendar_id IN (\(placeholders))")
                stringArgs.append(contentsOf: calendarIDs.map(\.uuidString))
            }

            if query.recurringOnly {
                whereClauses.append("(rrule IS NOT NULL OR recurring_master_id IS NOT NULL)")
            }

            switch query.dateFilter {
            case .upcoming:
                whereClauses.append(
                    "(end_timestamp >= ? OR (rrule IS NOT NULL AND (recurrence_end_timestamp IS NULL OR recurrence_end_timestamp >= ?)))"
                )
                doubleArgs.append(yesterdayStart.timeIntervalSince1970)
                doubleArgs.append(yesterdayStart.timeIntervalSince1970)
            case .thisMonth:
                whereClauses.append(
                    "((start_timestamp < ? AND end_timestamp > ?) OR " +
                        "(rrule IS NOT NULL AND start_timestamp < ? AND " +
                        "(recurrence_end_timestamp IS NULL OR recurrence_end_timestamp >= ?)))"
                )
                doubleArgs.append(monthInterval.end.timeIntervalSince1970)
                doubleArgs.append(monthInterval.start.timeIntervalSince1970)
                doubleArgs.append(monthInterval.end.timeIntervalSince1970)
                doubleArgs.append(monthInterval.start.timeIntervalSince1970)
            case .allNewestFirst, .allOldestFirst:
                break
            }

            let whereSQL = whereClauses.isEmpty ? "" : "WHERE " + whereClauses.joined(separator: " AND ")
            let orderSQL: String
            switch query.dateFilter {
            case .allNewestFirst:
                orderSQL = "ORDER BY start_timestamp DESC"
            case .allOldestFirst, .upcoming, .thisMonth:
                orderSQL = "ORDER BY start_timestamp ASC"
            }

            let sql = "SELECT * FROM events \(whereSQL) \(orderSQL)"
            var args = StatementArguments()
            // Bind args in the exact order clauses were added: string calendarIDs first, then double timestamps.
            args += StatementArguments(stringArgs)
            args += StatementArguments(doubleArgs)

            let rawEvents = try EventRecord
                .fetchAll(db, sql: sql, arguments: args)
                .compactMap { $0.toDomain() }

            // Load ALL overrides/exceptions (including cancelled or rescheduled outside the SQL date window)
            // for every recurring master in `rawEvents` so recurrence expansion is 100% accurate.
            let masterEvents = rawEvents.filter { $0.rrule != nil && $0.status != .cancelled }
            var overridesByMaster: [UUID?: [Event]] = [:]
            if !masterEvents.isEmpty {
                let masterIDs = masterEvents.map { $0.id.uuidString }
                let placeholders = Array(repeating: "?", count: masterIDs.count).joined(separator: ", ")
                let allOverrides = try EventRecord
                    .fetchAll(
                        db,
                        sql: "SELECT * FROM events WHERE recurring_master_id IN (\(placeholders))",
                        arguments: StatementArguments(masterIDs)
                    )
                    .compactMap { $0.toDomain() }
                overridesByMaster = Dictionary(grouping: allOverrides, by: { $0.recurringMasterID })
            }

            let trimmedSearch = query.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchesSearch: (Event) -> Bool = { event in
                guard !trimmedSearch.isEmpty else { return true }
                let calTitle = calendarTitlesByID[event.calendarID] ?? ""
                let haystack = [event.title, event.notes ?? "", event.location ?? "", calTitle]
                    .joined(separator: " ")
                    .lowercased()
                return haystack.contains(trimmedSearch)
            }

            var items: [DebugEventItem] = []
            items.reserveCapacity(min(rawEvents.count, query.limit))

            switch query.dateFilter {
            case .upcoming, .thisMonth:
                let expandStart: Date
                let expandEnd: Date
                let lookaheadEnd: Date
                let perMasterCap: Int

                if query.dateFilter == .upcoming {
                    expandStart = yesterdayStart
                    expandEnd = cal.date(byAdding: .day, value: 30, to: yesterdayStart)
                        ?? yesterdayStart.addingTimeInterval(30 * 86_400)
                    lookaheadEnd = cal.date(byAdding: .year, value: 1, to: yesterdayStart)
                        ?? yesterdayStart.addingTimeInterval(365 * 86_400)
                    perMasterCap = 14
                } else {
                    expandStart = monthInterval.start
                    expandEnd = monthInterval.end
                    lookaheadEnd = monthInterval.end
                    perMasterCap = 62
                }
                let primaryWindow = DateInterval(start: expandStart, end: expandEnd)
                let fallbackWindow = DateInterval(start: expandStart, end: lookaheadEnd)

                var emittedOverrideIDs: Set<UUID> = []

                for event in rawEvents {
                    if event.status == .cancelled {
                        if query.includeCancelled && matchesSearch(event) {
                            items.append(DebugEventItem(event: event, sortDate: event.startDate))
                        }
                        continue
                    }

                    if event.rrule != nil {
                        let overrides = overridesByMaster[event.id] ?? []
                        var expanded = RecurrenceEngine.expand(
                            master: event,
                            in: primaryWindow,
                            overrides: overrides
                        )
                        if expanded.isEmpty && query.dateFilter == .upcoming {
                            // Keep future recurring series (e.g. birthdays >30 days away) discoverable
                            // while skipping exhausted/fully-cancelled masters.
                            if let nextOnly = RecurrenceEngine.expand(
                                master: event,
                                in: fallbackWindow,
                                overrides: overrides
                            ).first {
                                expanded = [nextOnly]
                            }
                        }
                        for occ in expanded.prefix(perMasterCap) {
                            let targetEvent = occ.masterEvent
                            if occ.isDetachedOverride {
                                emittedOverrideIDs.insert(targetEvent.id)
                            }
                            guard matchesSearch(targetEvent) else { continue }
                            items.append(
                                DebugEventItem(
                                    event: targetEvent,
                                    sortDate: occ.occurrenceStart,
                                    nextOccurrenceStart: occ.occurrenceStart,
                                    occurrenceStart: occ.occurrenceStart,
                                    occurrenceEnd: occ.occurrenceEnd,
                                    isExpandedOccurrence: true,
                                    isDetachedOverride: occ.isDetachedOverride
                                )
                            )
                        }
                        continue
                    }

                    if event.recurringMasterID != nil {
                        // Detached overrides are normally emitted during master expansion above;
                        // emit here only if their master wasn't in `rawEvents`.
                        if let masterID = event.recurringMasterID,
                           overridesByMaster[masterID] != nil || emittedOverrideIDs.contains(event.id) {
                            continue
                        }
                    }

                    guard matchesSearch(event) else { continue }
                    items.append(DebugEventItem(event: event, sortDate: event.startDate))
                }

            case .allNewestFirst, .allOldestFirst:
                for event in rawEvents {
                    if !query.includeCancelled && event.status == .cancelled {
                        continue
                    }
                    guard matchesSearch(event) else { continue }
                    items.append(DebugEventItem(event: event, sortDate: event.startDate))
                }
            }

            switch query.dateFilter {
            case .upcoming, .thisMonth, .allOldestFirst:
                items.sort { $0.sortDate < $1.sortDate }
            case .allNewestFirst:
                items.sort { $0.sortDate > $1.sortDate }
            }

            if items.count > query.limit {
                items = Array(items.prefix(query.limit))
            }

            return (items, totalCount)
        }
    }

    /// Deletes an event and any child overrides/exceptions linked via `recurring_master_id`.
    public func deleteEvent(id: UUID) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM events WHERE id = ? OR recurring_master_id = ?",
                arguments: [id.uuidString, id.uuidString]
            )
        }
    }

    /// Deletes only the single event row matching `id` without cascading to child
    /// overrides or exceptions that share `recurring_master_id`.
    public func deleteSingleEventRow(id: UUID) async throws {
        try await databaseManager.dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM events WHERE id = ?",
                arguments: [id.uuidString]
            )
        }
    }

    public func fetchOccurrences(
        in window: DateInterval,
        calendarIDs: Set<UUID>? = nil
    ) async throws -> [EventOccurrence] {
        if let calendarIDs, calendarIDs.isEmpty {
            return []
        }
        return try await databaseManager.dbWriter.read { db in
            try Self.queryOccurrences(db: db, in: window, calendarIDs: calendarIDs)
        }
    }

    public func observeOccurrences(
        in window: DateInterval,
        calendarIDs: Set<UUID>? = nil
    ) -> AsyncThrowingStream<[EventOccurrence], Error> {
        if let calendarIDs, calendarIDs.isEmpty {
            return AsyncThrowingStream { continuation in
                continuation.yield([])
                continuation.finish()
            }
        }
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
                } catch is CancellationError {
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

    /// Observes occurrences in `window`, emitting the initial snapshot immediately
    /// and coalescing rapid subsequent database writes across `debounce`.
    public func observeOccurrences(
        in window: DateInterval,
        calendarIDs: Set<UUID>? = nil,
        debounce: Duration
    ) -> AsyncThrowingStream<[EventOccurrence], Error> {
        if let calendarIDs, calendarIDs.isEmpty {
            return AsyncThrowingStream { continuation in
                continuation.yield([])
                continuation.finish()
            }
        }
        let observation = ValueObservation.tracking { db in
            try Self.queryOccurrences(db: db, in: window, calendarIDs: calendarIDs)
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                var debounceTask: Task<Void, Never>?
                var emittedInitial = false
                do {
                    for try await occurrences in observation.values(in: databaseManager.dbWriter) {
                        if !emittedInitial || debounce <= .zero {
                            emittedInitial = true
                            continuation.yield(occurrences)
                        } else {
                            debounceTask?.cancel()
                            debounceTask = Task {
                                do {
                                    try await Task.sleep(for: debounce)
                                    continuation.yield(occurrences)
                                } catch {
                                    // Cancelled by a newer emission or stream termination.
                                }
                            }
                        }
                    }
                    debounceTask?.cancel()
                    continuation.finish()
                } catch is CancellationError {
                    debounceTask?.cancel()
                    continuation.finish()
                } catch {
                    debounceTask?.cancel()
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
        guard limit > 0 else { return [] }
        let ftsQuery = Self.makeFTS5Query(from: query)
        guard !ftsQuery.isEmpty else { return [] }

        return try await databaseManager.dbWriter.read { db in
            let sql = """
                SELECT events.*
                FROM events
                JOIN events_fts ON events_fts.rowid = events.rowid
                WHERE events_fts MATCH ?
                  AND events.status != 'cancelled'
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
                .order(Column("created_at").asc, Column("id").asc)
                .fetchAll(db)
                .compactMap { $0.toDomain() }
        }
    }

    public func fetchAllPendingMutations() async throws -> [PendingMutation] {
        try await databaseManager.dbWriter.read { db in
            try PendingMutationRecord
                .order(Column("created_at").asc, Column("id").asc)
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

            var idMap: [String: String] = [:]
            var skippedDirtyIDs: Set<String> = []
            for record in eventRecords {
                let effectiveRecord: EventRecord
                if let masterID = record.recurringMasterID, let remappedMaster = idMap[masterID] {
                    var copy = record
                    copy.recurringMasterID = remappedMaster
                    effectiveRecord = copy
                } else {
                    effectiveRecord = record
                }

                // Never clobber local uncommitted edits (`is_dirty = 1`) during a server sync pull.
                if !effectiveRecord.isDirty {
                    if let dirtyID = try Self.existingDirtyEventID(matching: effectiveRecord, in: db) {
                        idMap[record.id] = dirtyID
                        skippedDirtyIDs.insert(dirtyID)
                        continue
                    }
                }

                let persistedID = try Self.saveEventRecord(effectiveRecord, idMap: idMap, in: db)
                idMap[record.id] = persistedID
            }

            for (eventID, attendees) in attendeesByEventID {
                let effectiveEventID = idMap[eventID.uuidString] ?? eventID.uuidString
                if skippedDirtyIDs.contains(effectiveEventID) {
                    continue
                }
                try db.execute(
                    sql: "DELETE FROM event_attendees WHERE event_id = ?",
                    arguments: [effectiveEventID]
                )
                for attendee in attendees {
                    var record = EventAttendeeRecord(from: attendee)
                    record.eventID = effectiveEventID
                    try record.save(db)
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
                            last_seen_at = MAX(recent_attendees.last_seen_at, excluded.last_seen_at)
                    """,
                    arguments: [
                        normalized,
                        attendee.displayName,
                        attendee.lastSeenAt.timeIntervalSince1970,
                        attendee.useCount
                    ]
                )
            }

            if deleteNonDirtyBeforeCommit {
                try db.execute(
                    sql: """
                        UPDATE events
                        SET recurring_master_id = NULL
                        WHERE calendar_id = ?
                          AND is_dirty = 1
                          AND recurring_master_id IS NOT NULL
                          AND recurring_master_id NOT IN (SELECT id FROM events)
                    """,
                    arguments: [calendar.id.uuidString]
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

    public func fetchAttendees(forEventIDs eventIDs: [UUID]) async throws -> [UUID: [EventAttendee]] {
        let uniqueIDs = Array(Set(eventIDs)).map(\.uuidString)
        guard !uniqueIDs.isEmpty else { return [:] }

        return try await databaseManager.dbWriter.read { db in
            var grouped: [UUID: [EventAttendee]] = [:]
            let chunkSize = 500
            for start in stride(from: 0, to: uniqueIDs.count, by: chunkSize) {
                let chunk = Array(uniqueIDs[start..<min(start + chunkSize, uniqueIDs.count)])
                let placeholders = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
                let sql = """
                    SELECT * FROM event_attendees
                    WHERE event_id IN (\(placeholders))
                    ORDER BY event_id ASC, is_organizer DESC, email ASC
                """
                let records = try EventAttendeeRecord.fetchAll(db, sql: sql, arguments: StatementArguments(chunk))
                for attendee in records.compactMap({ $0.toDomain() }) {
                    grouped[attendee.eventID, default: []].append(attendee)
                }
            }
            return grouped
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
        guard limit > 0 else { return [] }
        let sanitized = prefix.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pattern = "%\(sanitized)%"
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

    /// Returns the ID of an existing dirty (`is_dirty = 1`) row matching `record` by
    /// either primary key `id` or `(calendar_id, remote_id)`, so server sync pulls do
    /// not silently overwrite uncommitted local edits.
    private static func existingDirtyEventID(
        matching record: EventRecord,
        in db: Database
    ) throws -> String? {
        if let remoteID = record.remoteID, !remoteID.isEmpty {
            return try String.fetchOne(
                db,
                sql: """
                    SELECT id FROM events
                    WHERE is_dirty = 1
                      AND (id = ? OR (calendar_id = ? AND remote_id = ?))
                    LIMIT 1
                """,
                arguments: [record.id, record.calendarID, remoteID]
            )
        }
        return try String.fetchOne(
            db,
            sql: "SELECT id FROM events WHERE id = ? AND is_dirty = 1 LIMIT 1",
            arguments: [record.id]
        )
    }

    /// Saves an event while deduplicating on `(calendar_id, remote_id)` so re-syncing
    /// under a different generated UUID updates the existing row in place instead of
    /// duplicating it or cascading away attendees, links, and child overrides.
    private static func saveEventRecord(
        _ record: EventRecord,
        idMap: [String: String],
        in db: Database
    ) throws -> String {
        var mutable = record
        if let masterID = mutable.recurringMasterID, let remappedMaster = idMap[masterID] {
            mutable.recurringMasterID = remappedMaster
        }
        if let remoteID = mutable.remoteID, !remoteID.isEmpty {
            if let existingID = try String.fetchOne(
                db,
                sql: """
                    SELECT id FROM events
                    WHERE calendar_id = ? AND remote_id = ? AND id != ?
                    LIMIT 1
                """,
                arguments: [mutable.calendarID, remoteID, mutable.id]
            ), existingID != mutable.recurringMasterID {
                mutable.id = existingID
            }
        }
        try mutable.save(db)
        return mutable.id
    }

    private static func queryOccurrences(
        db: Database,
        in window: DateInterval,
        calendarIDs: Set<UUID>?
    ) throws -> [EventOccurrence] {
        let startEpoch = window.start.timeIntervalSince1970
        let endEpoch = window.end.timeIntervalSince1970
        guard startEpoch.isFinite, endEpoch.isFinite else {
            return []
        }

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
              AND (end_timestamp > ? OR (start_timestamp = end_timestamp AND start_timestamp >= ?))
              \(calendarFilterSQL)
        """
        var singleArgs: StatementArguments = [endEpoch, startEpoch, startEpoch]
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

        var loadedMasterIDs: Set<UUID> = []
        if !masters.isEmpty {
            loadedMasterIDs = Set(masters.map(\.id))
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

        // 3. Orphan/rescheduled overrides intersecting `window` whose master wasn't loaded above
        // (e.g., master's recurrence ended before `window.start`, or override was pulled in after master sync).
        let overrideWindowSQL = """
            SELECT * FROM events
            WHERE recurring_master_id IS NOT NULL
              AND status != 'cancelled'
              AND start_timestamp < ?
              AND (end_timestamp > ? OR (start_timestamp = end_timestamp AND start_timestamp >= ?))
              \(calendarFilterSQL)
        """
        var overrideWindowArgs: StatementArguments = [endEpoch, startEpoch, startEpoch]
        overrideWindowArgs += StatementArguments(calendarArgs)
        let windowOverrides = try EventRecord
            .fetchAll(db, sql: overrideWindowSQL, arguments: overrideWindowArgs)
            .compactMap { $0.toDomain() }
        for override in windowOverrides {
            if let masterID = override.recurringMasterID, loadedMasterIDs.contains(masterID) {
                continue
            }
            occurrences.append(
                EventOccurrence(
                    masterEvent: override,
                    occurrenceStart: override.startDate,
                    occurrenceEnd: override.endDate,
                    isDetachedOverride: true
                )
            )
        }

        return occurrences.sorted { $0.occurrenceStart < $1.occurrenceStart }
    }

    static func makeFTS5Query(from raw: String) -> String {
        let cleaned = raw.unicodeScalars.filter { $0.value != 0 && ($0.value >= 0x20 || $0 == "\t" || $0 == "\n" || $0 == "\r") }
        let tokens = String(String.UnicodeScalarView(cleaned))
            .split(whereSeparator: \.isWhitespace)
            .compactMap { token -> String? in
                let stripped = String(token).replacingOccurrences(of: "\"", with: "")
                guard !stripped.isEmpty,
                      stripped.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else {
                    return nil
                }
                return "\"\(stripped)\"*"
            }
        return tokens.joined(separator: " ")
    }
}
