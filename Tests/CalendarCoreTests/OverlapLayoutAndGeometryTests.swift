import XCTest
@testable import CalendarCore

final class OverlapLayoutAndGeometryTests: XCTestCase {
    private var pacificCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return cal
    }

    private func makeDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let comps = DateComponents(
            timeZone: pacificCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return pacificCalendar.date(from: comps)!
    }

    func testTouchingEventsStaySingleColumn() {
        let dayStart = makeDate(2026, 1, 2, 0, 0)
        let dayEnd = makeDate(2026, 1, 3, 0, 0)

        let events = [
            TimeGridEvent(id: "a", title: "A", startDate: makeDate(2026, 1, 2, 9, 0), endDate: makeDate(2026, 1, 2, 10, 0)),
            TimeGridEvent(id: "b", title: "B", startDate: makeDate(2026, 1, 2, 10, 0), endDate: makeDate(2026, 1, 2, 11, 0))
        ]

        let placed = OverlapLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 200,
            hourHeight: 60
        )

        XCTAssertEqual(placed.count, 2)
        XCTAssertTrue(placed.allSatisfy { $0.totalColumns == 1 && $0.columnIndex == 0 })
    }

    func testThreeWayOverlapPacksDeterministically() {
        let dayStart = makeDate(2026, 1, 2, 0, 0)
        let dayEnd = makeDate(2026, 1, 3, 0, 0)

        let events = [
            TimeGridEvent(id: "1", title: "Long", startDate: makeDate(2026, 1, 2, 9, 0), endDate: makeDate(2026, 1, 2, 12, 0)),
            TimeGridEvent(id: "2", title: "Short1", startDate: makeDate(2026, 1, 2, 9, 30), endDate: makeDate(2026, 1, 2, 10, 30)),
            TimeGridEvent(id: "3", title: "Short2", startDate: makeDate(2026, 1, 2, 10, 30), endDate: makeDate(2026, 1, 2, 11, 30))
        ]

        let placed = OverlapLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 204,
            hourHeight: 60
        )

        XCTAssertEqual(placed.count, 3)
        // Event 1 in col 0; Event 2 in col 1; Event 3 reuses col 1 since Short1 ended at 10:30.
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })
        XCTAssertEqual(byID["1"]?.columnIndex, 0)
        XCTAssertEqual(byID["2"]?.columnIndex, 1)
        XCTAssertEqual(byID["3"]?.columnIndex, 1)
        XCTAssertEqual(byID["1"]?.totalColumns, 2)
        XCTAssertFalse(byID["1"]!.frame.intersects(byID["2"]!.frame))
        XCTAssertFalse(byID["1"]!.frame.intersects(byID["3"]!.frame))
    }

    func testTwoHundredConcurrentEventsLayoutUnderFiveMilliseconds() {
        let dayStart = makeDate(2026, 1, 2, 0, 0)
        let dayEnd = makeDate(2026, 1, 3, 0, 0)

        let events: [TimeGridEvent] = (0..<200).map { idx in
            let startMin = (idx % 12) * 30 + 480
            return TimeGridEvent(
                id: String(format: "evt-%03d", idx),
                title: "Event \(idx)",
                startDate: dayStart.addingTimeInterval(TimeInterval(startMin * 60)),
                endDate: dayStart.addingTimeInterval(TimeInterval((startMin + 60) * 60))
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let placed = OverlapLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 300,
            hourHeight: 60
        )
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        XCTAssertEqual(placed.count, 200)
        XCTAssertLessThan(elapsedMs, 5.0, "Layout took \(elapsedMs) ms, expected < 5 ms")
    }

    func testAllDayMultiDayPacking() {
        let d0 = makeDate(2026, 1, 2)
        let d1 = makeDate(2026, 1, 3)
        let d2 = makeDate(2026, 1, 4)
        let d3 = makeDate(2026, 1, 5)

        let events = [
            TimeGridEvent(id: "span", title: "Conf", startDate: d0, endDate: d2, isAllDay: true),
            TimeGridEvent(id: "one", title: "Day1", startDate: d0, endDate: d1, isAllDay: true),
            TimeGridEvent(id: "two", title: "Day3", startDate: d2, endDate: d3, isAllDay: true)
        ]

        let placed = OverlapLayoutEngine.layoutAllDayEvents(events, days: [d0, d1, d2], calendar: pacificCalendar)
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })

        XCTAssertEqual(byID["span"]?.rowIndex, 0)
        XCTAssertEqual(byID["one"]?.rowIndex, 1)
        XCTAssertEqual(byID["two"]?.rowIndex, 0) // fits in row 0 after span ends at day 2
    }

    func testDSTDayDurationsAndSnappingAndHitTest() {
        let springForward = makeDate(2026, 3, 8)
        let fallBack = makeDate(2026, 11, 1)
        let geometry = TimeGridGeometry(
            days: [springForward, fallBack],
            calendar: pacificCalendar,
            dayColumnWidth: 200,
            hourHeight: 60
        )

        XCTAssertEqual(geometry.dayDurationMinutes(forDayIndex: 0), 1380)
        XCTAssertEqual(geometry.dayDurationMinutes(forDayIndex: 1), 1500)

        XCTAssertEqual(geometry.dayIndex(forX: 250), 1)
        XCTAssertEqual(geometry.minuteOffset(forY: 97, dayIndex: 0, snap: .fifteenMinutes), 90)
        XCTAssertEqual(geometry.minuteOffset(forY: 97, dayIndex: 0, snap: .fiveMinutes), 95)

        let placed = [
            PlacedTimedEvent(
                event: TimeGridEvent(id: "e1", title: "Test", startDate: springForward, endDate: springForward.addingTimeInterval(3600)),
                dayIndex: 0,
                startMinute: 60,
                endMinute: 120,
                columnIndex: 0,
                totalColumns: 1,
                frame: CGRect(x: 4, y: 60, width: 192, height: 60)
            )
        ]

        if case .event(_, let zone) = geometry.hitTestEvent(at: CGPoint(x: 50, y: 62), placedEventsByDay: [placed, []]) {
            XCTAssertEqual(zone, .topEdge)
        } else {
            XCTFail("Expected topEdge hit")
        }

        if case .event(_, let zone) = geometry.hitTestEvent(at: CGPoint(x: 50, y: 118), placedEventsByDay: [placed, []]) {
            XCTAssertEqual(zone, .bottomEdge)
        } else {
            XCTFail("Expected bottomEdge hit")
        }

        if case .event(_, let zone) = geometry.hitTestEvent(at: CGPoint(x: 50, y: 90), placedEventsByDay: [placed, []]) {
            XCTAssertEqual(zone, .interior)
        } else {
            XCTFail("Expected interior hit")
        }
    }

    func testAvailabilityFormatter() {
        let start = makeDate(2026, 1, 2, 14, 0)
        let end = makeDate(2026, 1, 2, 16, 0)
        let formatted = AvailabilityFormatter.format(startDate: start, endDate: end, timeZone: pacificCalendar.timeZone)
        XCTAssertEqual(formatted, "Fri, Jan 2: 2:00 PM – 4:00 PM PST")
    }
}
