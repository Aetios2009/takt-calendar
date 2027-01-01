import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class ShellEditorTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - MiniMonthGridBuilder

    func testMiniMonthGridMondayVsSundayStart() {
        // December 2026 starts on Tuesday (Dec 1, 2026).
        let dec2026 = date(2026, 12, 15)
        let today = date(2026, 12, 31)
        let eventKey = MiniMonthGridBuilder.dayComponents(for: date(2026, 12, 10), calendar: utcCalendar)

        // Monday start -> 1 leading day (Mon Nov 30)
        let monGrid = MiniMonthGridBuilder.buildGrid(
            for: dec2026,
            selectedDate: dec2026,
            today: today,
            weekStartsOn: .monday,
            eventDates: [eventKey],
            calendar: utcCalendar
        )
        XCTAssertEqual(monGrid.count, 42)
        XCTAssertEqual(monGrid[0].dayNumber, 30)
        XCTAssertFalse(monGrid[0].isInDisplayedMonth)
        XCTAssertEqual(monGrid[1].dayNumber, 1)
        XCTAssertTrue(monGrid[1].isInDisplayedMonth)
        XCTAssertEqual(monGrid[31].dayNumber, 31)
        XCTAssertTrue(monGrid[31].isToday)
        XCTAssertTrue(monGrid[15].isSelected)
        XCTAssertTrue(monGrid[10].hasEvents)
        // Trailing days start at Jan 1, 2027
        XCTAssertEqual(monGrid[32].dayNumber, 1)
        XCTAssertFalse(monGrid[32].isInDisplayedMonth)

        // Sunday start -> 2 leading days (Sun Nov 29, Mon Nov 30)
        let sunGrid = MiniMonthGridBuilder.buildGrid(
            for: dec2026,
            selectedDate: dec2026,
            today: today,
            weekStartsOn: .sunday,
            calendar: utcCalendar
        )
        XCTAssertEqual(sunGrid.count, 42)
        XCTAssertEqual(sunGrid[0].dayNumber, 29)
        XCTAssertFalse(sunGrid[0].isInDisplayedMonth)
        XCTAssertEqual(sunGrid[1].dayNumber, 30)
        XCTAssertFalse(sunGrid[1].isInDisplayedMonth)
        XCTAssertEqual(sunGrid[2].dayNumber, 1)
        XCTAssertTrue(sunGrid[2].isInDisplayedMonth)

        XCTAssertEqual(MiniMonthGridBuilder.weekdaySymbols(weekStartsOn: .monday), ["M", "T", "W", "T", "F", "S", "S"])
        XCTAssertEqual(MiniMonthGridBuilder.weekdaySymbols(weekStartsOn: .sunday), ["S", "M", "T", "W", "T", "F", "S"])
    }

    func testMiniMonthLeapYearsFeb2024AndFeb2028() {
        let feb2024 = date(2024, 2, 10)
        let grid2024 = MiniMonthGridBuilder.buildGrid(
            for: feb2024,
            selectedDate: feb2024,
            today: feb2024,
            weekStartsOn: .monday,
            calendar: utcCalendar
        )
        let inMonth2024 = grid2024.filter(\.isInDisplayedMonth)
        XCTAssertEqual(inMonth2024.count, 29)
        XCTAssertEqual(inMonth2024.last?.dayNumber, 29)

        let feb2028 = date(2028, 2, 15)
        let grid2028 = MiniMonthGridBuilder.buildGrid(
            for: feb2028,
            selectedDate: feb2028,
            today: feb2028,
            weekStartsOn: .sunday,
            calendar: utcCalendar
        )
        let inMonth2028 = grid2028.filter(\.isInDisplayedMonth)
        XCTAssertEqual(inMonth2028.count, 29)
        XCTAssertEqual(inMonth2028.last?.dayNumber, 29)

        // Non-leap Feb 2026 has 28 days
        let feb2026 = date(2026, 2, 15)
        let grid2026 = MiniMonthGridBuilder.buildGrid(
            for: feb2026,
            selectedDate: feb2026,
            today: feb2026,
            weekStartsOn: .monday,
            calendar: utcCalendar
        )
        XCTAssertEqual(grid2026.filter(\.isInDisplayedMonth).count, 28)
    }

    func testTopBarHeaderLabelsISOWeek53() {
        let dec31 = date(2026, 12, 31)
        let labels = TaktTopBarView.headerLabels(for: dec31, calendar: utcCalendar)
        XCTAssertEqual(labels.month, "December")
        XCTAssertEqual(labels.year, "2026")
        XCTAssertEqual(labels.weekBadge, "W53")
    }

    // MARK: - TaktKeyboardRouter

    func testKeyboardRouterViewShortcutsAndNavigation() {
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "d")), .selectView(.day))
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "1")), .selectView(.day))
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "w")), .selectView(.week))
        for n in 2...9 {
            XCTAssertEqual(
                TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "\(n)")),
                .selectView(.customDays(n))
            )
        }
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "m")), .selectView(.month))
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "a")), .selectView(.agenda))
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "t")), .jumpToToday)

        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeLeftArrow)),
            .stepPeriod(-1)
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeRightArrow)),
            .stepPeriod(1)
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeLeftArrow, shift: true)),
            .slideDays(-1)
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "", keyCode: TaktKeyboardRouter.keyCodeRightArrow, shift: true)),
            .slideDays(1)
        )
    }

    func testKeyboardRouterActionsModifiersAndFocusSuppression() {
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "c")), .createEvent)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "n", command: true)), .createEvent)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "[")), .toggleSidebar)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "\\", command: true)), .toggleSidebar)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "s", command: true, option: true)), .toggleSidebar)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "]")), .toggleInspector)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "i", command: true, option: true)), .toggleInspector)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "r", command: true)), .syncNow)
        XCTAssertEqual(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: ",", command: true)), .openSettings)

        // Return & Space Quick-Look
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "\r", keyCode: TaktKeyboardRouter.keyCodeReturn),
                hasSelectedEvent: true
            ),
            .editSelectedEvent
        )
        XCTAssertNil(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "\r", keyCode: TaktKeyboardRouter.keyCodeReturn),
                hasSelectedEvent: false
            )
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: " ", keyCode: TaktKeyboardRouter.keyCodeSpace),
                isInspectorVisible: false,
                hasSelectedEvent: true
            ),
            .toggleQuickLook
        )
        XCTAssertNil(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: " ", keyCode: TaktKeyboardRouter.keyCodeSpace),
                isInspectorVisible: true,
                hasSelectedEvent: true
            )
        )

        // Single-key shortcuts suppressed while typing; Esc & Cmd still active
        XCTAssertNil(TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "c"), isTextInputFocused: true))
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(
                event: TaktKeyEvent(key: "\u{1B}", keyCode: TaktKeyboardRouter.keyCodeEscape),
                isTextInputFocused: true
            ),
            .escape
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolve(event: TaktKeyEvent(key: "n", command: true), isTextInputFocused: true),
            .createEvent
        )
    }

    func testKeyboardRouterEscapeFocusStack() {
        XCTAssertEqual(
            TaktKeyboardRouter.resolveEscape(
                hasActiveDragOrInlineEdit: true,
                hasFloatingEditorOrDraft: true,
                hasSelectedEvent: true
            ),
            .cancelDragOrInlineEdit
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolveEscape(
                hasActiveDragOrInlineEdit: false,
                hasFloatingEditorOrDraft: true,
                hasSelectedEvent: true
            ),
            .dismissEditorOrDraft
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolveEscape(
                hasActiveDragOrInlineEdit: false,
                hasFloatingEditorOrDraft: false,
                hasSelectedEvent: true
            ),
            .deselectEvent
        )
        XCTAssertEqual(
            TaktKeyboardRouter.resolveEscape(
                hasActiveDragOrInlineEdit: false,
                hasFloatingEditorOrDraft: false,
                hasSelectedEvent: false
            ),
            .focusGrid
        )
    }

    // MARK: - EventEditorLogic

    func testEventDraftDirtyTrackingValidationAndReadOnlyGuard() {
        let acct = Account(provider: .google, displayName: "Work")
        let writable = CalendarSource(accountID: acct.id, remoteID: "w", title: "Work", isPrimary: true)
        let readOnly = CalendarSource(accountID: acct.id, remoteID: "r", title: "Holidays", isReadOnly: true, accessRole: .reader)

        let start = date(2026, 12, 31, 10, 0)
        let end = date(2026, 12, 31, 11, 0)
        let original = EventDraft(calendarID: writable.id, title: "Standup", startDate: start, endDate: end)
        var modified = original

        XCTAssertFalse(EventEditorLogic.isDirty(draft: modified, original: original))
        modified.title = "Team Standup"
        XCTAssertTrue(EventEditorLogic.isDirty(draft: modified, original: original))

        XCTAssertNil(EventEditorLogic.validationError(for: modified, calendar: writable))
        XCTAssertNotNil(EventEditorLogic.validationError(for: modified, calendar: readOnly))

        var invalidRange = modified
        invalidRange.endDate = start.addingTimeInterval(-300)
        XCTAssertNotNil(EventEditorLogic.validationError(for: invalidRange, calendar: writable))

        // Read-only guard checks both calendar role and attendee-only events
        XCTAssertTrue(EventEditorLogic.isReadOnly(calendar: readOnly, event: nil))
        let nonOrganizerEvent = Event(
            calendarID: writable.id,
            title: "All Hands",
            startDate: start,
            endDate: end,
            isOrganizer: false,
            guestsCanModify: false
        )
        XCTAssertTrue(EventEditorLogic.isReadOnly(calendar: writable, event: nonOrganizerEvent))
        XCTAssertFalse(EventEditorLogic.isReadOnly(calendar: writable, event: nil))

        // Empty new draft discard rule
        let emptyNew = EventDraft(calendarID: writable.id, title: "   ", startDate: start, endDate: end)
        XCTAssertTrue(EventEditorLogic.shouldDiscardEmptyNewDraft(draft: emptyNew))
        var withNotes = emptyNew
        withNotes.notes = "Agenda item"
        XCTAssertFalse(EventEditorLogic.shouldDiscardEmptyNewDraft(draft: withNotes))
    }

    func testRecurringScopeOptionsAndSendUpdatesPrompt() {
        XCTAssertEqual(
            EventEditorLogic.recurringScopeOptions(isRecurring: false, isFirstOccurrence: true, didEditRRULE: false, isDelete: false),
            []
        )
        XCTAssertEqual(
            EventEditorLogic.recurringScopeOptions(isRecurring: true, isFirstOccurrence: false, didEditRRULE: false, isDelete: false),
            [.this, .thisAndFollowing, .all]
        )
        XCTAssertEqual(
            EventEditorLogic.recurringScopeOptions(isRecurring: true, isFirstOccurrence: false, didEditRRULE: true, isDelete: false),
            [.thisAndFollowing, .all]
        )
        XCTAssertEqual(
            EventEditorLogic.recurringScopeOptions(isRecurring: true, isFirstOccurrence: true, didEditRRULE: false, isDelete: false),
            [.this, .all]
        )
        XCTAssertEqual(
            EventEditorLogic.recurringScopeOptions(isRecurring: true, isFirstOccurrence: true, didEditRRULE: false, isDelete: true),
            [.this, .thisAndFollowing, .all]
        )

        // sendUpdates prompt only fires for non-self guests with schedule-affecting changes
        let calID = UUID()
        let eventID = UUID()
        let start = date(2026, 12, 31, 14, 0)
        let end = date(2026, 12, 31, 15, 0)
        let guest = EventAttendee(eventID: eventID, email: "alex@example.com")
        let original = EventDraft(
            existingEventID: eventID,
            calendarID: calID,
            title: "Sync",
            startDate: start,
            endDate: end,
            attendees: [guest]
        )
        var visibilityOnly = original
        visibilityOnly.visibility = .private
        XCTAssertFalse(
            EventEditorLogic.requiresSendUpdatesPrompt(
                draft: visibilityOnly,
                original: original,
                isDelete: false,
                isReadOnly: false
            )
        )

        var rescheduled = original
        rescheduled.startDate = start.addingTimeInterval(3600)
        rescheduled.endDate = end.addingTimeInterval(3600)
        XCTAssertTrue(
            EventEditorLogic.requiresSendUpdatesPrompt(
                draft: rescheduled,
                original: original,
                isDelete: false,
                isReadOnly: false
            )
        )
    }

    func testMakeNewDraftRoundsToNextQuarterHour() {
        let acct = Account(provider: .local, displayName: "Local")
        let primary = CalendarSource(accountID: acct.id, remoteID: "p", title: "Personal", isPrimary: true)
        let now = date(2026, 12, 31, 14, 22)

        let draft = EventEditorLogic.makeNewDraft(
            selectedDate: now,
            calendars: [primary],
            defaultDurationMinutes: 45,
            defaultReminderMinutes: 15,
            now: now,
            calendar: utcCalendar
        )
        XCTAssertNotNil(draft)
        XCTAssertEqual(utcCalendar.component(.hour, from: draft!.startDate), 14)
        XCTAssertEqual(utcCalendar.component(.minute, from: draft!.startDate), 30)
        XCTAssertEqual(draft!.endDate.timeIntervalSince(draft!.startDate), 45 * 60, accuracy: 0.1)
        XCTAssertEqual(draft!.reminderMinutes, 15)
    }

    // MARK: - TaktTimeParser

    func testTimeComboBoxParsingAndFormatting() {
        XCTAssertEqual(TaktTimeParser.parse("930"), TaktParsedTime(hour: 9, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("2pm"), TaktParsedTime(hour: 14, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("14:15"), TaktParsedTime(hour: 14, minute: 15))
        XCTAssertEqual(TaktTimeParser.parse("230p"), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("2.30p"), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("9a"), TaktParsedTime(hour: 9, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12am"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("12pm"), TaktParsedTime(hour: 12, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("noon"), TaktParsedTime(hour: 12, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("midnight"), TaktParsedTime(hour: 0, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("1430"), TaktParsedTime(hour: 14, minute: 30))

        // Relative deltas & end-time disambiguation
        XCTAssertEqual(TaktTimeParser.parse("+30m", referenceStartMinutes: 14 * 60), TaktParsedTime(hour: 14, minute: 30))
        XCTAssertEqual(TaktTimeParser.parse("+1h", referenceStartMinutes: 14 * 60), TaktParsedTime(hour: 15, minute: 0))
        XCTAssertEqual(TaktTimeParser.parse("1", referenceStartMinutes: 11 * 60), TaktParsedTime(hour: 13, minute: 0))

        XCTAssertNil(TaktTimeParser.parse("invalid"))
        XCTAssertNil(TaktTimeParser.parse("25:00"))
        XCTAssertNil(TaktTimeParser.parse("9:75"))

        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 14 * 60 + 15, uses24Hour: true), "14:15")
        XCTAssertEqual(TaktTimeParser.format(minutesFromMidnight: 14 * 60 + 15, uses24Hour: false), "2:15 PM")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 90), "1h 30m")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 60), "1h")
        XCTAssertEqual(TaktTimeParser.formatDuration(minutes: 30), "30m")
        XCTAssertEqual(TaktTimeParser.quarterHourSlots().count, 96)
    }

    func testPreferredNewEventCalendarPrefersVisiblePrimaryGoogleCalendar() {
        let localAccount = Account(provider: .local, displayName: "Local")
        let googleAccount = Account(provider: .google, displayName: "Google", emailOrHandle: "user@example.com")
        let localCal = CalendarSource(accountID: localAccount.id, remoteID: "local", title: "Personal", isPrimary: true)
        let googleSecondary = CalendarSource(accountID: googleAccount.id, remoteID: "sec", title: "Work", isPrimary: false)
        let googlePrimary = CalendarSource(accountID: googleAccount.id, remoteID: "pri", title: "Main", isPrimary: true)
        let googleReadOnly = CalendarSource(accountID: googleAccount.id, remoteID: "ro", title: "Holidays", isReadOnly: true, isPrimary: false)

        // Even when local calendar appears first, prefer visible writable primary Google calendar
        let chosen = CalendarAppState.preferredNewEventCalendar(
            calendars: [localCal, googleReadOnly, googleSecondary, googlePrimary],
            accounts: [localAccount, googleAccount],
            visibleCalendarIDs: [localCal.id, googleSecondary.id, googlePrimary.id, googleReadOnly.id]
        )
        XCTAssertEqual(chosen?.id, googlePrimary.id)

        // If primary Google is hidden, prefer visible writable Google secondary over local
        let fallbackSecondary = CalendarAppState.preferredNewEventCalendar(
            calendars: [localCal, googleSecondary, googlePrimary],
            accounts: [localAccount, googleAccount],
            visibleCalendarIDs: [localCal.id, googleSecondary.id]
        )
        XCTAssertEqual(fallbackSecondary?.id, googleSecondary.id)

        // EventEditorLogic.makeNewDraft uses the same preference
        let now = date(2026, 12, 31, 14, 0)
        let draft = EventEditorLogic.makeNewDraft(
            selectedDate: now,
            calendars: [localCal, googlePrimary],
            accounts: [localAccount, googleAccount],
            visibleCalendarIDs: [localCal.id, googlePrimary.id],
            now: now,
            calendar: utcCalendar
        )
        XCTAssertEqual(draft?.calendarID, googlePrimary.id)
    }

    @MainActor
    func testSlideVisibleWindowInWeekViewDoesNotSnapBackToMonday() {
        // Wednesday 2026-12-30
        let wednesday = date(2026, 12, 30, 10, 0)
        let state = CalendarAppState(
            selectedDate: wednesday,
            viewMode: .week,
            preferences: TaktPreferences(weekStartsOn: .monday)
        )
        let initialStart = state.visibleDateRange.start
        // Slide forward 2 days from Monday 2026-12-28 -> Wednesday 2026-12-30
        let targetStart = utcCalendar.date(byAdding: .day, value: 2, to: initialStart)!
        state.slideVisibleWindow(toStart: targetStart, calendar: utcCalendar)

        XCTAssertEqual(utcCalendar.startOfDay(for: state.visibleDateRange.start), utcCalendar.startOfDay(for: targetStart))
        XCTAssertEqual(
            utcCalendar.dateComponents([.day], from: state.visibleDateRange.start, to: state.visibleDateRange.end).day,
            7
        )
    }
}
