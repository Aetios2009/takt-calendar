import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class GridViewsTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        let comps = DateComponents(
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return utcCalendar.date(from: comps)!
    }

    // MARK: - Hybrid Overlap Layout Tests

    func testTwoOverlappingEventsWithDistinctStartsUseHybridStagger() {
        let dayStart = date(2026, 12, 31, 0, 0)
        let dayEnd = date(2027, 1, 1, 0, 0)

        let events = [
            TaktGridEventItem(id: "a", title: "Earlier", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 30)),
            TaktGridEventItem(id: "b", title: "Later", startDate: date(2026, 12, 31, 9, 30), endDate: date(2026, 12, 31, 11, 0))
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

        XCTAssertEqual(placed.count, 2)
        let earlier = placed.first { $0.event.id == "a" }!
        let later = placed.first { $0.event.id == "b" }!

        XCTAssertEqual(earlier.zIndex, 0)
        XCTAssertFalse(earlier.isStaggeredOverlay)
        XCTAssertEqual(earlier.frame.width, 201, accuracy: 0.5) // full usable width (204 - 3)

        XCTAssertEqual(later.zIndex, 1)
        XCTAssertTrue(later.isStaggeredOverlay)
        let expectedIndent = max(7, min(14, (201 * 0.055).rounded()))
        XCTAssertEqual(later.frame.minX, earlier.frame.minX + expectedIndent, accuracy: 0.5)
        XCTAssertEqual(later.frame.width, 201 - expectedIndent, accuracy: 0.5)
    }

    func testTwoSimultaneousEventsSplitEqualColumns() {
        let dayStart = date(2026, 12, 31, 0, 0)
        let dayEnd = date(2027, 1, 1, 0, 0)

        let events = [
            TaktGridEventItem(id: "a", title: "Sync A", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 11, 0)),
            TaktGridEventItem(id: "b", title: "Sync B", startDate: date(2026, 12, 31, 10, 0), endDate: date(2026, 12, 31, 11, 0))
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

        XCTAssertEqual(placed.count, 2)
        XCTAssertEqual(placed[0].zIndex, 0)
        XCTAssertEqual(placed[1].zIndex, 1)
        XCTAssertTrue(placed[1].isStaggeredOverlay) // Gets crisp white cutout divider
        XCTAssertTrue(placed.allSatisfy { $0.totalColumns == 2 })
        XCTAssertEqual(placed[0].frame.width, placed[1].frame.width, accuracy: 0.5)
        XCTAssertFalse(placed[0].frame.intersects(placed[1].frame))
    }

    func testLongAnchorWithNestedSequentialAndFloatingOverlayMatchesNotionLayout() {
        let dayStart = date(2026, 12, 14, 0, 0)
        let dayEnd = date(2026, 12, 15, 0, 0)

        // Mirrors Mon 14: Excused (8:00–5:15) behind Musik, Asse, sequential nested classes, and Final Exam floating right.
        let events = [
            TaktGridEventItem(id: "excused", title: "Excused", startDate: date(2026, 12, 14, 8, 0), endDate: date(2026, 12, 14, 17, 15)),
            TaktGridEventItem(id: "musik", title: "Musik", startDate: date(2026, 12, 14, 8, 0), endDate: date(2026, 12, 14, 9, 35)),
            TaktGridEventItem(id: "asse", title: "Asse", startDate: date(2026, 12, 14, 8, 0), endDate: date(2026, 12, 14, 8, 15)),
            TaktGridEventItem(id: "info", title: "Informatik", startDate: date(2026, 12, 14, 14, 0), endDate: date(2026, 12, 14, 15, 35)),
            TaktGridEventItem(id: "final", title: "Final Exam", startDate: date(2026, 12, 14, 14, 45), endDate: date(2026, 12, 14, 16, 45)),
            TaktGridEventItem(id: "calc", title: "AP Calculus", startDate: date(2026, 12, 14, 15, 40), endDate: date(2026, 12, 14, 17, 10))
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

        let byID = Dictionary(uniqueKeysWithValues: placed.map { ($0.event.id, $0) })
        let excused = byID["excused"]!
        let info = byID["info"]!
        let final = byID["final"]!
        let calc = byID["calc"]!

        XCTAssertEqual(excused.zIndex, 0)
        // Nested sequential events indent ~5.5% from anchor and span cleanly to right edge.
        XCTAssertGreaterThan(info.frame.minX, excused.frame.minX)
        XCTAssertEqual(info.frame.width, calc.frame.width, accuracy: 0.5)
        XCTAssertGreaterThan(info.frame.width, 180)
        // Final Exam overlaps Informatik & AP Calculus so it floats on top on the right third.
        XCTAssertGreaterThan(final.zIndex, info.zIndex)
        XCTAssertGreaterThan(final.zIndex, calc.zIndex)
        XCTAssertGreaterThan(final.frame.minX, info.frame.midX)
    }

    func testThreeWayConcurrentClusterUsesCascadingColumns() {
        let dayStart = date(2026, 12, 31, 0, 0)
        let dayEnd = date(2027, 1, 1, 0, 0)

        let events = [
            TaktGridEventItem(id: "1", title: "E1", startDate: date(2026, 12, 31, 11, 30), endDate: date(2026, 12, 31, 12, 15)),
            TaktGridEventItem(id: "2", title: "E2", startDate: date(2026, 12, 31, 11, 30), endDate: date(2026, 12, 31, 12, 15)),
            TaktGridEventItem(id: "3", title: "E3", startDate: date(2026, 12, 31, 11, 30), endDate: date(2026, 12, 31, 12, 15))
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

        XCTAssertEqual(placed.count, 3)
        XCTAssertTrue(placed.allSatisfy { $0.totalColumns == 3 })
        let colIndices = Set(placed.map(\.columnIndex))
        XCTAssertEqual(colIndices, [0, 1, 2])
        XCTAssertFalse(placed[0].isStaggeredOverlay)
        XCTAssertTrue(placed[1].isStaggeredOverlay)
        XCTAssertTrue(placed[2].isStaggeredOverlay)
    }

    // MARK: - Card Micro-Badge Policy & Special Event Types

    func testCompactVsStandardCardBadgePolicy() {
        let meetingURL = URL(string: "https://meet.google.com/abc-defg-hij")!
        let event = TaktGridEventItem(
            id: "ev",
            title: "Design Review",
            meetingURL: meetingURL,
            startDate: date(2026, 12, 31, 10, 0),
            endDate: date(2026, 12, 31, 11, 0),
            visibility: .private
        )

        // <= 30m: strictly compact, zero trailing icons.
        let compact30 = TaktEventCardPresentation.compute(for: event, durationMinutes: 30, cardWidth: 160, isPast: false)
        XCTAssertTrue(compact30.isCompact)
        XCTAssertFalse(compact30.showVideoBadge)
        XCTAssertFalse(compact30.showPrivateBadge)

        // 31-44m: not compact, still no badges (spec specifies >= 45m).
        let mid40 = TaktEventCardPresentation.compute(for: event, durationMinutes: 40, cardWidth: 160, isPast: false)
        XCTAssertFalse(mid40.isCompact)
        XCTAssertFalse(mid40.showVideoBadge)
        XCTAssertFalse(mid40.showPrivateBadge)

        // >= 45m wide column: shows Video & Private badges.
        let standard60 = TaktEventCardPresentation.compute(for: event, durationMinutes: 60, cardWidth: 160, isPast: false)
        XCTAssertFalse(standard60.isCompact)
        XCTAssertTrue(standard60.showVideoBadge)
        XCTAssertTrue(standard60.showPrivateBadge)

        // Narrow 9-Day column fallback (< 88 pt): collapses to compact with zero badges.
        let narrow9Day = TaktEventCardPresentation.compute(for: event, durationMinutes: 60, cardWidth: 71, isPast: false)
        XCTAssertTrue(narrow9Day.isCompact)
        XCTAssertFalse(narrow9Day.showVideoBadge)
        XCTAssertFalse(narrow9Day.showPrivateBadge)
    }

    func testFocusTimeOutOfOfficeAndPastOpacityFlags() {
        let focus = TaktGridEventItem(
            id: "focus",
            title: "Deep Work",
            startDate: date(2026, 12, 31, 9, 0),
            endDate: date(2026, 12, 31, 11, 0),
            eventType: .focusTime
        )
        let focusPres = TaktEventCardPresentation.compute(for: focus, durationMinutes: 120, cardWidth: 160, isPast: false)
        XCTAssertTrue(focusPres.showFocusGlyph)
        XCTAssertTrue(focusPres.useDashedBorder)
        XCTAssertFalse(focusPres.useHatching)
        XCTAssertFalse(focusPres.useTentativeStripes)
        XCTAssertEqual(focusPres.cardOpacity, 1.0, accuracy: 0.001)

        let ooo = TaktGridEventItem(
            id: "ooo",
            title: "Out of Office",
            startDate: date(2026, 12, 31, 12, 0),
            endDate: date(2026, 12, 31, 17, 0),
            eventType: .outOfOffice
        )
        let oooPres = TaktEventCardPresentation.compute(for: ooo, durationMinutes: 300, cardWidth: 160, isPast: true)
        XCTAssertTrue(oooPres.showOutOfOfficeGlyph)
        XCTAssertTrue(oooPres.useHatching)
        XCTAssertFalse(oooPres.useDashedBorder)
        XCTAssertEqual(oooPres.cardOpacity, TaktMetrics.pastEventOpacity, accuracy: 0.001)

        let declined = TaktGridEventItem(
            id: "dec",
            title: "Declined Meeting",
            startDate: date(2026, 12, 31, 14, 0),
            endDate: date(2026, 12, 31, 15, 0),
            responseStatus: .declined
        )
        let decPres = TaktEventCardPresentation.compute(for: declined, durationMinutes: 60, cardWidth: 160, isPast: false)
        XCTAssertTrue(decPres.useStrikethrough)
        XCTAssertEqual(decPres.cardOpacity, TaktMetrics.declinedEventOpacity, accuracy: 0.001)
    }

    // MARK: - Working Location Header Expansion & Exclusion

    func testWorkingLocationExpandsHeaderAndExcludesFromTimedAndAllDayStrips() {
        let day0 = date(2026, 12, 30)
        let day1 = date(2026, 12, 31)
        let day1End = date(2027, 1, 1)

        XCTAssertEqual(TaktGridLayoutEngine.dayHeaderHeight(hasWorkingLocation: false), 34)
        XCTAssertEqual(TaktGridLayoutEngine.dayHeaderHeight(hasWorkingLocation: true), 52)

        let wl = TaktGridEventItem(
            id: "wl-1",
            title: "Home",
            startDate: day1,
            endDate: day1End,
            isAllDay: true,
            eventType: .workingLocation
        )
        let allDay = TaktGridEventItem(
            id: "ad-1",
            title: "Company Holiday",
            startDate: day1,
            endDate: day1End,
            isAllDay: true
        )
        let timed = TaktGridEventItem(
            id: "t-1",
            title: "Standup",
            startDate: date(2026, 12, 31, 9, 0),
            endDate: date(2026, 12, 31, 9, 30)
        )

        let byDay = TaktGridLayoutEngine.workingLocationsByDay(events: [wl, allDay, timed], days: [day0, day1], calendar: utcCalendar)
        XCTAssertNil(byDay[0])
        XCTAssertEqual(byDay[1]?.id, "wl-1")
        XCTAssertEqual(byDay[1]?.workingLocationSymbolName, "house.fill")

        let allDayPlaced = TaktGridLayoutEngine.layoutAllDayEvents([wl, allDay], days: [day0, day1], calendar: utcCalendar)
        XCTAssertEqual(allDayPlaced.map(\.event.id), ["ad-1"])

        let timedPlaced = TaktGridLayoutEngine.layoutDayEvents(
            [wl, timed],
            dayStart: day1,
            dayEnd: day1End,
            dayIndex: 1,
            dayOriginX: 0,
            dayWidth: 200,
            hourHeight: 52
        )
        XCTAssertEqual(timedPlaced.map(\.event.id), ["t-1"])
    }

    // MARK: - Declined Filtering, Time Formatting & Scroll Anchor

    func testDeclinedEventFiltering() {
        let kept = TaktGridEventItem(id: "k", title: "Accepted", startDate: date(2026, 12, 31, 9, 0), endDate: date(2026, 12, 31, 10, 0), responseStatus: .accepted)
        let declined = TaktGridEventItem(
            id: "d",
            title: "Declined",
            startDate: date(2026, 12, 31, 11, 0),
            endDate: date(2026, 12, 31, 12, 0),
            responseStatus: .declined
        )
        let cancelled = TaktGridEventItem(id: "c", title: "Cancelled", startDate: date(2026, 12, 31, 13, 0), endDate: date(2026, 12, 31, 14, 0), status: .cancelled)

        XCTAssertEqual(TaktGridLayoutEngine.filterEvents([kept, declined, cancelled], showDeclinedEvents: true).count, 3)
        XCTAssertEqual(TaktGridLayoutEngine.filterEvents([kept, declined, cancelled], showDeclinedEvents: false).map(\.id), ["k"])
    }

    func testTimeFormattingRespects12hAnd24h() {
        let hourMark = date(2026, 12, 31, 14, 0)
        let start = date(2026, 12, 31, 14, 23)
        let end = date(2026, 12, 31, 15, 45)
        let tz = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(TaktGridFormatting.hourLabel(date: hourMark, use24HourTime: true, timeZone: tz), "14:00")
        XCTAssertEqual(TaktGridFormatting.hourLabel(date: hourMark, use24HourTime: false, timeZone: tz), "2 PM")

        XCTAssertEqual(TaktGridFormatting.nowBadgeLabel(date: start, use24HourTime: true, timeZone: tz), "14:23")
        XCTAssertEqual(TaktGridFormatting.nowBadgeLabel(date: start, use24HourTime: false, timeZone: tz), "2:23")

        XCTAssertEqual(TaktGridFormatting.timeRange(start: start, end: end, use24HourTime: true, timeZone: tz), "14:23 – 15:45")
        XCTAssertEqual(TaktGridFormatting.timeRange(start: start, end: end, use24HourTime: false, timeZone: tz), "2:23 PM – 3:45 PM")
    }

    func testLaunchScrollAnchorClamping() {
        let prefs = TaktPreferences.default
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: date(2026, 12, 31, 2, 0), calendar: utcCalendar), 7)
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: date(2026, 12, 31, 9, 0), calendar: utcCalendar), 7)
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: date(2026, 12, 31, 14, 30), calendar: utcCalendar), 12)
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: date(2026, 12, 31, 23, 0), calendar: utcCalendar), 15)
    }

    // MARK: - Month Layout & Overflow

    func testMonthWeekdayHeadersMatchWeekStartsOn() {
        XCTAssertEqual(TaktMonthLayoutEngine.weekdayHeaders(weekStartsOn: .monday).first, "Mon")
        XCTAssertEqual(TaktMonthLayoutEngine.weekdayHeaders(weekStartsOn: .sunday).first, "Sun")
    }

    func testMonthMultiDayWrappingAndOverflowCalculation() {
        let decAnchor = date(2026, 12, 15)
        let weeks = TaktMonthLayoutEngine.monthWeeks(for: decAnchor, weekStartsOn: .monday, calendar: utcCalendar)
        XCTAssertTrue((5...6).contains(weeks.count))
        XCTAssertTrue(weeks.allSatisfy { $0.count == 7 })

        // Event spanning from Sunday Dec 6 into Monday Dec 7 (wraps across week boundary).
        let spanning = TaktGridEventItem(
            id: "wrap",
            title: "Summit",
            startDate: date(2026, 12, 5),
            endDate: date(2026, 12, 9),
            isAllDay: true
        )
        let layouts = TaktMonthLayoutEngine.layoutMonth(events: [spanning], weeks: weeks, showDeclinedEvents: true, calendar: utcCalendar)
        let segs = layouts.flatMap(\.spanningSegments).filter { $0.event.id == "wrap" }
        XCTAssertEqual(segs.count, 2)
        XCTAssertFalse(segs[0].clipsStart)
        XCTAssertTrue(segs[0].clipsEnd)
        XCTAssertTrue(segs[1].clipsStart)
        XCTAssertFalse(segs[1].clipsEnd)

        // Dynamic slot calculation & +N more overflow.
        XCTAssertEqual(TaktMonthLayoutEngine.maxVisibleSlots(forRowHeight: 106), 4)
        let timed = (0..<5).map { idx in
            TaktGridEventItem(
                id: "m-\(idx)",
                title: "Item \(idx)",
                startDate: date(2026, 12, 10, 9 + idx, 0),
                endDate: date(2026, 12, 10, 10 + idx, 0)
            )
        }
        let overflow = TaktMonthLayoutEngine.columnOverflow(visibleSpanRows: 1, timedEvents: timed, maxSlots: 4)
        XCTAssertEqual(overflow.visibleSpansLimit, 1)
        XCTAssertEqual(overflow.visibleTimed.count, 2)
        XCTAssertEqual(overflow.overflowCount, 3)
    }

    // MARK: - Agenda Grouping & Multi-Day Badges

    func testAgendaGroupingPreservesEmptyTodayAndSkipsEmptyFutureDays() {
        let today = date(2026, 12, 31, 10, 0)
        let range = DateInterval(start: date(2026, 12, 31), end: date(2027, 1, 10))
        let events = [
            TaktGridEventItem(
                id: "tomorrow",
                title: "Kickoff",
                startDate: date(2027, 1, 1, 9, 0),
                endDate: date(2027, 1, 1, 10, 0)
            ),
            TaktGridEventItem(
                id: "multi",
                title: "Offsite",
                startDate: date(2027, 1, 4),
                endDate: date(2027, 1, 7),
                isAllDay: true
            )
        ]

        let sections = TaktAgendaLayoutEngine.buildSections(
            events: events,
            in: range,
            today: today,
            showDeclinedEvents: true,
            calendar: utcCalendar
        )

        // Expect: Today (empty), Tomorrow (Jan 1), Jan 4, Jan 5, Jan 6 (empty Jan 2, 3, 7, 8, 9 skipped).
        XCTAssertEqual(sections.count, 5)
        XCTAssertTrue(sections[0].isToday)
        XCTAssertEqual(sections[0].primaryLabel, "Today")
        XCTAssertTrue(sections[0].rows.isEmpty)

        XCTAssertTrue(sections[1].isTomorrow)
        XCTAssertEqual(sections[1].primaryLabel, "Tomorrow")
        XCTAssertEqual(sections[1].rows.map(\.event.id), ["tomorrow"])

        XCTAssertEqual(sections[2].rows.first?.multiDayBadge, "Day 1 of 3")
        XCTAssertEqual(sections[3].rows.first?.multiDayBadge, "Day 2 of 3")
        XCTAssertEqual(sections[4].rows.first?.multiDayBadge, "Day 3 of 3")
    }

    // MARK: - Native Context Menu Structure

    @MainActor
    func testEventContextMenuIncludesRequiredItems() {
        let workCal = CalendarSource(accountID: UUID(), remoteID: "work", title: "Work", isReadOnly: false)
        let personalCal = CalendarSource(accountID: UUID(), remoteID: "personal", title: "Personal", isReadOnly: false)
        let event = TaktGridEventItem(
            id: "ctx",
            calendarID: workCal.id,
            title: "Team Sync",
            meetingURL: URL(string: "https://zoom.us/j/123456"),
            startDate: date(2026, 12, 31, 14, 0),
            endDate: date(2026, 12, 31, 15, 0),
            responseStatus: .accepted,
            isReadOnly: false,
            isSelfAttendee: true,
            isOrganizer: false,
            isWritableGoogleEvent: true
        )

        let menu = TaktEventContextMenuBuilder.buildMenu(
            for: event,
            availableCalendars: [workCal, personalCal],
            theme: .taktDark,
            handlers: TaktEventContextMenuHandlers()
        )
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(
            titles,
            [
                "Join Meeting",
                "Copy Meeting Link",
                "RSVP",
                "Duplicate",
                "Move to Calendar",
                "Color",
                "Export .ics…",
                "Decline & Remove"
            ]
        )
    }

    @MainActor
    func testTimeGridCanvasRetainsDraftEventProperty() {
        let canvas = TimeGridCanvasView(frame: NSRect(x: 0, y: 0, width: 700, height: 1200))
        let start = date(2026, 12, 31, 10, 0)
        let end = date(2026, 12, 31, 11, 0)
        let draft = TaktGridEventItem(
            id: "draft-1",
            title: "Draft Meeting",
            startDate: start,
            endDate: end,
            isAllDay: false
        )
        canvas.days = [date(2026, 12, 31)]
        canvas.draftEvent = draft
        XCTAssertEqual(canvas.draftEvent?.id, "draft-1")
        XCTAssertEqual(canvas.draftEvent?.title, "Draft Meeting")

        canvas.draftEvent = nil
        XCTAssertNil(canvas.draftEvent)
    }
}
