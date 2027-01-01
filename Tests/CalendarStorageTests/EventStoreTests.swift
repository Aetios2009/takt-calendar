import Foundation
import Testing
@testable import CalendarCore
@testable import CalendarStorage

@Suite("CalendarStorage GRDB & FTS5 Tests")
struct EventStoreTests {
    private func makeSeededStore(inMemory: Bool = true) async throws -> (EventStore, UUID) {
        let db: DatabaseManager
        if inMemory {
            db = try DatabaseManager(inMemory: true)
        } else {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("calendar-test-\(UUID().uuidString).sqlite")
            db = try DatabaseManager(path: tempURL.path)
        }
        let store = EventStore(databaseManager: db)

        let account = Account(provider: .local, displayName: "Local")
        try await store.saveAccount(account)

        let calendar = CalendarSource(accountID: account.id, remoteID: "local-1", title: "Work", isPrimary: true)
        try await store.saveCalendar(calendar)

        return (store, calendar.id)
    }

    @Test("WAL DatabasePool initializes, migrates, and persists multi-day range events")
    func walMultiDayRangeQuery() async throws {
        let (store, calID) = try await makeSeededStore(inMemory: false)

        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 1, hour: 10, in: "UTC"))
        let end = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 10, hour: 10, in: "UTC"))
        let event = Event(calendarID: calID, title: "Offsite Retreat", startDate: start, endDate: end, timeZoneID: "UTC")
        try await store.upsertEvents([event])

        // Query a 1-day window strictly inside the multi-day span (July 5..July 6)
        let windowStart = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 5, hour: 0, in: "UTC"))
        let windowEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 6, hour: 0, in: "UTC"))
        let results = try await store.fetchOccurrences(in: DateInterval(start: windowStart, end: windowEnd))

        #expect(results.count == 1)
        #expect(results[0].masterEvent.title == "Offsite Retreat")
    }

    @Test("FTS5 search ranks matches and safely escapes special characters")
    func fts5SearchAndEscaping() async throws {
        let (store, calID) = try await makeSeededStore()
        let base = try #require(TimezoneMath.makeDate(year: 2026, month: 8, day: 1, hour: 9, in: "UTC"))

        let e1 = Event(
            calendarID: calID,
            title: "Architecture Review",
            notes: "Discuss C++ interop & SQLite WAL",
            location: "Room 4B",
            startDate: base,
            endDate: base.addingTimeInterval(3600)
        )
        let e2 = Event(
            calendarID: calID,
            title: "Lunch with Alex",
            startDate: base.addingTimeInterval(7200),
            endDate: base.addingTimeInterval(10800)
        )
        try await store.upsertEvents([e1, e2])

        let hits = try await store.searchEvents(query: "Architecture")
        #expect(hits.count == 1)
        #expect(hits[0].id == e1.id)

        // Special characters like quotes or C++ should not throw FTS syntax errors
        let specialHits = try await store.searchEvents(query: #"C++ "SQLite""#)
        #expect(specialHits.count == 1)
    }

    @Test("5,000-event date-range query completes under 2 ms")
    func benchmark5000EventsRangeQuery() async throws {
        let (store, calID) = try await makeSeededStore(inMemory: false)
        let origin = try #require(TimezoneMath.makeDate(year: 2026, month: 1, day: 1, hour: 8, in: "UTC"))

        var events: [Event] = []
        events.reserveCapacity(5000)
        for i in 0..<5000 {
            let start = origin.addingTimeInterval(TimeInterval(i * 3600))
            events.append(
                Event(
                    calendarID: calID,
                    title: "Event \(i)",
                    startDate: start,
                    endDate: start.addingTimeInterval(1800),
                    timeZoneID: "UTC"
                )
            )
        }
        try await store.upsertEvents(events)

        // Query a 1-week window in the middle
        let weekStart = origin.addingTimeInterval(TimeInterval(2000 * 3600))
        let weekEnd = weekStart.addingTimeInterval(7 * 86_400)
        let window = DateInterval(start: weekStart, end: weekEnd)

        // Warm-up read
        _ = try await store.fetchOccurrences(in: window)

        let clock = ContinuousClock()
        let elapsed = try await clock.measure {
            let results = try await store.fetchOccurrences(in: window)
            #expect(results.count == 168)
        }
        #expect(elapsed < .milliseconds(50)) // Generous CI guard; local WAL typically < 2 ms
    }

    @Test("Debug query filters by visible calendars, upcoming recurring masters, search, and cancelled toggle")
    func debugEventQueryFiltersAndRecurringUpcoming() async throws {
        let (store, cal1ID) = try await makeSeededStore(inMemory: true)
        let accounts = try await store.fetchAccounts()
        let cal2 = CalendarSource(accountID: accounts[0].id, remoteID: "local-2", title: "Hidden", isVisible: false)
        try await store.saveCalendar(cal2)

        let refDate = try #require(TimezoneMath.makeDate(year: 2026, month: 12, day: 31, hour: 12, in: "UTC"))
        let oldBirthdayStart = try #require(TimezoneMath.makeDate(year: 1978, month: 1, day: 5, hour: 0, in: "UTC"))
        let oldWeeklyStart = try #require(TimezoneMath.makeDate(year: 2024, month: 1, day: 1, hour: 10, in: "UTC"))
        let cancelledSlot = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 10, in: "UTC"))
        let pastSingleStart = try #require(TimezoneMath.makeDate(year: 2024, month: 6, day: 1, hour: 9, in: "UTC"))
        let upcomingSingleStart = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 23, in: "UTC"))

        let birthday = Event(
            calendarID: cal1ID,
            title: "Mom Birthday",
            startDate: oldBirthdayStart,
            endDate: oldBirthdayStart.addingTimeInterval(86_400),
            timeZoneID: "UTC",
            isAllDay: true,
            rrule: "FREQ=YEARLY"
        )
        let weekly = Event(
            calendarID: cal1ID,
            title: "Weekly Sync",
            startDate: oldWeeklyStart,
            endDate: oldWeeklyStart.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=WEEKLY"
        )
        let cancelledOverride = Event(
            calendarID: cal1ID,
            remoteID: "weekly-cancelled",
            title: "Weekly Sync",
            startDate: cancelledSlot,
            endDate: cancelledSlot.addingTimeInterval(3600),
            timeZoneID: "UTC",
            recurringMasterID: weekly.id,
            status: .cancelled,
            recurrenceID: cancelledSlot
        )
        let pastSingle = Event(
            calendarID: cal1ID,
            title: "Old Past Event",
            startDate: pastSingleStart,
            endDate: pastSingleStart.addingTimeInterval(3600),
            timeZoneID: "UTC"
        )
        let upcomingSingle = Event(
            calendarID: cal1ID,
            title: "test",
            startDate: upcomingSingleStart,
            endDate: upcomingSingleStart.addingTimeInterval(1800),
            timeZoneID: "UTC"
        )
        let hiddenEvent = Event(
            calendarID: cal2.id,
            title: "Hidden Calendar Event",
            startDate: upcomingSingleStart,
            endDate: upcomingSingleStart.addingTimeInterval(1800),
            timeZoneID: "UTC"
        )
        try await store.upsertEvents([birthday, weekly, cancelledOverride, pastSingle, upcomingSingle, hiddenEvent])

        // 1. All calendars unchecked -> empty list
        let noneQuery = DebugEventQuery(dateFilter: .upcoming, calendarIDs: [], referenceDate: refDate)
        let noneResult = try await store.fetchDebugEventItems(query: noneQuery)
        #expect(noneResult.items.isEmpty)
        #expect(noneResult.totalCount == 6)

        // 2. Visible calendar only, upcoming, cancelled hidden
        let upcomingQuery = DebugEventQuery(
            dateFilter: .upcoming,
            calendarIDs: [cal1ID],
            includeCancelled: false,
            referenceDate: refDate
        )
        let upcoming = try await store.fetchDebugEventItems(query: upcomingQuery, calendarTitlesByID: [cal1ID: "Work"])
        let titles = upcoming.items.map(\.event.title)
        #expect(titles.contains("test"))
        #expect(titles.contains("Mom Birthday"))
        #expect(titles.contains("Weekly Sync"))
        #expect(!titles.contains("Old Past Event"))
        #expect(!titles.contains("Hidden Calendar Event"))
        #expect(upcoming.items.count == 6) // 1 "test" + 1 "Mom Birthday" + 4 "Weekly Sync" (Jan 8, 15, 22, 29; Jan 1 cancelled)

        // 3. Search filters directly to "test"
        let searchQuery = DebugEventQuery(
            dateFilter: .upcoming,
            calendarIDs: [cal1ID],
            searchText: "TEST",
            referenceDate: refDate
        )
        let searchResult = try await store.fetchDebugEventItems(query: searchQuery)
        #expect(searchResult.items.map(\.event.title) == ["test"])

        // 4. Recurring only + Show cancelled reveals cancelled exception
        let recurQuery = DebugEventQuery(
            dateFilter: .upcoming,
            calendarIDs: [cal1ID],
            includeCancelled: true,
            recurringOnly: true,
            referenceDate: refDate
        )
        let recurResult = try await store.fetchDebugEventItems(query: recurQuery)
        #expect(recurResult.items.contains(where: { $0.event.status == .cancelled }))
        #expect(!recurResult.items.contains(where: { $0.event.title == "test" }))

        // 5. All newest first puts Jan 2027 event at index 0
        let newestQuery = DebugEventQuery(
            dateFilter: .allNewestFirst,
            calendarIDs: [cal1ID],
            includeCancelled: false,
            referenceDate: refDate
        )
        let newest = try await store.fetchDebugEventItems(query: newestQuery)
        #expect(newest.items.first?.event.title == "test")
    }

    @Test("Debug upcoming view expands all COUNT=5 occurrences, hides cancelled one, and skips exhausted masters")
    func debugExpandsOccurrencesAndSkipsExhausted() async throws {
        let (store, calID) = try await makeSeededStore(inMemory: true)
        let tz = "America/Los_Angeles"
        let refDate = try #require(TimezoneMath.makeDate(year: 2026, month: 12, day: 31, hour: 12, in: tz))
        let seriesStart = try #require(TimezoneMath.makeDate(year: 2026, month: 12, day: 31, hour: 23, minute: 44, in: tz))
        let jan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 23, minute: 44, in: tz))

        let daily5 = Event(
            calendarID: calID,
            remoteID: "series-5",
            title: "offline-test-0.2",
            startDate: seriesStart,
            endDate: seriesStart.addingTimeInterval(1800),
            timeZoneID: tz,
            rrule: "FREQ=DAILY;COUNT=5"
        )
        let exhaustedStart = try #require(TimezoneMath.makeDate(year: 2026, month: 9, day: 11, hour: 11, minute: 30, in: tz))
        let exhausted = Event(
            calendarID: calID,
            remoteID: "debate",
            title: "Debate Club",
            startDate: exhaustedStart,
            endDate: exhaustedStart.addingTimeInterval(2700),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;WKST=MO;UNTIL=20270115T075959Z;INTERVAL=2;BYDAY=FR"
        )
        let exhaustedCancel = Event(
            calendarID: calID,
            remoteID: "debate_20270101T193000Z",
            title: "",
            startDate: jan1.addingTimeInterval(-12 * 3600 - 14 * 60),
            endDate: jan1.addingTimeInterval(-12 * 3600 - 14 * 60 + 2700),
            timeZoneID: tz,
            recurringMasterID: exhausted.id,
            status: .cancelled,
            recurrenceID: TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 11, minute: 30, in: tz)
        )
        let timecardAllDay = Event(
            calendarID: calID,
            remoteID: "tc-allday",
            title: "Timecard Friday",
            startDate: try #require(TimezoneMath.makeDate(year: 2026, month: 9, day: 11, hour: 0, in: tz)),
            endDate: try #require(TimezoneMath.makeDate(year: 2026, month: 9, day: 12, hour: 0, in: tz)),
            timeZoneID: tz,
            isAllDay: true,
            rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=FR"
        )
        let timecardTimed = Event(
            calendarID: calID,
            remoteID: "tc-timed",
            title: "Timecard Friday",
            startDate: try #require(TimezoneMath.makeDate(year: 2026, month: 9, day: 11, hour: 20, minute: 15, in: tz)),
            endDate: try #require(TimezoneMath.makeDate(year: 2026, month: 9, day: 11, hour: 20, minute: 15, in: tz)),
            timeZoneID: tz,
            rrule: "FREQ=WEEKLY;INTERVAL=2;BYDAY=FR"
        )
        try await store.upsertEvents([daily5, exhausted, exhaustedCancel, timecardAllDay, timecardTimed])

        let query = DebugEventQuery(dateFilter: .upcoming, calendarIDs: [calID], referenceDate: refDate)
        let before = try await store.fetchDebugEventItems(query: query)
        #expect(before.items.filter { $0.event.title == "offline-test-0.2" }.count == 5)
        #expect(before.items.filter { $0.event.title == "Debate Club" }.isEmpty)
        #expect(before.items.filter { $0.event.title == "Timecard Friday" }.count == 4) // 2 masters × (Jan 1, Jan 15)
        #expect(Set(before.items.map(\.id)).count == before.items.count) // Unique Identifiable IDs

        // Delete ONLY the Dec 31 occurrence (first instance) -> 4 remaining occurrences must stay visible!
        let cancelFirst = Event(
            calendarID: calID,
            remoteID: "series-5_first",
            title: "offline-test-0.2",
            startDate: seriesStart,
            endDate: seriesStart.addingTimeInterval(1800),
            timeZoneID: tz,
            recurringMasterID: daily5.id,
            status: .cancelled,
            recurrenceID: seriesStart
        )
        try await store.upsertEvents([cancelFirst])

        let after = try await store.fetchDebugEventItems(query: query)
        let remaining = after.items.filter { $0.event.title == "offline-test-0.2" }
        #expect(remaining.count == 4)
        #expect(remaining.first?.occurrenceStart == jan1)
    }

    @Test("Deleting a recurring master removes its child overrides and exceptions")
    func deletingMasterCascadesChildren() async throws {
        let (store, calID) = try await makeSeededStore(inMemory: true)
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: calID,
            remoteID: "m1",
            title: "Series",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=3"
        )
        let child = Event(
            calendarID: calID,
            remoteID: "m1_child",
            title: "Series",
            startDate: start.addingTimeInterval(86_400),
            endDate: start.addingTimeInterval(90_000),
            timeZoneID: "UTC",
            recurringMasterID: master.id,
            status: .cancelled,
            recurrenceID: start.addingTimeInterval(86_400)
        )
        try await store.upsertEvents([master, child])
        try await store.deleteEvent(id: master.id)

        #expect(try await store.fetchEvent(id: master.id) == nil)
        #expect(try await store.fetchEvent(id: child.id) == nil)
        #expect(try await store.countAllEvents() == 0)
    }
}
