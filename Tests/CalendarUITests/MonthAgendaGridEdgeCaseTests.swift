import AppKit
import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class MonthAgendaGridEdgeCaseTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func nyCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        return cal
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0,
        _ second: Int = 0,
        calendar: Calendar? = nil
    ) -> Date {
        let cal = calendar ?? utcCalendar
        let comps = DateComponents(
            timeZone: cal.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return cal.date(from: comps)!
    }

    // MARK: - Grid Timed Layout Edge Cases

    func testTimedEventEndingAtMidnightDoesNotBleedIntoNextDay() {
        let day0Start = date(2026, 12, 30)
        let day1Start = date(2026, 12, 31)
        let day2Start = date(2027, 1, 1)

        let event = TaktGridEventItem(
            id: "midnight-end",
            title: "Late Sync",
            startDate: date(2026, 12, 30, 23, 0),
            endDate: date(2026, 12, 31, 0, 0)
        )

        let day0 = TaktGridLayoutEngine.layoutDayEvents(
            [event],
            dayStart: day0Start,
            dayEnd: day1Start,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 200,
            hourHeight: 52
        )
        let day1 = TaktGridLayoutEngine.layoutDayEvents(
            [event],
            dayStart: day1Start,
            dayEnd: day2Start,
            dayIndex: 1,
            dayOriginX: 200,
            dayWidth: 200,
            hourHeight: 52
        )

        XCTAssertEqual(day0.count, 1)
        XCTAssertEqual(day0[0].startMinute, 23 * 60)
        XCTAssertEqual(day0[0].endMinute, 24 * 60)
        XCTAssertTrue(day1.isEmpty)
    }

    func testTimedEventCrossingMidnightRendersCleanlyOnBothDays() {
        let day0Start = date(2026, 12, 30)
        let day1Start = date(2026, 12, 31)
        let day2Start = date(2027, 1, 1)

        let event = TaktGridEventItem(
            id: "overnight",
            title: "Deploy Window",
            startDate: date(2026, 12, 30, 23, 15),
            endDate: date(2026, 12, 31, 1, 30)
        )

        let day0 = TaktGridLayoutEngine.layoutDayEvents(
            [event],
            dayStart: day0Start,
            dayEnd: day1Start,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 200,
            hourHeight: 52
        )
        let day1 = TaktGridLayoutEngine.layoutDayEvents(
            [event],
            dayStart: day1Start,
            dayEnd: day2Start,
            dayIndex: 1,
            dayOriginX: 200,
            dayWidth: 200,
            hourHeight: 52
        )

        XCTAssertEqual(day0.count, 1)
        XCTAssertEqual(day0[0].startMinute, 23 * 60 + 15)
        XCTAssertEqual(day0[0].endMinute, 24 * 60)
        XCTAssertEqual(day1.count, 1)
        XCTAssertEqual(day1[0].startMinute, 0)
        XCTAssertEqual(day1[0].endMinute, 90)
    }

    func testZeroAndNegativeDurationEventsDoNotCrashOrCreateGhostSlices() {
        let day0Start = date(2026, 12, 30)
        let day1Start = date(2026, 12, 31)
        let day2Start = date(2027, 1, 1)

        let zeroMidday = TaktGridEventItem(
            id: "zero-mid",
            title: "Milestone",
            startDate: date(2026, 12, 30, 10, 0),
            endDate: date(2026, 12, 30, 10, 0)
        )
        let zeroMidnight = TaktGridEventItem(
            id: "zero-00",
            title: "Cutover",
            startDate: date(2026, 12, 31, 0, 0),
            endDate: date(2026, 12, 31, 0, 0)
        )
        let negativeSameDay = TaktGridEventItem(
            id: "neg-same",
            title: "Corrupted Same Day",
            startDate: date(2026, 12, 30, 14, 0),
            endDate: date(2026, 12, 30, 12, 0)
        )
        let negativeCrossDay = TaktGridEventItem(
            id: "neg-cross",
            title: "Corrupted Cross Day",
            startDate: date(2026, 12, 31, 9, 0),
            endDate: date(2026, 12, 30, 8, 0)
        )

        let all = [zeroMidday, zeroMidnight, negativeSameDay, negativeCrossDay]
        let day0 = TaktGridLayoutEngine.layoutDayEvents(
            all,
            dayStart: day0Start,
            dayEnd: day1Start,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 200,
            hourHeight: 52
        )
        let day1 = TaktGridLayoutEngine.layoutDayEvents(
            all,
            dayStart: day1Start,
            dayEnd: day2Start,
            dayIndex: 1,
            dayOriginX: 200,
            dayWidth: 200,
            hourHeight: 52
        )

        XCTAssertEqual(Set(day0.map(\.event.id)), ["zero-mid", "neg-same"])
        XCTAssertEqual(Set(day1.map(\.event.id)), ["zero-00", "neg-cross"])
        XCTAssertTrue((day0 + day1).allSatisfy { $0.frame.height >= 18 })
        XCTAssertEqual(negativeSameDay.durationMinutes, 0)
    }

    func testThreeEventTransitiveChainReusesColumn() {
        let dayStart = date(2026, 12, 31)
        let dayEnd = date(2027, 1, 1)

        // A overlaps B, B overlaps C, A ends right when C starts.
        let events = [
            TaktGridEventItem(id: "A", title: "A", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0)),
            TaktGridEventItem(id: "B", title: "B", startDate: date(2026, 12, 31, 9, 30), endDate: date(2026, 12, 31, 10, 30)),
            TaktGridEventItem(id: "C", title: "C", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 11, 0))
        ]

        let placed = TaktGridLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 204,
            hourHeight: 52
        )

        XCTAssertEqual(placed.count, 3)
        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })
        XCTAssertEqual(byID["A"]?.totalColumns, 2)
        XCTAssertEqual(byID["B"]?.totalColumns, 2)
        XCTAssertEqual(byID["C"]?.totalColumns, 2)
        XCTAssertEqual(byID["A"]?.columnIndex, 0)
        XCTAssertEqual(byID["B"]?.columnIndex, 1)
        XCTAssertEqual(byID["C"]?.columnIndex, 0)
        XCTAssertFalse(byID["A"]!.frame.intersects(byID["B"]!.frame))
        XCTAssertFalse(byID["B"]!.frame.intersects(byID["C"]!.frame))
    }

    func testCloseStartTwoEventOverlapSplits5050InsteadOfStaggering() {
        let dayStart = date(2026, 12, 31)
        let dayEnd = date(2027, 1, 1)

        // 5-min delta -> must split 50/50 side-by-side so title stays legible.
        let close5 = [
            TaktGridEventItem(id: "e1", title: "Alpha", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0)),
            TaktGridEventItem(id: "e2", title: "Beta", startDate: date(2026, 12, 31, 9, 5), endDate: date(2026, 12, 31, 10, 0))
        ]
        let placedClose = TaktGridLayoutEngine.layoutDayEvents(
            close5,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 204,
            hourHeight: 52
        )
        XCTAssertEqual(placedClose.count, 2)
        XCTAssertTrue(placedClose.allSatisfy { !$0.isStaggeredOverlay })
        XCTAssertTrue(placedClose.allSatisfy { $0.totalColumns == 2 })
        XCTAssertFalse(placedClose[0].frame.intersects(placedClose[1].frame))

        // 15-min delta at 52 pt/hr (13 pt vertical offset < 22 pt clearance) splits 50/50 for readability.
        let tight15 = [
            TaktGridEventItem(id: "t1", title: "First", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0)),
            TaktGridEventItem(id: "t2", title: "Second", startDate: date(2026, 12, 31, 9, 15), endDate: date(2026, 12, 31, 10, 15))
        ]
        let placedTight15 = TaktGridLayoutEngine.layoutDayEvents(
            tight15,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 204,
            hourHeight: 52
        )
        XCTAssertEqual(placedTight15.count, 2)
        XCTAssertTrue(placedTight15.allSatisfy { !$0.isStaggeredOverlay })
        XCTAssertTrue(placedTight15.allSatisfy { $0.totalColumns == 2 })

        // 30-min delta at 52 pt/hr (26 pt >= 22 pt clearance) uses Notion-style stagger.
        let stagger30 = [
            TaktGridEventItem(id: "s1", title: "First", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0)),
            TaktGridEventItem(id: "s2", title: "Second", startDate: date(2026, 12, 31, 9, 30), endDate: date(2026, 12, 31, 10, 30))
        ]
        let placedStagger = TaktGridLayoutEngine.layoutDayEvents(
            stagger30,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 204,
            hourHeight: 52
        )
        XCTAssertEqual(placedStagger.count, 2)
        XCTAssertEqual(placedStagger.first { $0.event.id == "s2" }?.isStaggeredOverlay, true)
    }

    func testThreePlusClusterRightwardColumnSpanExpansion() {
        let dayStart = date(2026, 12, 31)
        let dayEnd = date(2027, 1, 1)

        // Col 0: A (9:00-11:00)
        // Col 1: B (9:00-10:00), E (10:00-11:00) -> E should expand right into col 2!
        // Col 2: C (9:00-9:30)
        let events = [
            TaktGridEventItem(id: "A", title: "Long", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 11, 0)),
            TaktGridEventItem(id: "B", title: "Short1", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0)),
            TaktGridEventItem(id: "C", title: "Tiny", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 9, 30)),
            TaktGridEventItem(id: "E", title: "Expand", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 11, 0))
        ]

        let placed = TaktGridLayoutEngine.layoutDayEvents(
            events,
            dayStart: dayStart,
            dayEnd: dayEnd,
            dayIndex: 0,
            dayOriginX: 0,
            dayWidth: 304,
            hourHeight: 52
        )

        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })
        XCTAssertEqual(byID["A"]?.totalColumns, 3)
        XCTAssertEqual(byID["E"]?.columnIndex, 1)
        // E spans columns 1 and 2 with 3pt horizontal padding and 1.5pt inner gutter.
        XCTAssertEqual(byID["E"]!.frame.width, 199.17, accuracy: 0.5)
        XCTAssertEqual(byID["A"]!.frame.width, 98.83, accuracy: 0.5)

        // Verify zero pairwise frame overlap.
        for i in 0..<placed.count {
            for j in (i + 1)..<placed.count {
                XCTAssertFalse(placed[i].frame.intersects(placed[j].frame), "Overlap between \(placed[i].event.id) and \(placed[j].event.id)")
            }
        }
    }

    func testWorkingLocationNormalizedAcrossNonMidnightDayArray() {
        let ny = nyCalendar()
        let dayWithOffset = date(2026, 3, 8, 12, 0, calendar: ny) // Spring forward day
        let wl = TaktGridEventItem(
            id: "wl-ny",
            title: "Office HQ",
            startDate: date(2026, 3, 8, 0, 0, calendar: ny),
            endDate: date(2026, 3, 9, 0, 0, calendar: ny),
            isAllDay: true,
            eventType: .workingLocation
        )

        let mapped = TaktGridLayoutEngine.workingLocationsByDay(
            events: [wl],
            days: [dayWithOffset],
            calendar: ny
        )
        XCTAssertEqual(mapped[0]?.id, "wl-ny")
        XCTAssertEqual(mapped[0]?.workingLocationSymbolName, "building.2.fill")
    }

    // MARK: - Hit Testing Edge Cases

    func testHitTestPicksHighestZIndexEvenWhenUnsorted() {
        let lower = TaktPlacedTimedEvent(
            event: TaktGridEventItem(id: "low", title: "Lower", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 11, 0)),
            dayIndex: 0,
            startMinute: 540,
            endMinute: 660,
            columnIndex: 0,
            totalColumns: 2,
            zIndex: 0,
            isStaggeredOverlay: false,
            frame: CGRect(x: 0, y: 100, width: 200, height: 104)
        )
        let higher = TaktPlacedTimedEvent(
            event: TaktGridEventItem(id: "high", title: "Higher", startDate: date(2026, 12, 31, 9, 30), endDate: date(2026, 12, 31, 10, 30)),
            dayIndex: 0,
            startMinute: 570,
            endMinute: 630,
            columnIndex: 1,
            totalColumns: 2,
            zIndex: 1,
            isStaggeredOverlay: true,
            frame: CGRect(x: 48, y: 126, width: 152, height: 52)
        )

        // Intentionally pass higher zIndex FIRST (unsorted).
        let hit = TaktGridLayoutEngine.hitTest(at: CGPoint(x: 100, y: 150), placedEvents: [higher, lower])
        XCTAssertEqual(hit?.event.event.id, "high")
        XCTAssertEqual(hit?.zone, .interior)
    }

    func testHitTestCompact15MinCardPreservesInteriorMoveZone() {
        let compact = TaktPlacedTimedEvent(
            event: TaktGridEventItem(id: "short", title: "Quick", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 9, 15)),
            dayIndex: 0,
            startMinute: 540,
            endMinute: 555,
            columnIndex: 0,
            totalColumns: 1,
            zIndex: 0,
            isStaggeredOverlay: false,
            frame: CGRect(x: 0, y: 100, width: 160, height: 18)
        )

        // Even with a large edge threshold, at least half of the 18pt card stays `.interior`.
        let top = TaktGridLayoutEngine.hitTest(at: CGPoint(x: 80, y: 102), placedEvents: [compact], edgeThreshold: 12)
        let mid = TaktGridLayoutEngine.hitTest(at: CGPoint(x: 80, y: 109), placedEvents: [compact], edgeThreshold: 12)
        let bottom = TaktGridLayoutEngine.hitTest(at: CGPoint(x: 80, y: 116), placedEvents: [compact], edgeThreshold: 12)

        XCTAssertEqual(top?.zone, .topEdge)
        XCTAssertEqual(mid?.zone, .interior)
        XCTAssertEqual(bottom?.zone, .bottomEdge)

        // Read-only card on top stays `.interior` and never falls through to writable card beneath.
        let readOnlyTop = TaktPlacedTimedEvent(
            event: TaktGridEventItem(
                id: "ro",
                title: "ReadOnly",
                startDate: date(2026, 12, 31, 9, 0),
                endDate: date(2026, 12, 31, 10, 0),
                isReadOnly: true
            ),
            dayIndex: 0,
            startMinute: 540,
            endMinute: 600,
            columnIndex: 1,
            totalColumns: 2,
            zIndex: 2,
            isStaggeredOverlay: true,
            frame: CGRect(x: 0, y: 100, width: 160, height: 52)
        )
        let roHit = TaktGridLayoutEngine.hitTest(at: CGPoint(x: 80, y: 102), placedEvents: [compact, readOnlyTop])
        XCTAssertEqual(roHit?.event.event.id, "ro")
        XCTAssertEqual(roHit?.zone, .interior)
    }

    // MARK: - All-Day Packing Edge Cases

    func testAllDayPackingHandlesWindowEdgesDSTAndCorruptedEvents() {
        let ny = nyCalendar()
        let days = [
            date(2026, 3, 7, calendar: ny),
            date(2026, 3, 8, calendar: ny), // Spring forward (23h)
            date(2026, 3, 9, calendar: ny)
        ]

        let spanningWindow = TaktGridEventItem(
            id: "span-all",
            title: "Quarter Summit",
            startDate: date(2026, 3, 1, calendar: ny),
            endDate: date(2026, 3, 15, calendar: ny),
            isAllDay: true
        )
        let singleDayDST = TaktGridEventItem(
            id: "dst-one",
            title: "DST Day",
            startDate: date(2026, 3, 8, calendar: ny),
            endDate: date(2026, 3, 9, calendar: ny),
            isAllDay: true
        )
        let beforeWindow = TaktGridEventItem(
            id: "before",
            title: "Past",
            startDate: date(2026, 3, 5, calendar: ny),
            endDate: date(2026, 3, 7, calendar: ny), // exclusive ends right at window start
            isAllDay: true
        )
        let corrupted = TaktGridEventItem(
            id: "bad",
            title: "Corrupted",
            startDate: date(2026, 3, 8, calendar: ny),
            endDate: date(2026, 3, 8, calendar: ny),
            isAllDay: true
        )

        let placedForward = TaktGridLayoutEngine.layoutAllDayEvents(
            [corrupted, singleDayDST, beforeWindow, spanningWindow],
            days: days,
            calendar: ny
        )
        let placedReversed = TaktGridLayoutEngine.layoutAllDayEvents(
            [spanningWindow, beforeWindow, singleDayDST, corrupted],
            days: days,
            calendar: ny
        )

        XCTAssertEqual(placedForward, placedReversed)
        XCTAssertEqual(placedForward.map(\.event.id), ["span-all", "dst-one"])
        XCTAssertEqual(placedForward[0].startDayIndex, 0)
        XCTAssertEqual(placedForward[0].endDayIndex, 3)
        XCTAssertEqual(placedForward[0].rowIndex, 0)
        XCTAssertEqual(placedForward[1].startDayIndex, 1)
        XCTAssertEqual(placedForward[1].endDayIndex, 2)
        XCTAssertEqual(placedForward[1].rowIndex, 1)
    }

    // MARK: - Formatting Cache & DST

    func testGridFormattingCacheHandlesDSTAndConcurrency() async {
        let nyTZ = TimeZone(identifier: "America/New_York")!
        let winter = date(2026, 1, 15, 14, 30, calendar: utcCalendar) // 09:30 EST
        let summer = date(2026, 7, 15, 14, 30, calendar: utcCalendar) // 10:30 EDT

        XCTAssertEqual(TaktGridFormatting.timeLabel(date: winter, use24HourTime: true, timeZone: nyTZ), "09:30")
        XCTAssertEqual(TaktGridFormatting.timeLabel(date: summer, use24HourTime: true, timeZone: nyTZ), "10:30")
        XCTAssertEqual(TaktGridFormatting.compactStartTime(date: winter, use24HourTime: false, timeZone: nyTZ), "9:30am")
        XCTAssertEqual(TaktGridFormatting.formattedDate(winter, format: "MMM d", timeZone: nyTZ), "Jan 15")

        await withTaskGroup(of: Bool.self) { group in
            for idx in 0..<20 {
                group.addTask {
                    let tz = idx.isMultiple(of: 2) ? nyTZ : TimeZone(secondsFromGMT: 0)!
                    let out = TaktGridFormatting.hourLabel(date: summer, use24HourTime: idx.isMultiple(of: 3), timeZone: tz)
                    return !out.isEmpty
                }
            }
            for await ok in group {
                XCTAssertTrue(ok)
            }
        }
    }

    // MARK: - Month Layout Edge Cases

    func testMonthWeeksAcrossFebLeapYearYearBoundaryAndISOFirstWeek() {
        var isoCal = Calendar(identifier: .gregorian)
        isoCal.timeZone = TimeZone(secondsFromGMT: 0)!
        isoCal.minimumDaysInFirstWeek = 4

        let cases: [(Date, WeekdayStart, Int, Int)] = [
            (date(2026, 2, 14), .sunday, 1, 2),   // Feb 2026 starts on Sunday (Feb 1)
            (date(2026, 2, 14), .monday, 26, 1),  // Jan 26 Mon
            (date(2024, 2, 15), .monday, 29, 1),  // Leap year Feb 2024: Jan 29 Mon
            (date(2024, 2, 15), .sunday, 28, 1),  // Leap year Feb 2024: Jan 28 Sun
            (date(2027, 1, 10), .monday, 28, 12), // Dec 28, 2026 Mon
            (date(2027, 1, 10), .sunday, 27, 12)  // Dec 27, 2026 Sun
        ]

        for (anchor, start, expectedFirstDay, expectedFirstMonth) in cases {
            let weeks = TaktMonthLayoutEngine.monthWeeks(for: anchor, weekStartsOn: start, calendar: isoCal)
            XCTAssertTrue((5...6).contains(weeks.count))
            XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })
            let first = weeks[0][0]
            XCTAssertEqual(isoCal.component(.weekday, from: first), start.firstWeekday)
            XCTAssertEqual(isoCal.component(.day, from: first), expectedFirstDay)
            XCTAssertEqual(isoCal.component(.month, from: first), expectedFirstMonth)
        }

        // Verify DST months in America/New_York produce strictly consecutive calendar days.
        let ny = nyCalendar()
        for month in [3, 11] {
            let weeks = TaktMonthLayoutEngine.monthWeeks(
                for: date(2026, month, 15, calendar: ny),
                weekStartsOn: .sunday,
                calendar: ny
            )
            let flat = weeks.flatMap { $0 }
            for idx in 1..<flat.count {
                let deltaDays = ny.dateComponents([.day], from: flat[idx - 1], to: flat[idx]).day
                XCTAssertEqual(deltaDays, 1)
            }
        }
    }

    func testMonthExclusiveAllDayMidnightAndDeterministicSorting() {
        let weeks = TaktMonthLayoutEngine.monthWeeks(for: date(2026, 12, 15), weekStartsOn: .monday, calendar: utcCalendar)

        // Mon Dec 7 to Tue Dec 8 (exclusive) must occupy only column 0 (Mon).
        let singleAllDay = TaktGridEventItem(
            id: "ad-mon",
            title: "Monday Only",
            startDate: date(2026, 12, 7),
            endDate: date(2026, 12, 8),
            isAllDay: true
        )
        // Timed event ending right at midnight Mon -> Tue stays single-day on Mon.
        let endsAtMidnight = TaktGridEventItem(
            id: "tm-mid",
            title: "Ends Midnight",
            startDate: date(2026, 12, 7, 23, 0),
            endDate: date(2026, 12, 8, 0, 0)
        )
        // Sub-second crossing midnight becomes a spanning segment across Mon & Tue.
        let subSecCross = TaktGridEventItem(
            id: "tm-cross",
            title: "Crosses Midnight",
            startDate: date(2026, 12, 7, 23, 59, 59),
            endDate: date(2026, 12, 8, 0, 0, 0).addingTimeInterval(0.5)
        )
        // Duplicate titles & start times sort deterministically by id.
        let dupB = TaktGridEventItem(
            id: "z-id",
            title: "Same Title",
            startDate: date(2026, 12, 7, 9, 0),
            endDate: date(2026, 12, 7, 10, 0)
        )
        let dupA = TaktGridEventItem(
            id: "a-id",
            title: "Same Title",
            startDate: date(2026, 12, 7, 9, 0),
            endDate: date(2026, 12, 7, 10, 0)
        )
        let zeroMidnight = TaktGridEventItem(
            id: "zero-mon",
            title: "Zero Start",
            startDate: date(2026, 12, 7, 0, 0),
            endDate: date(2026, 12, 7, 0, 0)
        )

        let layouts = TaktMonthLayoutEngine.layoutMonth(
            events: [singleAllDay, endsAtMidnight, subSecCross, dupB, dupA, zeroMidnight],
            weeks: weeks,
            showDeclinedEvents: true,
            calendar: utcCalendar
        )
        let dec7Week = layouts.first { week in week.days.contains(date(2026, 12, 7)) }!

        let monSeg = dec7Week.spanningSegments.first { $0.event.id == "ad-mon" }
        XCTAssertEqual(monSeg?.startColumn, 0)
        XCTAssertEqual(monSeg?.endColumn, 1) // Must NOT spill into Tue (col 1)

        let crossSeg = dec7Week.spanningSegments.first { $0.event.id == "tm-cross" }
        XCTAssertEqual(crossSeg?.startColumn, 0)
        XCTAssertEqual(crossSeg?.endColumn, 2)
        // Zero-duration event at midnight must stay a single-day timed row, never a spanning ribbon.
        XCTAssertNil(dec7Week.spanningSegments.first { $0.event.id == "zero-mon" })

        let monTimedIDs = dec7Week.timedEventsByColumn[0].map(\.id)
        XCTAssertEqual(monTimedIDs, ["zero-mon", "a-id", "z-id", "tm-mid"])
        XCTAssertTrue(dec7Week.timedEventsByColumn[1].isEmpty)
    }

    // MARK: - Agenda Layout Edge Cases

    func testAgendaMultiDayBadgesExclusiveEndAndDST() {
        let ny = nyCalendar()
        let singleAllDay = TaktGridEventItem(
            id: "one",
            title: "Holiday",
            startDate: date(2026, 3, 8, calendar: ny),
            endDate: date(2026, 3, 9, calendar: ny),
            isAllDay: true
        )
        XCTAssertNil(TaktAgendaLayoutEngine.multiDayBadge(for: singleAllDay, on: date(2026, 3, 8, calendar: ny), calendar: ny))

        let endsMidnight = TaktGridEventItem(
            id: "mid",
            title: "Late Call",
            startDate: date(2026, 3, 8, 22, 0, calendar: ny),
            endDate: date(2026, 3, 9, 0, 0, calendar: ny)
        )
        XCTAssertNil(TaktAgendaLayoutEngine.multiDayBadge(for: endsMidnight, on: date(2026, 3, 8, calendar: ny), calendar: ny))

        let dstMulti = TaktGridEventItem(
            id: "multi-dst",
            title: "Retreat",
            startDate: date(2026, 3, 7, calendar: ny),
            endDate: date(2026, 3, 10, calendar: ny),
            isAllDay: true
        )
        XCTAssertEqual(TaktAgendaLayoutEngine.multiDayBadge(for: dstMulti, on: date(2026, 3, 7, 15, 0, calendar: ny), calendar: ny), "Day 1 of 3")
        XCTAssertEqual(TaktAgendaLayoutEngine.multiDayBadge(for: dstMulti, on: date(2026, 3, 8, 12, 0, calendar: ny), calendar: ny), "Day 2 of 3")
        XCTAssertEqual(TaktAgendaLayoutEngine.multiDayBadge(for: dstMulti, on: date(2026, 3, 9, 23, 0, calendar: ny), calendar: ny), "Day 3 of 3")

        let subSecCross = TaktGridEventItem(
            id: "sub",
            title: "Tick",
            startDate: date(2026, 3, 8, 23, 59, 59, calendar: ny),
            endDate: date(2026, 3, 9, 0, 0, 0, calendar: ny).addingTimeInterval(0.5)
        )
        XCTAssertEqual(TaktAgendaLayoutEngine.multiDayBadge(for: subSecCross, on: date(2026, 3, 8, calendar: ny), calendar: ny), "Day 1 of 2")
        XCTAssertEqual(TaktAgendaLayoutEngine.multiDayBadge(for: subSecCross, on: date(2026, 3, 9, calendar: ny), calendar: ny), "Day 2 of 2")
    }

    func testAgendaSortingYearLabelDeclinedFilterAndEmptyState() {
        let today = date(2026, 12, 31, 9, 0)
        let range = DateInterval(start: date(2026, 12, 31), end: date(2027, 1, 5))

        let events = [
            TaktGridEventItem(id: "t-z", title: "Standup", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 10, 30)),
            TaktGridEventItem(id: "t-a", title: "standup", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 10, 30)),
            TaktGridEventItem(id: "ad", title: "All Day", startDate: date(2026, 12, 31), endDate: date(2027, 1, 1), isAllDay: true),
            TaktGridEventItem(
                id: "dec",
                title: "Declined",
                startDate: date(2026, 12, 31, 11, 0),
                endDate: date(2026, 12, 31, 12, 0),
                responseStatus: .declined
            ),
            TaktGridEventItem(id: "can", title: "Cancelled", startDate: date(2026, 12, 31, 12, 0), endDate: date(2026, 12, 31, 13, 0), status: .cancelled),
            TaktGridEventItem(id: "wl", title: "Home", startDate: date(2026, 12, 31), endDate: date(2027, 1, 1), isAllDay: true, eventType: .workingLocation),
            TaktGridEventItem(id: "future", title: "Next Year", startDate: date(2027, 1, 3, 14, 0), endDate: date(2027, 1, 3, 15, 0))
        ]

        let sections = TaktAgendaLayoutEngine.buildSections(
            events: events,
            in: range,
            today: today,
            showDeclinedEvents: false,
            calendar: utcCalendar
        )
        XCTAssertEqual(sections.count, 2)
        XCTAssertEqual(sections[0].rows.map(\.event.id), ["ad", "t-a", "t-z"])
        XCTAssertNil(sections[1].primaryLabel)
        XCTAssertTrue(sections[1].formattedDateLabel.contains("2027"))

        // Empty range that excludes Today yields no sections.
        let emptyFuture = TaktAgendaLayoutEngine.buildSections(
            events: [],
            in: DateInterval(start: date(2027, 2, 1), end: date(2027, 2, 5)),
            today: today,
            showDeclinedEvents: true,
            calendar: utcCalendar
        )
        XCTAssertTrue(emptyFuture.isEmpty)
    }

    // MARK: - Context Menu Edge Cases

    @MainActor
    func testEventContextMenuReadOnlyCancelledAndMissingLinks() {
        let workCal = CalendarSource(accountID: UUID(), remoteID: "work", title: "Work", isReadOnly: false)
        let personalCal = CalendarSource(accountID: UUID(), remoteID: "personal", title: "Personal", isReadOnly: false)

        // Read-only event with meetingURL, selfAttendee, and inconsistent isWritableGoogleEvent=true.
        let readOnly = TaktGridEventItem(
            id: "ro",
            calendarID: workCal.id,
            title: "Holiday",
            meetingURL: URL(string: "https://meet.google.com/abc-defg-hij"),
            startDate: date(2026, 12, 31, 9, 0),
            endDate: date(2026, 12, 31, 10, 0),
            isReadOnly: true,
            isSelfAttendee: true,
            isOrganizer: false,
            isWritableGoogleEvent: true
        )
        let roMenu = TaktEventContextMenuBuilder.buildMenu(
            for: readOnly,
            availableCalendars: [workCal, personalCal],
            theme: .taktDark,
            handlers: TaktEventContextMenuHandlers.delegating(to: nil)
        )
        let roTitles = roMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(roTitles, ["Join Meeting", "Copy Meeting Link", "Duplicate", "Copy to Calendar", "Export .ics…"])

        // Cancelled event with meetingURL, selfAttendee, writable Google calendar.
        let cancelled = TaktGridEventItem(
            id: "can",
            calendarID: workCal.id,
            title: "Cancelled Sync",
            meetingURL: URL(string: "https://zoom.us/j/123"),
            startDate: date(2026, 12, 31, 11, 0),
            endDate: date(2026, 12, 31, 12, 0),
            status: .cancelled,
            isReadOnly: false,
            isSelfAttendee: true,
            isOrganizer: false,
            isWritableGoogleEvent: true
        )
        let canMenu = TaktEventContextMenuBuilder.buildMenu(
            for: cancelled,
            availableCalendars: [workCal],
            theme: .taktDark,
            handlers: TaktEventContextMenuHandlers()
        )
        let canTitles = canMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(canTitles, ["Copy Meeting Link", "Duplicate", "Export .ics…", "Decline & Remove"])

        // Missing meetingURL and htmlLink, non-organizer non-attendee on writable calendar.
        let noLinks = TaktGridEventItem(
            id: "plain",
            calendarID: workCal.id,
            title: "Focus Block",
            meetingURL: nil,
            htmlLink: nil,
            startDate: date(2026, 12, 31, 13, 0),
            endDate: date(2026, 12, 31, 14, 0),
            isReadOnly: false,
            isSelfAttendee: false,
            isOrganizer: false,
            isWritableGoogleEvent: false
        )
        let plainMenu = TaktEventContextMenuBuilder.buildMenu(
            for: noLinks,
            availableCalendars: [workCal],
            theme: .taktDark,
            handlers: TaktEventContextMenuHandlers()
        )
        XCTAssertEqual(plainMenu.items.first?.isSeparatorItem, false)
        let plainTitles = plainMenu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(plainTitles, ["Duplicate", "Export .ics…", "Delete"])

        // Invoking leaf menu item actions with nil delegate/handlers must not crash.
        for item in roMenu.items where !item.isSeparatorItem {
            if let submenu = item.submenu {
                for subItem in submenu.items where !subItem.isSeparatorItem {
                    if let target = subItem.target, let action = subItem.action {
                        _ = target.perform(action)
                    }
                }
            } else if let target = item.target, let action = item.action {
                _ = target.perform(action)
            }
        }
    }
}
