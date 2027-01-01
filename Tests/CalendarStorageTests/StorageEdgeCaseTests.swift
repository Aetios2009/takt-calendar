import Foundation
import GRDB
import Testing
@testable import CalendarCore
@testable import CalendarStorage

@Suite("CalendarStorage Edge Cases, Migrations & Integrity Tests")
struct StorageEdgeCaseTests {
    private func makeTempDBURL(subdir: String? = nil) -> URL {
        var base = FileManager.default.temporaryDirectory
            .appendingPathComponent("takt-storage-edge-\(UUID().uuidString)", isDirectory: true)
        if let subdir {
            base = base.appendingPathComponent(subdir, isDirectory: true)
        }
        return base.appendingPathComponent("calendar.sqlite")
    }

    private func makeInMemoryStore() async throws -> (DatabaseManager, EventStore, Account, CalendarSource) {
        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Primary Google", emailOrHandle: "user@example.com")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Work", isPrimary: true, syncToken: "tok-1")
        try await store.saveCalendar(cal)
        return (db, store, account, cal)
    }

    @Test("File-backed DatabaseManager creates missing directories and sets WAL, FK, synchronous, busy_timeout")
    func databaseManagerPragmasAndDirectoryCreation() async throws {
        let dbURL = makeTempDBURL(subdir: "nested/dir/db")
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()) }

        #expect(!FileManager.default.fileExists(atPath: dbURL.deletingLastPathComponent().path))
        let manager = try DatabaseManager(path: dbURL.path)
        #expect(FileManager.default.fileExists(atPath: dbURL.path))

        let pragmas = try await manager.dbWriter.read { db in
            let journal = try String.fetchOne(db, sql: "PRAGMA journal_mode")
            let fk = try Int.fetchOne(db, sql: "PRAGMA foreign_keys")
            let busy = try Int.fetchOne(db, sql: "PRAGMA busy_timeout")
            return (journal, fk, busy)
        }
        let writerPragmas = try await manager.dbWriter.write { db in
            let synchronous = try Int.fetchOne(db, sql: "PRAGMA synchronous")
            let busy = try Int.fetchOne(db, sql: "PRAGMA busy_timeout")
            return (synchronous, busy)
        }

        #expect(pragmas.0?.lowercased() == "wal")
        #expect(pragmas.1 == 1)
        #expect((pragmas.2 ?? 0) >= 5000)
        #expect(writerPragmas.0 == 1) // NORMAL = 1
        #expect(writerPragmas.1 == 5000)
    }

    @Test("Additive v4 migration upgrades an existing v3 database without data loss and indexes hot queries")
    func additiveMigrationAndQueryPlans() async throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: dbURL.path, configuration: config)
        try CalendarMigrations.migrator.migrate(pool, upTo: "v3_google_and_invites")

        let accountID = UUID()
        let calID = UUID()
        let eventID = UUID()
        let now = Date(timeIntervalSince1970: 1_798_761_600)

        try await pool.write { db in
            try db.execute(
                sql: "INSERT INTO accounts (id, provider, display_name, is_enabled, created_at) VALUES (?, 'google', 'Legacy', 1, ?)",
                arguments: [accountID.uuidString, now.timeIntervalSince1970]
            )
            try db.execute(
                sql: "INSERT INTO calendars (id, account_id, remote_id, title, color_hex) VALUES (?, ?, 'r-cal', 'Main', '#0A84FF')",
                arguments: [calID.uuidString, accountID.uuidString]
            )
            try db.execute(
                sql: """
                    INSERT INTO events (id, calendar_id, remote_id, title, start_timestamp, end_timestamp, timezone_id, updated_at)
                    VALUES (?, ?, 'legacy-evt', 'Legacy Event', ?, ?, 'UTC', ?)
                """,
                arguments: [eventID.uuidString, calID.uuidString, now.timeIntervalSince1970, now.timeIntervalSince1970 + 3600, now.timeIntervalSince1970]
            )
            try db.execute(
                sql: """
                    INSERT INTO pending_mutations (account_id, entity_type, entity_id, operation, payload_json, created_at)
                    VALUES (?, 'event', ?, 'update', '{}', ?)
                """,
                arguments: [accountID.uuidString, eventID.uuidString, now.timeIntervalSince1970]
            )
        }

        // Now reopen through DatabaseManager, which runs remaining additive migrations (v4).
        let manager = try DatabaseManager(path: dbURL.path)
        let store = EventStore(databaseManager: manager)

        #expect(try await store.fetchEvent(id: eventID)?.title == "Legacy Event")
        #expect(try await store.countPendingMutations(accountID: accountID) == 1)

        let plans = try await manager.dbWriter.read { db -> [String: String] in
            func explain(_ sql: String, _ args: StatementArguments = []) throws -> String {
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN \(sql)", arguments: args)
                    .compactMap { $0["detail"] as String? }
                    .joined(separator: " | ")
            }
            return [
                "range": try explain(
                    "SELECT * FROM events WHERE calendar_id = ? AND start_timestamp < ? AND end_timestamp > ?",
                    [calID.uuidString, now.timeIntervalSince1970 + 7200, now.timeIntervalSince1970]
                ),
                "recurring": try explain(
                    "SELECT * FROM events WHERE rrule IS NOT NULL AND calendar_id = ? AND recurrence_end_timestamp >= ?",
                    [calID.uuidString, now.timeIntervalSince1970]
                ),
                "master": try explain(
                    "SELECT * FROM events WHERE recurring_master_id = ?",
                    [eventID.uuidString]
                ),
                "remote": try explain(
                    "SELECT * FROM events WHERE calendar_id = ? AND remote_id = ?",
                    [calID.uuidString, "legacy-evt"]
                ),
                "icalUID": try explain(
                    "SELECT * FROM events WHERE ical_uid = ?",
                    ["uid-123"]
                ),
                "attendees": try explain(
                    "SELECT * FROM event_attendees WHERE event_id = ?",
                    [eventID.uuidString]
                ),
                "mutations": try explain(
                    "SELECT * FROM pending_mutations WHERE account_id = ? ORDER BY created_at ASC, id ASC",
                    [accountID.uuidString]
                ),
                "mutationsEntity": try explain(
                    "SELECT * FROM pending_mutations WHERE entity_id = ?",
                    [eventID.uuidString]
                )
            ]
        }

        #expect(plans["range"]?.contains("idx_events_range") == true)
        #expect(plans["recurring"]?.contains("idx_events_recurring_end") == true)
        #expect(plans["master"]?.contains("idx_events_recurring_master_id") == true)
        #expect(plans["remote"]?.contains("idx_events_calendar_remote_unique") == true || plans["remote"]?.contains("idx_events_remote") == true)
        #expect(plans["icalUID"]?.contains("idx_events_ical_uid") == true)
        #expect(plans["attendees"]?.contains("sqlite_autoindex_event_attendees") == true)
        #expect(plans["mutations"]?.contains("idx_pending_mutations_account_created") == true)
        #expect(plans["mutations"]?.contains("USE TEMP B-TREE") == false)
        #expect(plans["mutationsEntity"]?.contains("idx_pending_mutations_entity_id") == true)
    }

    @Test("v4 migration deduplicates legacy (calendar_id, remote_id) rows, preserves dirty winner, and enforces uniqueness")
    func v4DeduplicatesLegacyDuplicatesAndEnforcesUniqueIndex() async throws {
        let dbURL = makeTempDBURL()
        defer { try? FileManager.default.removeItem(at: dbURL.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
        }
        let pool = try DatabasePool(path: dbURL.path, configuration: config)
        try CalendarMigrations.migrator.migrate(pool, upTo: "v3_google_and_invites")

        let accountID = UUID()
        let calID = UUID()
        let loserID = UUID()
        let winnerID = UUID()
        let childID = UUID()
        let now = Date(timeIntervalSince1970: 1_798_761_600)

        try await pool.write { db in
            try db.execute(
                sql: "INSERT INTO accounts (id, provider, display_name, is_enabled, created_at) VALUES (?, 'google', 'Legacy', 1, ?)",
                arguments: [accountID.uuidString, now.timeIntervalSince1970]
            )
            try db.execute(
                sql: "INSERT INTO calendars (id, account_id, remote_id, title, color_hex) VALUES (?, ?, 'r-cal', 'Main', '#0A84FF')",
                arguments: [calID.uuidString, accountID.uuidString]
            )
            try db.execute(
                sql: """
                    INSERT INTO events (id, calendar_id, remote_id, title, start_timestamp, end_timestamp, timezone_id, updated_at, is_dirty)
                    VALUES (?, ?, 'dup-remote', 'Stale Clean Copy', ?, ?, 'UTC', ?, 0)
                """,
                arguments: [loserID.uuidString, calID.uuidString, now.timeIntervalSince1970, now.timeIntervalSince1970 + 3600, now.timeIntervalSince1970]
            )
            try db.execute(
                sql: """
                    INSERT INTO events (id, calendar_id, remote_id, title, start_timestamp, end_timestamp, timezone_id, updated_at, is_dirty)
                    VALUES (?, ?, 'dup-remote', 'Dirty Local Edit', ?, ?, 'UTC', ?, 1)
                """,
                arguments: [winnerID.uuidString, calID.uuidString, now.timeIntervalSince1970, now.timeIntervalSince1970 + 3600, now.timeIntervalSince1970 - 10]
            )
            try db.execute(
                sql: """
                    INSERT INTO events (
                        id, calendar_id, remote_id, title, start_timestamp, end_timestamp,
                        timezone_id, recurring_master_id, updated_at
                    )
                    VALUES (?, ?, 'dup-child', 'Child Override', ?, ?, 'UTC', ?, ?)
                """,
                arguments: [
                    childID.uuidString, calID.uuidString,
                    now.timeIntervalSince1970 + 86_400, now.timeIntervalSince1970 + 90_000,
                    loserID.uuidString, now.timeIntervalSince1970
                ]
            )
            try db.execute(
                sql: "INSERT INTO event_attendees (event_id, email) VALUES (?, 'loser@example.com')",
                arguments: [loserID.uuidString]
            )
            try db.execute(
                sql: "INSERT INTO notion_links (event_id, notion_page_id, notion_url, cached_at) VALUES (?, 'p1', 'https://notion.so/p1', ?)",
                arguments: [loserID.uuidString, now.timeIntervalSince1970]
            )
            try db.execute(
                sql: """
                    INSERT INTO pending_mutations (account_id, entity_type, entity_id, operation, payload_json, created_at)
                    VALUES (?, 'event', ?, 'update', '{}', ?)
                """,
                arguments: [accountID.uuidString, loserID.uuidString, now.timeIntervalSince1970]
            )
        }

        let manager = try DatabaseManager(path: dbURL.path)
        let store = EventStore(databaseManager: manager)

        let events = try await store.fetchEvents(calendarID: calID)
        #expect(events.count == 2)
        let winner = try #require(await store.fetchEvent(id: winnerID))
        #expect(winner.title == "Dirty Local Edit")
        #expect(winner.isDirty == true)
        #expect(try await store.fetchEvent(id: loserID) == nil)
        #expect(try await store.fetchEvent(id: childID)?.recurringMasterID == winnerID)
        #expect(try await store.fetchAttendees(forEventID: winnerID).map(\.email) == ["loser@example.com"])

        let linkEntity = try await manager.dbWriter.read { db in
            try String.fetchOne(db, sql: "SELECT event_id FROM notion_links WHERE notion_page_id = 'p1'")
        }
        let mutEntity = try await manager.dbWriter.read { db in
            try String.fetchOne(db, sql: "SELECT entity_id FROM pending_mutations LIMIT 1")
        }
        #expect(linkEntity == winnerID.uuidString)
        #expect(mutEntity == winnerID.uuidString)

        // Direct raw SQL duplicate insert must fail because of the partial UNIQUE index.
        do {
            try await manager.dbWriter.write { db in
                try db.execute(
                    sql: """
                        INSERT INTO events (id, calendar_id, remote_id, title, start_timestamp, end_timestamp, timezone_id, updated_at)
                        VALUES (?, ?, 'dup-remote', 'Illegal Duplicate', ?, ?, 'UTC', ?)
                    """,
                    arguments: [UUID().uuidString, calID.uuidString, now.timeIntervalSince1970, now.timeIntervalSince1970 + 1800, now.timeIntervalSince1970]
                )
            }
            Issue.record("Expected UNIQUE constraint violation for duplicate (calendar_id, remote_id)")
        } catch {
            // Expected SQLite UNIQUE constraint failure.
        }
    }

    @Test("deleteAccountAndData and deleteCalendar cascade cleanly and allow clean re-add")
    func cascadeDeleteAndReAdd() async throws {
        let (db, store, accountA, calA1) = try await makeInMemoryStore()
        let calA2 = CalendarSource(accountID: accountA.id, remoteID: "secondary", title: "Side")
        try await store.saveCalendar(calA2)

        let accountB = Account(provider: .google, displayName: "Other Google", emailOrHandle: "other@example.com")
        try await store.saveAccount(accountB)
        let calB = CalendarSource(accountID: accountB.id, remoteID: "b-primary", title: "Other Work")
        try await store.saveCalendar(calB)

        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 2, day: 1, hour: 10, in: "UTC"))
        let evtA1 = Event(calendarID: calA1.id, remoteID: "a1", title: "Alpha Meeting", startDate: t0, endDate: t0.addingTimeInterval(3600), timeZoneID: "UTC")
        let evtA1Override = Event(
            calendarID: calA1.id,
            remoteID: "a1-ovr",
            title: "Alpha Override",
            startDate: t0.addingTimeInterval(86_400),
            endDate: t0.addingTimeInterval(90_000),
            timeZoneID: "UTC",
            recurringMasterID: evtA1.id,
            recurrenceID: t0.addingTimeInterval(86_400)
        )
        let evtA2 = Event(calendarID: calA2.id, remoteID: "a2", title: "Beta Meeting", startDate: t0, endDate: t0.addingTimeInterval(3600), timeZoneID: "UTC")
        let evtB = Event(calendarID: calB.id, remoteID: "b1", title: "Gamma Meeting", startDate: t0, endDate: t0.addingTimeInterval(3600), timeZoneID: "UTC")
        try await store.upsertEvents([evtA1, evtA1Override, evtA2, evtB])

        try await store.replaceAttendees([EventAttendee(eventID: evtA1.id, email: "guest@example.com")], forEventID: evtA1.id)
        try await db.dbWriter.write { db in
            try db.execute(
                sql: "INSERT INTO notion_links (event_id, notion_page_id, notion_url, cached_at) VALUES (?, 'p1', 'https://notion.so/p1', ?)",
                arguments: [evtA1.id.uuidString, t0.timeIntervalSince1970]
            )
        }
        try await store.enqueueMutation(
            PendingMutation(accountID: accountA.id, entityID: evtA1.id, operation: .update, payloadJSON: "{}", createdAt: t0)
        )
        try await store.enqueueMutation(
            PendingMutation(accountID: accountA.id, entityID: evtA2.id, operation: .update, payloadJSON: "{}", createdAt: t0.addingTimeInterval(1))
        )
        try await store.enqueueMutation(
            PendingMutation(accountID: accountB.id, entityID: evtB.id, operation: .update, payloadJSON: "{}", createdAt: t0)
        )

        // Delete calA1 only: its events, attendees, notion links, FTS rows, and event mutation vanish; calA2 and accountB remain.
        try await store.deleteCalendar(id: calA1.id)
        #expect(try await store.fetchEvent(id: evtA1.id) == nil)
        #expect(try await store.fetchEvent(id: evtA1Override.id) == nil)
        #expect(try await store.fetchAttendees(forEventID: evtA1.id).isEmpty)
        #expect(try await store.searchEvents(query: "Alpha").isEmpty)
        #expect(try await store.countPendingMutations(accountID: accountA.id) == 1)
        #expect(try await store.fetchEvent(id: evtA2.id) != nil)
        let notionCountAfterCalDelete = try await db.dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM notion_links WHERE event_id = ?", arguments: [evtA1.id.uuidString])
        }
        #expect(notionCountAfterCalDelete == 0)

        // Delete accountA: calA2, evtA2, and remaining pending mutation vanish; accountB remains untouched.
        try await store.deleteAccountAndData(accountID: accountA.id)
        #expect(try await store.fetchAccount(id: accountA.id) == nil)
        #expect(try await store.fetchCalendars(accountID: accountA.id).isEmpty)
        #expect(try await store.fetchEvent(id: evtA2.id) == nil)
        #expect(try await store.countPendingMutations(accountID: accountA.id) == 0)
        #expect(try await store.searchEvents(query: "Beta").isEmpty)
        #expect(try await store.fetchAccount(id: accountB.id) != nil)
        #expect(try await store.fetchEvent(id: evtB.id) != nil)
        #expect(try await store.countPendingMutations(accountID: accountB.id) == 1)

        // Re-adding accountA with the exact same ID starts clean with zero stale rows or FK violations.
        try await store.saveAccount(accountA)
        try await store.saveCalendar(calA1)
        #expect(try await store.fetchEvents(calendarID: calA1.id).isEmpty)
        #expect(try await store.countPendingMutations(accountID: accountA.id) == 0)
    }

    @Test("resetCloudCache wipes remote data while preserving local accounts, calendars, and events")
    func resetCloudCachePreservesLocal() async throws {
        let (_, store, googleAccount, googleCal) = try await makeInMemoryStore()
        let localAccount = Account(provider: .local, displayName: "On My Mac")
        try await store.saveAccount(localAccount)
        let localCal = CalendarSource(accountID: localAccount.id, remoteID: "local-1", title: "Personal", isPrimary: true)
        try await store.saveCalendar(localCal)

        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 3, day: 1, hour: 9, in: "UTC"))
        let cloudEvent = Event(
            calendarID: googleCal.id,
            remoteID: "c1",
            title: "Cloud Standup",
            startDate: t0,
            endDate: t0.addingTimeInterval(1800),
            timeZoneID: "UTC"
        )
        let localEvent = Event(calendarID: localCal.id, remoteID: "l1", title: "Dentist", startDate: t0, endDate: t0.addingTimeInterval(1800), timeZoneID: "UTC")
        try await store.upsertEvents([cloudEvent, localEvent])
        try await store.replaceAttendees([EventAttendee(eventID: cloudEvent.id, email: "boss@example.com")], forEventID: cloudEvent.id)
        try await store.enqueueMutation(
            PendingMutation(accountID: googleAccount.id, entityID: cloudEvent.id, operation: .update, payloadJSON: "{}", createdAt: t0)
        )
        try await store.enqueueMutation(
            PendingMutation(accountID: localAccount.id, entityID: localEvent.id, operation: .create, payloadJSON: "{}", createdAt: t0)
        )

        try await store.resetCloudCache()

        #expect(try await store.fetchAccount(id: googleAccount.id) != nil)
        #expect(try await store.fetchCalendars(accountID: googleAccount.id).isEmpty)
        #expect(try await store.fetchEvent(id: cloudEvent.id) == nil)
        #expect(try await store.fetchAttendees(forEventID: cloudEvent.id).isEmpty)
        #expect(try await store.countPendingMutations(accountID: googleAccount.id) == 0)

        #expect(try await store.fetchAccount(id: localAccount.id) != nil)
        #expect(try await store.fetchCalendars(accountID: localAccount.id).count == 1)
        #expect(try await store.fetchEvent(id: localEvent.id)?.title == "Dentist")
        #expect(try await store.countPendingMutations(accountID: localAccount.id) == 1)
    }

    @Test("upsertEvents deduplicates (calendar_id, remote_id) collisions and preserves fields & links")
    func upsertEventsDeduplicatesRemoteIDAndPreservesMetadata() async throws {
        let (db, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 4, day: 1, hour: 14, in: "UTC"))
        let ex1 = t0.addingTimeInterval(86_400)
        let originalID = UUID()
        let confJSON = #"{"entryPoints":[{"uri":"https://meet.example.com/abc"}]}"#
        let remJSON = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":10}]}"#

        let initial = Event(
            id: originalID,
            calendarID: cal.id,
            remoteID: "shared-remote-1",
            title: "Original Title",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=5",
            exdates: [ex1],
            isDirty: true,
            conferenceJSON: confJSON,
            remindersJSON: remJSON
        )
        try await store.upsertEvents([initial])
        try await store.replaceAttendees([EventAttendee(eventID: originalID, email: "teammate@example.com")], forEventID: originalID)
        try await db.dbWriter.write { db in
            try db.execute(
                sql: "INSERT INTO notion_links (event_id, notion_page_id, notion_url, cached_at) VALUES (?, 'np1', 'https://notion.so/np1', ?)",
                arguments: [originalID.uuidString, t0.timeIntervalSince1970]
            )
        }

        // Re-sync arrives with a brand new UUID for the same (calendar_id, remote_id), marking isDirty = false.
        let replacement = Event(
            id: UUID(),
            calendarID: cal.id,
            remoteID: "shared-remote-1",
            title: "Synced Title",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=5",
            exdates: [ex1],
            isDirty: false,
            conferenceJSON: confJSON,
            remindersJSON: remJSON
        )
        let tempMasterID = replacement.id
        let child = Event(
            calendarID: cal.id,
            remoteID: "shared-remote-1_child",
            title: "Child Override",
            startDate: t0.addingTimeInterval(2 * 86_400),
            endDate: t0.addingTimeInterval(2 * 86_400 + 3600),
            timeZoneID: "UTC",
            recurringMasterID: tempMasterID,
            recurrenceID: t0.addingTimeInterval(2 * 86_400)
        )
        try await store.upsertEvents([replacement, child])

        let calEvents = try await store.fetchEvents(calendarID: cal.id)
        #expect(calEvents.count == 2) // 1 master + 1 child (no duplicate master!)

        let storedMaster = try #require(await store.fetchEvent(calendarID: cal.id, remoteID: "shared-remote-1"))
        #expect(storedMaster.id == originalID)
        #expect(storedMaster.title == "Synced Title")
        #expect(storedMaster.isDirty == false)
        #expect(storedMaster.conferenceJSON == confJSON)
        #expect(storedMaster.remindersJSON == remJSON)
        #expect(storedMaster.exdates == [ex1])
        #expect(try await store.fetchAttendees(forEventID: originalID).count == 1)

        let storedChild = try #require(await store.fetchEvent(calendarID: cal.id, remoteID: "shared-remote-1_child"))
        #expect(storedChild.recurringMasterID == originalID)

        let linkCount = try await db.dbWriter.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM notion_links WHERE event_id = ?", arguments: [originalID.uuidString])
        }
        #expect(linkCount == 1)
    }

    @Test("Corrupted exdates_json decodes defensively and non-finite exdates do not drop valid ones")
    func defensiveExdatesDecodingAndEncoding() async throws {
        let (db, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 5, day: 1, hour: 10, in: "UTC"))
        let validExdate = t0.addingTimeInterval(86_400)

        let eventWithBadDate = Event(
            calendarID: cal.id,
            remoteID: "nan-exdate",
            title: "NaN Safe Series",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=3",
            exdates: [validExdate, Date(timeIntervalSince1970: .nan), Date(timeIntervalSince1970: .infinity)]
        )
        try await store.upsertEvents([eventWithBadDate])
        let loaded = try #require(await store.fetchEvent(id: eventWithBadDate.id))
        #expect(loaded.exdates == [validExdate])

        // Corrupt exdates_json directly in SQLite and verify queries never throw or crash.
        try await db.dbWriter.write { db in
            try db.execute(
                sql: "UPDATE events SET exdates_json = '{not-valid-json' WHERE id = ?",
                arguments: [eventWithBadDate.id.uuidString]
            )
        }
        let window = DateInterval(start: t0, end: t0.addingTimeInterval(4 * 86_400))
        let occs = try await store.fetchOccurrences(in: window, calendarIDs: [cal.id])
        #expect(occs.count == 3)
    }

    @Test("Recurring windows handle infinite vs exhausted series, moved overrides, and cancelled exceptions")
    func recurrenceWindowAndOverrideEdgeCases() async throws {
        let (_, store, _, cal) = try await makeInMemoryStore()

        let infiniteStart = try #require(TimezoneMath.makeDate(year: 2024, month: 1, day: 1, hour: 9, in: "UTC"))
        let infiniteMaster = Event(
            calendarID: cal.id,
            remoteID: "inf-weekly",
            title: "Infinite Weekly",
            startDate: infiniteStart,
            endDate: infiniteStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=WEEKLY"
        )

        let exhaustedStart = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 9, in: "UTC"))
        let exhaustedMaster = Event(
            calendarID: cal.id,
            remoteID: "done-daily",
            title: "Exhausted Daily",
            startDate: exhaustedStart,
            endDate: exhaustedStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=3"
        )

        // Override for an exhausted master moved way forward INTO Jan 2027.
        let movedIntoWindow = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 10, hour: 15, in: "UTC"))
        let overrideFromPast = Event(
            calendarID: cal.id,
            remoteID: "done-daily_moved",
            title: "Rescheduled Past Instance",
            startDate: movedIntoWindow,
            endDate: movedIntoWindow.addingTimeInterval(3600),
            timeZoneID: "UTC",
            recurringMasterID: exhaustedMaster.id,
            recurrenceID: exhaustedStart.addingTimeInterval(86_400)
        )

        // Master starting in Jan 2027 with one slot cancelled and one slot moved OUT to Feb 2027.
        let janSeriesStart = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 4, hour: 11, in: "UTC"))
        let janMaster = Event(
            calendarID: cal.id,
            remoteID: "jan-series",
            title: "Jan Series",
            startDate: janSeriesStart,
            endDate: janSeriesStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=4"
        )
        let janCancelled = Event(
            calendarID: cal.id,
            remoteID: "jan-series_c",
            title: "Jan Series",
            startDate: janSeriesStart.addingTimeInterval(86_400),
            endDate: janSeriesStart.addingTimeInterval(90_000),
            timeZoneID: "UTC",
            recurringMasterID: janMaster.id,
            status: .cancelled,
            recurrenceID: janSeriesStart.addingTimeInterval(86_400)
        )
        let febMovedOut = try #require(TimezoneMath.makeDate(year: 2027, month: 2, day: 20, hour: 16, in: "UTC"))
        let janMovedOutOverride = Event(
            calendarID: cal.id,
            remoteID: "jan-series_m",
            title: "Jan Series (Moved to Feb)",
            startDate: febMovedOut,
            endDate: febMovedOut.addingTimeInterval(3600),
            timeZoneID: "UTC",
            recurringMasterID: janMaster.id,
            recurrenceID: janSeriesStart.addingTimeInterval(2 * 86_400)
        )

        // Master starting AFTER Jan window whose occurrence was pulled earlier INTO Jan window.
        let marStart = try #require(TimezoneMath.makeDate(year: 2027, month: 3, day: 1, hour: 10, in: "UTC"))
        let marMaster = Event(
            calendarID: cal.id,
            remoteID: "mar-series",
            title: "March Series",
            startDate: marStart,
            endDate: marStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=WEEKLY;COUNT=2"
        )
        let pulledIntoJan = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 12, hour: 13, in: "UTC"))
        let marPulledOverride = Event(
            calendarID: cal.id,
            remoteID: "mar-series_early",
            title: "March Instance Pulled Early",
            startDate: pulledIntoJan,
            endDate: pulledIntoJan.addingTimeInterval(3600),
            timeZoneID: "UTC",
            recurringMasterID: marMaster.id,
            recurrenceID: marStart
        )

        try await store.upsertEvents([
            infiniteMaster,
            exhaustedMaster,
            overrideFromPast,
            janMaster,
            janCancelled,
            janMovedOutOverride,
            marMaster,
            marPulledOverride
        ])

        let janStart = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 0, in: "UTC"))
        let janEnd = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 31, hour: 23, minute: 59, in: "UTC"))
        let janOccs = try await store.fetchOccurrences(in: DateInterval(start: janStart, end: janEnd), calendarIDs: [cal.id])

        #expect(janOccs.filter { $0.masterEvent.id == infiniteMaster.id }.count == 4) // Jan 4, 11, 18, 25
        #expect(janOccs.filter { $0.masterEvent.id == exhaustedMaster.id }.isEmpty)
        #expect(janOccs.filter { $0.masterEvent.title == "Rescheduled Past Instance" }.count == 1)
        #expect(janOccs.filter { $0.masterEvent.title == "March Instance Pulled Early" }.count == 1)
        // Jan Series has 4 slots: Jan 4 kept, Jan 5 cancelled, Jan 6 moved to Feb, Jan 7 kept => 2 in Jan.
        #expect(janOccs.filter { $0.masterEvent.id == janMaster.id }.count == 2)
        #expect(janOccs.filter { $0.masterEvent.title == "Jan Series (Moved to Feb)" }.isEmpty)

        let febStart = try #require(TimezoneMath.makeDate(year: 2027, month: 2, day: 1, hour: 0, in: "UTC"))
        let febEnd = try #require(TimezoneMath.makeDate(year: 2027, month: 2, day: 28, hour: 23, minute: 59, in: "UTC"))
        let febOccs = try await store.fetchOccurrences(in: DateInterval(start: febStart, end: febEnd), calendarIDs: [cal.id])
        #expect(febOccs.filter { $0.masterEvent.title == "Jan Series (Moved to Feb)" }.count == 1)
    }

    @Test("Empty calendarIDs short-circuits fetchOccurrences and observeOccurrences without errors")
    func emptyCalendarIDsShortCircuit() async throws {
        let (_, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 6, day: 1, hour: 10, in: "UTC"))
        try await store.upsertEvents([
            Event(calendarID: cal.id, title: "Should Not Appear", startDate: t0, endDate: t0.addingTimeInterval(3600), timeZoneID: "UTC")
        ])

        let window = DateInterval(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(7200))
        let fetched = try await store.fetchOccurrences(in: window, calendarIDs: [])
        #expect(fetched.isEmpty)

        var emissions: [[EventOccurrence]] = []
        for try await batch in store.observeOccurrences(in: window, calendarIDs: []) {
            emissions.append(batch)
        }
        #expect(emissions == [[]])
    }

    @Test("Pending mutations preserve deterministic FIFO order when timestamps match")
    func mutationFIFOOrdering() async throws {
        let (_, store, account, _) = try await makeInMemoryStore()
        let sameTimestamp = Date(timeIntervalSince1970: 1_800_000_000)

        for idx in 1...5 {
            try await store.enqueueMutation(
                PendingMutation(
                    accountID: account.id,
                    entityID: UUID(),
                    operation: .create,
                    payloadJSON: "{\"seq\":\(idx)}",
                    createdAt: sameTimestamp
                )
            )
        }

        let byAccount = try await store.fetchPendingMutations(accountID: account.id)
        let all = try await store.fetchAllPendingMutations()

        let expected = (1...5).map { "{\"seq\":\($0)}" }
        #expect(byAccount.map(\.payloadJSON) == expected)
        #expect(all.map(\.payloadJSON) == expected)
    }

    @Test("updateCalendarVisibility leaves syncToken, isReadOnly, and metadata intact")
    func updateCalendarVisibilityPreservesOtherColumns() async throws {
        let (_, store, account, _) = try await makeInMemoryStore()
        let readOnlyCal = CalendarSource(
            accountID: account.id,
            remoteID: "holidays",
            title: "Holidays",
            colorHex: "#FF453A",
            isVisible: true,
            isReadOnly: true,
            isPrimary: false,
            syncToken: "sync-token-xyz",
            accessRole: .reader
        )
        try await store.saveCalendar(readOnlyCal)

        try await store.updateCalendarVisibility(calendarID: readOnlyCal.id, isVisible: false)
        let updated = try #require(await store.fetchCalendar(id: readOnlyCal.id))

        #expect(updated.isVisible == false)
        #expect(updated.syncToken == "sync-token-xyz")
        #expect(updated.isReadOnly == true)
        #expect(updated.accessRole == .reader)
        #expect(updated.title == "Holidays")
        #expect(updated.colorHex == "#FF453A")
    }

    @Test("commitCalendarSync preserves dirty local edits and does not inflate recent_attendees.use_count")
    func commitCalendarSyncPreservesDirtyAndUseCount() async throws {
        let (_, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 7, day: 1, hour: 10, in: "UTC"))

        let dirtyEvent = Event(
            calendarID: cal.id,
            remoteID: "srv-dirty",
            title: "Local Pending Edit",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            isDirty: true
        )
        let cleanEvent = Event(
            calendarID: cal.id,
            remoteID: "srv-clean",
            title: "Old Server Title",
            startDate: t0.addingTimeInterval(7200),
            endDate: t0.addingTimeInterval(10_800),
            timeZoneID: "UTC",
            isDirty: false
        )
        try await store.upsertEvents([dirtyEvent, cleanEvent])
        try await store.replaceAttendees(
            [EventAttendee(eventID: dirtyEvent.id, email: "local-guest@example.com")],
            forEventID: dirtyEvent.id
        )

        let serverDirtyOverride = Event(
            calendarID: cal.id,
            remoteID: "srv-dirty",
            title: "Stale Server Title",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            isDirty: false
        )
        let serverCleanUpdate = Event(
            id: cleanEvent.id,
            calendarID: cal.id,
            remoteID: "srv-clean",
            title: "Updated Server Title",
            startDate: t0.addingTimeInterval(7200),
            endDate: t0.addingTimeInterval(10_800),
            timeZoneID: "UTC",
            isDirty: false
        )
        let recent = RecentAttendee(email: "sync-contact@example.com", displayName: "Contact", lastSeenAt: t0, useCount: 1)

        // Commit twice to simulate repeated full resyncs.
        for _ in 0..<2 {
            try await store.commitCalendarSync(
                calendar: cal,
                upsertedEvents: [serverDirtyOverride, serverCleanUpdate],
                deletedEventIDs: [],
                attendeesByEventID: [
                    serverDirtyOverride.id: [EventAttendee(eventID: serverDirtyOverride.id, email: "server-guest@example.com")]
                ],
                recentAttendees: [recent],
                deleteNonDirtyBeforeCommit: true
            )
        }

        let storedDirty = try #require(await store.fetchEvent(id: dirtyEvent.id))
        #expect(storedDirty.title == "Local Pending Edit")
        #expect(storedDirty.isDirty == true)
        #expect(try await store.fetchAttendees(forEventID: dirtyEvent.id).map(\.email) == ["local-guest@example.com"])

        let storedClean = try #require(await store.fetchEvent(id: cleanEvent.id))
        #expect(storedClean.title == "Updated Server Title")

        let contacts = try await store.searchRecentAttendees(prefix: "sync-contact")
        #expect(contacts.count == 1)
        #expect(contacts[0].useCount == 1)
    }

    @Test("FTS5 search excludes cancelled events, batched attendees avoid N+1, and deleteSingleEventRow preserves children")
    func ftsCancelledFilterBatchedAttendeesAndSingleRowDelete() async throws {
        let (_, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 8, day: 1, hour: 9, in: "UTC"))

        let active = Event(
            calendarID: cal.id,
            remoteID: "fts-1",
            title: "Quarterly Roadmap",
            startDate: t0,
            endDate: t0.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=WEEKLY;COUNT=2"
        )
        let cancelled = Event(
            calendarID: cal.id,
            remoteID: "fts-2",
            title: "Quarterly Roadmap Cancelled",
            startDate: t0.addingTimeInterval(7200),
            endDate: t0.addingTimeInterval(10_800),
            timeZoneID: "UTC",
            status: .cancelled
        )
        let child = Event(
            calendarID: cal.id,
            remoteID: "fts-1_child",
            title: "Quarterly Roadmap Exception",
            startDate: t0.addingTimeInterval(7 * 86_400),
            endDate: t0.addingTimeInterval(7 * 86_400 + 3600),
            timeZoneID: "UTC",
            recurringMasterID: active.id,
            recurrenceID: t0.addingTimeInterval(7 * 86_400)
        )
        try await store.upsertEvents([active, cancelled, child])

        let hits = try await store.searchEvents(query: "Roadmap")
        #expect(!hits.contains(where: { $0.id == cancelled.id }))
        #expect(hits.contains(where: { $0.id == active.id }))

        try await store.replaceAttendees(
            [
                EventAttendee(eventID: active.id, email: "z@example.com", isOrganizer: false),
                EventAttendee(eventID: active.id, email: "a@example.com", isOrganizer: true)
            ],
            forEventID: active.id
        )
        try await store.replaceAttendees(
            [EventAttendee(eventID: child.id, email: "c@example.com")],
            forEventID: child.id
        )

        #expect(try await store.fetchAttendees(forEventIDs: []).isEmpty)
        let grouped = try await store.fetchAttendees(forEventIDs: [active.id, child.id, active.id])
        #expect(grouped[active.id]?.map(\.email) == ["a@example.com", "z@example.com"])
        #expect(grouped[child.id]?.map(\.email) == ["c@example.com"])

        // Deleting only `active` via deleteSingleEventRow must leave `child` intact.
        try await store.deleteSingleEventRow(id: active.id)
        #expect(try await store.fetchEvent(id: active.id) == nil)
        #expect(try await store.fetchEvent(id: child.id) != nil)
    }

    @Test("Debounced observeOccurrences emits initial snapshot immediately and coalesces rapid writes")
    func debouncedObserveOccurrences() async throws {
        let (_, store, _, cal) = try await makeInMemoryStore()
        let t0 = try #require(TimezoneMath.makeDate(year: 2027, month: 9, day: 1, hour: 9, in: "UTC"))
        let window = DateInterval(start: t0.addingTimeInterval(-3600), end: t0.addingTimeInterval(86_400))

        let collected = Task<[[Int]], Error> {
            var counts: [[Int]] = []
            for try await occs in store.observeOccurrences(in: window, calendarIDs: [cal.id], debounce: .milliseconds(80)) {
                counts.append([occs.count])
                if occs.count == 3 {
                    break
                }
            }
            return counts
        }

        try await Task.sleep(for: .milliseconds(40))
        for i in 0..<3 {
            try await store.upsertEvents([
                Event(
                    calendarID: cal.id,
                    title: "Burst \(i)",
                    startDate: t0.addingTimeInterval(TimeInterval(i * 1800)),
                    endDate: t0.addingTimeInterval(TimeInterval(i * 1800 + 900)),
                    timeZoneID: "UTC"
                )
            ])
        }

        let results = try await collected.value
        #expect(results.first == [0])
        #expect(results.last == [3])
        #expect(results.count <= 3) // Initial + coalesced burst (fewer than 4 separate emissions)
    }
}
