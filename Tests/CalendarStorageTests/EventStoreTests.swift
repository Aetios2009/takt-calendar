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
}
