import AppKit
import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class ChromeAndParsingEdgeCaseTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 12,
        _ minute: Int = 0,
        _ second: Int = 0,
        calendar: Calendar? = nil
    ) -> Date {
        let cal = calendar ?? utcCalendar
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private func makeOccurrence(
        id: UUID = UUID(),
        calendarID: UUID = UUID(),
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false,
        status: EventStatus = .confirmed,
        eventType: EventType = .default
    ) -> EventOccurrence {
        let event = Event(
            id: id,
            calendarID: calendarID,
            title: title,
            startDate: start,
            endDate: end,
            timeZoneID: "UTC",
            isAllDay: isAllDay,
            status: status,
            eventType: eventType
        )
        return EventOccurrence(masterEvent: event, occurrenceStart: start, occurrenceEnd: end)
    }

    // MARK: - TaktKeyboardRouter & Monitor

    func testKeyboardRouterRepeatHandlingAllowsArrowsOnly() {
        // Arrows repeat for smooth period stepping and day sliding.
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeLeftArrow, isRepeat: true)
            ),
            .stepPeriod(-1)
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeRightArrow, shift: true, isRepeat: true)
            ),
            .slideDays(1)
        )

        // Single-key toggles, view switches, actions, Cmd shortcuts, and Esc ignore repeat.
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "c", isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "d", isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "1", isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "[", isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "]", isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "t", isRepeat: true)))
        XCTAssertNil(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: " ", keyCode: TaktKeyboardRouter.keyCodeSpace, isRepeat: true),
                hasSelectedEvent: true
            )
        )
        XCTAssertNil(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeDelete, isRepeat: true),
                hasSelectedEvent: true
            )
        )
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "n", command: true, isRepeat: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "r", command: true, isRepeat: true)))
        XCTAssertNil(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "\u{1B}", keyCode: TaktKeyboardRouter.keyCodeEscape, isRepeat: true)
            )
        )
    }

    func testKeyboardRouterModifiersAndNumericViewBounds() {
        // Standard macOS editing shortcuts pass through untouched when typing in a text field.
        for key in ["a", "c", "v", "x", "z"] {
            XCTAssertNil(
                TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: key, command: true), isTextInputFocused: true)
            )
        }
        // Outside text inputs, select-all and cut still pass through; copy/paste/undo route to event actions.
        for key in ["a", "x"] {
            XCTAssertNil(
                TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: key, command: true), isTextInputFocused: false)
            )
        }
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "c", command: true), isTextInputFocused: false),
            .copySelectedEvent
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "v", command: true), isTextInputFocused: false),
            .pasteEvent
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "z", command: true), isTextInputFocused: false),
            .undo
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "k", command: true), isTextInputFocused: true),
            .openCommandMenu
        )
        // Cmd+Shift, Cmd+Ctrl, Opt, and Ctrl combinations do not hijack keys.
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "n", command: true, shift: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "r", command: true, control: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "s", command: true, option: true, shift: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "c", option: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "d", control: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "t", shift: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "1", shift: true)))
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "0")))
        // Opt+Esc / Cmd+Esc are not hijacked.
        XCTAssertNil(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "\u{1B}", keyCode: TaktKeyboardRouter.keyCodeEscape, option: true))
        )
        XCTAssertNil(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "\u{1B}", keyCode: TaktKeyboardRouter.keyCodeEscape, command: true))
        )
        // Forward delete deletes selected event.
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeForwardDelete),
                hasSelectedEvent: true
            ),
            .deleteSelectedEvent
        )
    }

    @MainActor
    func testKeyboardMonitorWindowScopingAndResponderDetection() {
        let hostingWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let otherWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        // Only events belonging to hostingWindow are monitored.
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.shouldMonitorEvent(eventWindow: hostingWindow, hostingWindow: hostingWindow))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.shouldMonitorEvent(eventWindow: otherWindow, hostingWindow: hostingWindow))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.shouldMonitorEvent(eventWindow: nil, hostingWindow: hostingWindow))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.shouldMonitorEvent(eventWindow: hostingWindow, hostingWindow: nil))

        // Responder checks detect NSTextField, NSSearchField, NSTextView, and non-text views.
        let plainView = NSView(frame: .zero)
        let textField = NSTextField(string: "Title")
        let searchField = NSSearchField(frame: .zero)
        let textView = NSTextView(frame: .zero)

        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(nil))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(plainView))
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(textField))
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(searchField))
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(textView))

        hostingWindow.contentView?.addSubview(textView)
        hostingWindow.makeFirstResponder(textView)
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.isFirstResponderTextInput(in: hostingWindow))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isComposingTextInput(in: hostingWindow))

        // Marked text (IME composition) is detected accurately.
        textView.setMarkedText("にほ", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(TaktKeyboardMonitorView.Coordinator.isComposingTextInput(in: hostingWindow))
        textView.unmarkText()
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isComposingTextInput(in: hostingWindow))
    }

    // MARK: - TaktTimeParser

    func testTimeParserBoundaryAndNaturalInputs() {
        XCTAssertEqual(TaktTimeParser.parse("0:00"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("00:00"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12a"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12am"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12p"), TaktParsedTime(hour: 12, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12pm"), TaktParsedTime(hour: 12, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("9.5"), TaktParsedTime(hour: 9, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("9.0"), TaktParsedTime(hour: 9, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("2.5p"), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("2.5"), TaktParsedTime(hour: 2, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("2.30p"), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("9.05"), TaktParsedTime(hour: 9, minute: 5))
        XCTAssertEqual(TaktTimeParser.parse("930a"), TaktParsedTime(hour: 9, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("1159pm"), TaktParsedTime(hour: 23, minute: 59))
        XCTAssertEqual(TaktTimeParser.parse("1430"), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("  9:30 AM  "), TaktParsedTime(hour: 9, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("9:30\u{00A0}PM"), TaktParsedTime(hour: 21, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("NOON"), TaktParsedTime(hour: 12, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("MidNight"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("01"), TaktParsedTime(hour: 1, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("1", biasPMForBareHour: true), TaktParsedTime(hour: 13, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("1", biasPMForBareHour: false), TaktParsedTime(hour: 1, minute: 0))
    }

    func testTimeParserRelativeDeltasAndMidnightWrap() {
        XCTAssertNil(TaktTimeParser.parse("+0m", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("+0h", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("+15m", referenceStartMinutes: nil))
        XCTAssertEqual(TaktTimeParser.parse("+15m", referenceStartMinutes: 10 * 60), TaktParsedTime(hour: 10, minute: 15))
        XCTAssertEqual(TaktTimeParser.parse("+1.5h", referenceStartMinutes: 10 * 60), TaktParsedTime(hour: 11, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("+2h", referenceStartMinutes: 23 * 60), TaktParsedTime(hour: 1, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("+90", referenceStartMinutes: 23 * 60 + 15), TaktParsedTime(hour: 0, minute: 45))
        // Non-finite and overflow-prone inputs must not trap.
        XCTAssertNil(TaktTimeParser.parse("+infh", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("+nanh", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("+1e100h", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("+-1h", referenceStartMinutes: 10 * 60))
        XCTAssertNil(TaktTimeParser.parse("++1h", referenceStartMinutes: 10 * 60))
    }

    func testTimeParserRejectsInvalidInputsAndFormatsDurations() {
        let invalidInputs = [
            "", "   ", "24:00", "25:00", "9:60", "9:5", "abc", "-1", "-15m",
            "-2:00", "1:+5", "0a", "0p", "13am", "13pm", "a", "pm", "12345",
            "2:30:00", "2.30.00", "2:30.0", "9.123", "9.", ".5"
        ]
        for raw in invalidInputs {
            XCTAssertNil(TaktTimeParser.parse(raw), "Expected nil for invalid input \(String(reflecting: raw))")
        }

        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 0, uses24Hour: true), "00:00")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 0, uses24Hour: false), "12:00 AM")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 720, uses24Hour: false), "12:00 PM")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 1439, uses24Hour: true), "23:59")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 1440, uses24Hour: true), "00:00")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: -60, uses24Hour: true), "23:00")

        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 0), "0m")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: -15), "0m")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 15), "15m")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 60), "1h")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 90), "1h 30m")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 1440), "24h")
    }

    // MARK: - MiniMonthGridBuilder

    func testMiniMonthYearRolloverAndNonLeap2027() {
        let dec2026 = date(2026, 12, 31)
        let jan2027 = MiniMonthGridBuilder.shiftMonth(dec2026, by: 1, calendar: utcCalendar)
        XCTAssertEqual(MiniMonthGridBuilder.monthTitle(for: jan2027, calendar: utcCalendar), "January")
        XCTAssertEqual(MiniMonthGridBuilder.yearString(for: jan2027, calendar: utcCalendar), "2027")

        let backToDec = MiniMonthGridBuilder.shiftMonth(jan2027, by: -1, calendar: utcCalendar)
        XCTAssertTrue(MiniMonthGridBuilder.isSameMonth(backToDec, dec2026, calendar: utcCalendar))

        let feb2027 = date(2027, 2, 10)
        let grid2027 = MiniMonthGridBuilder.buildGrid(
            for: feb2027,
            selectedDate: feb2027,
            today: feb2027,
            weekStartsOn: .monday,
            calendar: utcCalendar
        )
        XCTAssertEqual(grid2027.count, 42)
        XCTAssertEqual(grid2027.filter(\.isInDisplayedMonth).count, 28)
        // Feb 1, 2027 is Monday -> 0 leading days.
        XCTAssertEqual(grid2027[0].dayNumber, 1)
        XCTAssertTrue(grid2027[0].isInDisplayedMonth)
    }

    func testMiniMonthDSTSpringForwardAndFallBack() {
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = TimeZone(identifier: "America/New_York")!

        // March 2026 (DST spring forward on March 8: 23-hour day).
        let mar2026 = date(2026, 3, 8, 12, 0, calendar: nyCalendar)
        let marGrid = MiniMonthGridBuilder.buildGrid(
            for: mar2026,
            selectedDate: mar2026,
            today: mar2026,
            weekStartsOn: .sunday,
            calendar: nyCalendar
        )
        XCTAssertEqual(marGrid.count, 42)
        let marDays = marGrid.filter(\.isInDisplayedMonth).map(\.dayNumber)
        XCTAssertEqual(marDays, Array(1...31))

        // November 2026 (DST fall back on November 1: 25-hour day).
        let nov2026 = date(2026, 11, 1, 12, 0, calendar: nyCalendar)
        let novGrid = MiniMonthGridBuilder.buildGrid(
            for: nov2026,
            selectedDate: nov2026,
            today: nov2026,
            weekStartsOn: .monday,
            calendar: nyCalendar
        )
        XCTAssertEqual(novGrid.count, 42)
        let novDays = novGrid.filter(\.isInDisplayedMonth).map(\.dayNumber)
        XCTAssertEqual(novDays, Array(1...30))

        // Event spanning 00:00 Mar 8 to 00:30 Mar 9 (23h 30m < 86400s!) must mark BOTH Mar 8 and Mar 9.
        let dstStart = date(2026, 3, 8, 0, 0, calendar: nyCalendar)
        let dstEnd = date(2026, 3, 9, 0, 30, calendar: nyCalendar)
        let spanning = makeOccurrence(title: "DST Overnight", start: dstStart, end: dstEnd)
        let cancelled = makeOccurrence(
            title: "Cancelled",
            start: date(2026, 3, 10, 10, 0, calendar: nyCalendar),
            end: date(2026, 3, 10, 11, 0, calendar: nyCalendar),
            status: .cancelled
        )
        let dots = MiniMonthGridBuilder.eventDates(for: [spanning, cancelled], calendar: nyCalendar)
        XCTAssertTrue(dots.contains(DateComponents(year: 2026, month: 3, day: 8)))
        XCTAssertTrue(dots.contains(DateComponents(year: 2026, month: 3, day: 9)))
        XCTAssertFalse(dots.contains(DateComponents(year: 2026, month: 3, day: 10)))
    }

    // MARK: - TaktMenuBarFormatter

    func testMenuBarFormatterBoundariesAndMidnightCrossing() {
        let now = date(2026, 12, 31, 23, 45, 0)

        // Exact 0s left is already ended and must not show as ongoing.
        let justEnded = makeOccurrence(title: "Done", start: now.addingTimeInterval(-1800), end: now)
        let ongoing30s = makeOccurrence(title: "Standup", start: now.addingTimeInterval(-1770), end: now.addingTimeInterval(30))
        XCTAssertEqual(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [justEnded, ongoing30s],
                now: now,
                mode: .countdown(lookaheadMinutes: 60)
            ).title,
            "Standup · 1m left"
        )

        // Ongoing 59m left.
        let ongoing59m = makeOccurrence(title: "Workshop", start: now.addingTimeInterval(-60), end: now.addingTimeInterval(59 * 60))
        XCTAssertEqual(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [ongoing59m],
                now: now,
                mode: .countdown(lookaheadMinutes: 60)
            ).title,
            "Workshop · 59m left"
        )

        // Upcoming event crossing midnight shows in status bar and Tomorrow section.
        let afterMidnight = makeOccurrence(
            title: "Midnight Deploy",
            start: date(2027, 1, 1, 0, 15, 0),
            end: date(2027, 1, 1, 0, 45, 0)
        )
        XCTAssertEqual(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [afterMidnight],
                now: now,
                mode: .countdown(lookaheadMinutes: 60)
            ).title,
            "Midnight Deploy in 30m"
        )
        let sections = TaktMenuBarFormatter.upcomingDaySections(
            occurrences: [afterMidnight],
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(sections.map(\.title), ["Tomorrow"])

        // Exact minute boundaries tolerate tiny IEEE-754 drift.
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 0), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 60), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 60.0000001), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 61), "2m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 3600), "1h")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 86_400), "1d")
    }

    func testMenuBarFormatterExcludesDeclinedEvents() {
        let now = date(2026, 12, 31, 10, 0, 0)
        let declinedSetID = UUID()
        let declinedAttendeeID = UUID()

        let declinedBySet = makeOccurrence(
            id: declinedSetID,
            title: "Declined Set",
            start: now.addingTimeInterval(600),
            end: now.addingTimeInterval(1800)
        )
        let declinedBySelf = makeOccurrence(
            id: declinedAttendeeID,
            title: "Declined Self",
            start: now.addingTimeInterval(900),
            end: now.addingTimeInterval(2100)
        )
        let accepted = makeOccurrence(
            title: "Accepted Sync",
            start: now.addingTimeInterval(1200),
            end: now.addingTimeInterval(3000)
        )
        let attendees: [UUID: [EventAttendee]] = [
            declinedAttendeeID: [
                EventAttendee(eventID: declinedAttendeeID, email: "me@example.com", responseStatus: .declined, isSelf: true)
            ]
        ]

        let status = TaktMenuBarFormatter.statusItemContent(
            occurrences: [declinedBySet, declinedBySelf, accepted],
            now: now,
            mode: .countdown(lookaheadMinutes: 60),
            declinedEventIDs: [declinedSetID],
            attendeesByEventID: attendees
        )
        XCTAssertEqual(status.title, "Accepted Sync in 20m")

        let header = TaktMenuBarFormatter.popoverHeader(
            occurrences: [declinedBySet, declinedBySelf],
            now: now,
            declinedEventIDs: [declinedSetID],
            attendeesByEventID: attendees
        )
        XCTAssertTrue(header.isEmpty)

        let sections = TaktMenuBarFormatter.upcomingDaySections(
            occurrences: [declinedBySet, declinedBySelf, accepted],
            now: now,
            declinedEventIDs: [declinedSetID],
            attendeesByEventID: attendees,
            calendar: utcCalendar
        )
        XCTAssertEqual(sections.flatMap(\.occurrences).map(\.masterEvent.title), ["Accepted Sync"])
    }

    func testMenuBarFormatterGraphemeSafeTruncationAndTickDelay() {
        let emojis = "🚀👨‍👩‍👧‍👦🇺🇸👋🏽📅🎯🔥"
        let truncated = TaktMenuBarFormatter.truncate(emojis, maxLength: 5)
        XCTAssertEqual(truncated, "🚀👨‍👩‍👧‍👦🇺🇸👋🏽…")
        XCTAssertEqual(truncated.count, 5)

        XCTAssertEqual(TaktMenuBarFormatter.truncate("   short   ", maxLength: 10), "short")
        XCTAssertEqual(TaktMenuBarFormatter.sanitizedTitle("Line1\u{2028}Line2\tEnd"), "Line1 Line2 End")

        // nextTickDelay never returns <= 0, NaN, or Infinity.
        let now = date(2026, 12, 31, 10, 0, 29)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: now, interval: 30), 1.0, accuracy: 0.001)
        XCTAssertEqual(
            TaktMenuBarFormatter.nextTickDelay(now: now.addingTimeInterval(0.8), interval: 30),
            30.0,
            accuracy: 0.001
        )
        XCTAssertGreaterThanOrEqual(TaktMenuBarFormatter.nextTickDelay(now: now, interval: 0), 0.5)
        XCTAssertGreaterThanOrEqual(TaktMenuBarFormatter.nextTickDelay(now: now, interval: -10), 0.5)
        XCTAssertTrue(TaktMenuBarFormatter.nextTickDelay(now: now, interval: .nan).isFinite)
        XCTAssertTrue(TaktMenuBarFormatter.nextTickDelay(now: now, interval: .infinity).isFinite)
    }

    @MainActor
    func testMenuBarControllerStopIsIdempotentAndReleasesState() {
        let state = CalendarAppState()
        let controller = TaktMenuBarController(state: state)
        controller.stop()
        XCTAssertFalse(controller.isRunning)
        controller.stop()
        XCTAssertFalse(controller.isRunning)
    }

    // MARK: - ReminderSchedulePlanner (ICS Array & Object Formats)

    func testReminderPlannerDecodesBothICSArrayAndGoogleObjectFormats() {
        // [ICSReminder] array format (written by ICSParser and TaktAppController)
        let icsArray = #"[{"method":"popup","minutes":15},{"method":"display","minutes":5},{"method":"email","minutes":60}]"#
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: icsArray, defaultOffsetMinutes: 10), [5, 15])
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: "[]", defaultOffsetMinutes: 10), [])
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(from: #"[{"method":"email","minutes":30}]"#, defaultOffsetMinutes: 10),
            []
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(from: #"[{"method":"popup","minutes":0}]"#, defaultOffsetMinutes: 10),
            [0]
        )

        // Google {useDefault, overrides} object format
        let disabledObj = #"{"useDefault":false,"overrides":[]}"#
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: disabledObj, defaultOffsetMinutes: 10), [])
        let defaultObj = #"{"useDefault":true,"overrides":[]}"#
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: defaultObj, defaultOffsetMinutes: 10), [10])
        let customObj = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":20}]}"#
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: customObj, defaultOffsetMinutes: 10), [20])

        // Nil / empty / malformed falls back to default offset
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: nil, defaultOffsetMinutes: 10), [10])
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: "   ", defaultOffsetMinutes: 10), [10])
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: "not-json", defaultOffsetMinutes: 10), [10])
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: nil, defaultOffsetMinutes: -1), [])

        // End-to-end plan() picks up ICS array reminders
        let now = date(2026, 12, 31, 10, 0, 0)
        let event = Event(
            calendarID: UUID(),
            title: "ICS Event",
            startDate: now.addingTimeInterval(30 * 60),
            endDate: now.addingTimeInterval(60 * 60),
            timeZoneID: "UTC",
            remindersJSON: icsArray
        )
        let occ = EventOccurrence(masterEvent: event, occurrenceStart: event.startDate, occurrenceEnd: event.endDate)
        let planned = ReminderSchedulePlanner.plan(occurrences: [occ], now: now, defaultOffsetMinutes: 10)
        XCTAssertEqual(planned.map(\.offsetMinutes), [15, 5])
    }
}
