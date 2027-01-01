import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class StateAndEditorEdgeCaseTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func date(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0,
        calendar: Calendar? = nil
    ) -> Date {
        let cal = calendar ?? utcCalendar
        return cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func makeOccurrence(
        eventID: UUID = UUID(),
        calendarID: UUID = UUID(),
        title: String = "Planning",
        masterStart: Date,
        masterEnd: Date,
        occurrenceStart: Date? = nil,
        occurrenceEnd: Date? = nil,
        timeZoneID: String = "UTC",
        isAllDay: Bool = false,
        rrule: String? = nil,
        remindersJSON: String? = nil,
        status: EventStatus = .confirmed
    ) -> EventOccurrence {
        let event = Event(
            id: eventID,
            calendarID: calendarID,
            title: title,
            startDate: masterStart,
            endDate: masterEnd,
            timeZoneID: timeZoneID,
            isAllDay: isAllDay,
            rrule: rrule,
            status: status,
            remindersJSON: remindersJSON
        )
        return EventOccurrence(
            masterEvent: event,
            occurrenceStart: occurrenceStart ?? masterStart,
            occurrenceEnd: occurrenceEnd ?? masterEnd
        )
    }

    // MARK: - Draft Attendee, Reminder & Occurrence Preservation

    func testMakeDraftPreservesAttendeesReminderAndOriginalOccurrenceStart() {
        let eventID = UUID()
        let calID = UUID()
        let masterStart = date(2027, 1, 4, 10, 0)
        let masterEnd = date(2027, 1, 4, 11, 0)
        let occStart = date(2027, 1, 11, 10, 0)
        let occEnd = date(2027, 1, 11, 11, 0)

        let googleReminders = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":30},{"method":"email","minutes":120}]}"#
        let occurrence = makeOccurrence(
            eventID: eventID,
            calendarID: calID,
            title: "Weekly Sync",
            masterStart: masterStart,
            masterEnd: masterEnd,
            occurrenceStart: occStart,
            occurrenceEnd: occEnd,
            rrule: "FREQ=WEEKLY",
            remindersJSON: googleReminders
        )
        let attendees = [
            EventAttendee(eventID: eventID, email: "organizer@example.com", isOrganizer: true, isSelf: true),
            EventAttendee(eventID: eventID, email: "guest@example.com", responseStatus: .accepted)
        ]

        var draft = EventEditorLogic.makeDraft(
            from: occurrence,
            attendees: attendees,
            defaultReminderMinutes: 10
        )

        XCTAssertEqual(draft.existingEventID, eventID)
        XCTAssertEqual(draft.originalOccurrenceStart, occStart)
        XCTAssertEqual(draft.startDate, occStart)
        XCTAssertEqual(draft.endDate, occEnd)
        XCTAssertEqual(draft.reminderMinutes, 30)
        XCTAssertEqual(draft.attendees, attendees)

        // Moving the draft's start time must keep originalOccurrenceStart intact for `.this` edits.
        draft.startDate = date(2027, 1, 11, 14, 0)
        draft.endDate = date(2027, 1, 11, 15, 0)
        XCTAssertEqual(draft.originalOccurrenceStart, occStart)
    }

    func testMakeDraftHandlesICSReminderArrayAndExplicitDisabledReminders() {
        let start = date(2027, 1, 5, 10, 0)
        let end = date(2027, 1, 5, 10, 30)

        let icsOcc = makeOccurrence(
            masterStart: start,
            masterEnd: end,
            remindersJSON: #"[{"method":"popup","minutes":15}]"#
        )
        let icsDraft = EventEditorLogic.makeDraft(from: icsOcc, defaultReminderMinutes: 10)
        XCTAssertEqual(icsDraft.reminderMinutes, 15)

        let disabledGoogleOcc = makeOccurrence(
            masterStart: start,
            masterEnd: end,
            remindersJSON: #"{"useDefault":false,"overrides":[]}"#
        )
        let disabledGoogleDraft = EventEditorLogic.makeDraft(from: disabledGoogleOcc, defaultReminderMinutes: 10)
        XCTAssertNil(disabledGoogleDraft.reminderMinutes)

        let disabledICSOcc = makeOccurrence(
            masterStart: start,
            masterEnd: end,
            remindersJSON: "[]"
        )
        let disabledICSDraft = EventEditorLogic.makeDraft(from: disabledICSOcc, defaultReminderMinutes: 10)
        XCTAssertNil(disabledICSDraft.reminderMinutes)

        let defaultNilOcc = makeOccurrence(
            masterStart: start,
            masterEnd: end,
            remindersJSON: nil
        )
        let defaultNilDraft = EventEditorLogic.makeDraft(from: defaultNilOcc, defaultReminderMinutes: 20)
        XCTAssertEqual(defaultNilDraft.reminderMinutes, 20)
    }

    // MARK: - remindersJSON Parsing & Encoding (Google + ICS)

    func testReminderOffsetsParsingCoversGoogleAndICSFormats() {
        // Google format
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"{"useDefault":false,"overrides":[{"method":"popup","minutes":30},{"method":"email","minutes":60}]}"#,
                defaultOffsetMinutes: 10
            ),
            [30]
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"{"useDefault":true,"overrides":[]}"#,
                defaultOffsetMinutes: 15
            ),
            [15]
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"{"useDefault":false,"overrides":[]}"#,
                defaultOffsetMinutes: 10
            ),
            []
        )

        // ICS array format
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"[{"method":"display","minutes":45},{"method":"popup","minutes":5},{"method":"email","minutes":120}]"#,
                defaultOffsetMinutes: 10
            ),
            [5, 45]
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"[{"method":"email","minutes":60}]"#,
                defaultOffsetMinutes: 10
            ),
            []
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(from: "[]", defaultOffsetMinutes: 10),
            []
        )

        // Malformed / negative values
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(from: "not-json", defaultOffsetMinutes: 10),
            [10]
        )
        XCTAssertEqual(
            ReminderSchedulePlanner.reminderOffsetsMinutes(
                from: #"[{"method":"popup","minutes":-5},{"method":"popup","minutes":20}]"#,
                defaultOffsetMinutes: 10
            ),
            [20]
        )
    }

    func testEncodeRemindersJSONUpdatesAndClearsWhilePreservingEmailOverrides() {
        let existing = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":30},{"method":"email","minutes":120}]}"#

        let updated = ReminderSchedulePlanner.encodeRemindersJSON(
            popupMinutes: 15,
            preservingNonPopupFrom: existing
        )
        XCTAssertNotNil(updated)
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: updated, defaultOffsetMinutes: 10), [15])
        XCTAssertTrue(updated?.contains(#""method":"email""#) == true)
        XCTAssertTrue(updated?.contains(#""minutes":120"#) == true)

        // Clearing popup reminder emits explicit disabled marker and keeps email override.
        let cleared = ReminderSchedulePlanner.encodeRemindersJSON(
            popupMinutes: nil,
            preservingNonPopupFrom: existing
        )
        XCTAssertNotNil(cleared)
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: cleared, defaultOffsetMinutes: 10), [])
        XCTAssertTrue(cleared?.contains(#""useDefault":false"#) == true)
        XCTAssertTrue(cleared?.contains(#""method":"email""#) == true)

        // Clearing when there are no non-popup overrides emits explicit empty overrides list.
        let clearedAll = ReminderSchedulePlanner.encodeRemindersJSON(
            popupMinutes: nil,
            preservingNonPopupFrom: #"[{"method":"popup","minutes":30}]"#
        )
        XCTAssertNotNil(clearedAll)
        XCTAssertEqual(ReminderSchedulePlanner.reminderOffsetsMinutes(from: clearedAll, defaultOffsetMinutes: 10), [])
        XCTAssertTrue(clearedAll?.contains(#""overrides":[]"#) == true)
    }

    // MARK: - All-Day <-> Timed Conversion & Normalization

    func testConvertDraftTimedToAllDayAndBack() {
        let calID = UUID()
        let timed = EventDraft(
            calendarID: calID,
            title: "Workshop",
            startDate: date(2027, 3, 10, 14, 30),
            endDate: date(2027, 3, 10, 16, 0),
            timeZoneID: "UTC",
            isAllDay: false
        )

        let allDay = EventEditorLogic.convertDraft(timed, toAllDay: true, calendar: utcCalendar)
        XCTAssertTrue(allDay.isAllDay)
        XCTAssertEqual(allDay.startDate, date(2027, 3, 10, 0, 0))
        XCTAssertEqual(allDay.endDate, date(2027, 3, 11, 0, 0))

        // Back to timed defaults to 09:00-09:30 with 30m default duration.
        let backToTimed = EventEditorLogic.convertDraft(
            allDay,
            toAllDay: false,
            defaultDurationMinutes: 30,
            calendar: utcCalendar
        )
        XCTAssertFalse(backToTimed.isAllDay)
        XCTAssertEqual(backToTimed.startDate, date(2027, 3, 10, 9, 0))
        XCTAssertEqual(backToTimed.endDate, date(2027, 3, 10, 9, 30))

        // Timed event ending exactly at midnight should stay 1 day (exclusive end).
        let endsAtMidnight = EventDraft(
            calendarID: calID,
            title: "Late Session",
            startDate: date(2027, 3, 10, 22, 0),
            endDate: date(2027, 3, 11, 0, 0),
            timeZoneID: "UTC",
            isAllDay: false
        )
        let midnightAllDay = EventEditorLogic.convertDraft(endsAtMidnight, toAllDay: true, calendar: utcCalendar)
        XCTAssertEqual(midnightAllDay.startDate, date(2027, 3, 10, 0, 0))
        XCTAssertEqual(midnightAllDay.endDate, date(2027, 3, 11, 0, 0))

        // Overnight timed event spans 2 exclusive all-day days.
        let overnight = EventDraft(
            calendarID: calID,
            title: "Hacknight",
            startDate: date(2027, 3, 10, 22, 0),
            endDate: date(2027, 3, 11, 2, 0),
            timeZoneID: "UTC",
            isAllDay: false
        )
        let overnightAllDay = EventEditorLogic.convertDraft(overnight, toAllDay: true, calendar: utcCalendar)
        XCTAssertEqual(overnightAllDay.startDate, date(2027, 3, 10, 0, 0))
        XCTAssertEqual(overnightAllDay.endDate, date(2027, 3, 12, 0, 0))
    }

    func testNormalizedDateRangePreservesAllDayExclusivityWithoutAdding30Minutes() {
        let calID = UUID()
        let sameDayAllDay = EventDraft(
            calendarID: calID,
            title: "Holiday",
            startDate: date(2027, 5, 1, 8, 0),
            endDate: date(2027, 5, 1, 8, 0),
            timeZoneID: "UTC",
            isAllDay: true
        )
        let normalizedAllDay = EventEditorLogic.normalizedDateRange(for: sameDayAllDay, calendar: utcCalendar)
        XCTAssertEqual(normalizedAllDay.start, date(2027, 5, 1, 0, 0))
        XCTAssertEqual(normalizedAllDay.end, date(2027, 5, 2, 0, 0))

        let reversedTimed = EventDraft(
            calendarID: calID,
            title: "Quick Call",
            startDate: date(2027, 5, 1, 10, 0),
            endDate: date(2027, 5, 1, 9, 0),
            timeZoneID: "UTC",
            isAllDay: false
        )
        let normalizedTimed = EventEditorLogic.normalizedDateRange(for: reversedTimed, calendar: utcCalendar)
        XCTAssertEqual(normalizedTimed.start, date(2027, 5, 1, 10, 0))
        XCTAssertEqual(normalizedTimed.end, date(2027, 5, 1, 10, 30))
    }

    // MARK: - CalendarAppState Navigation & Isolation Edge Cases

    @MainActor
    func testStepPeriodMonthEndClampingAndLeapYear() {
        // Non-leap year: Jan 31, 2027 + 1 month -> Feb 28, 2027
        let state = CalendarAppState(
            selectedDate: date(2027, 1, 31, 12, 0),
            viewMode: .month
        )
        state.stepPeriod(by: 1, calendar: utcCalendar)
        XCTAssertEqual(utcCalendar.component(.year, from: state.selectedDate), 2027)
        XCTAssertEqual(utcCalendar.component(.month, from: state.selectedDate), 2)
        XCTAssertEqual(utcCalendar.component(.day, from: state.selectedDate), 28)

        // Leap year: Jan 31, 2028 + 1 month -> Feb 29, 2028
        let leapState = CalendarAppState(
            selectedDate: date(2028, 1, 31, 12, 0),
            viewMode: .month
        )
        leapState.stepPeriod(by: 1, calendar: utcCalendar)
        XCTAssertEqual(utcCalendar.component(.year, from: leapState.selectedDate), 2028)
        XCTAssertEqual(utcCalendar.component(.month, from: leapState.selectedDate), 2)
        XCTAssertEqual(utcCalendar.component(.day, from: leapState.selectedDate), 29)
    }

    @MainActor
    func testSlideDaysAndSlideVisibleWindowAcrossAllViewModes() {
        let anchor = date(2027, 1, 6, 12, 0) // Wednesday

        // Week mode: slideDays shifts visibleDateRange without snapping back to Monday
        let weekState = CalendarAppState(
            selectedDate: anchor,
            viewMode: .week,
            preferences: TaktPreferences(weekStartsOn: .monday)
        )
        weekState.recomputeVisibleDateRange(calendar: utcCalendar)
        let weekStartBefore = weekState.visibleDateRange.start
        weekState.slideDays(by: 1, calendar: utcCalendar)
        XCTAssertEqual(
            utcCalendar.dateComponents([.day], from: weekStartBefore, to: weekState.visibleDateRange.start).day,
            1
        )
        XCTAssertEqual(
            utcCalendar.dateComponents([.day], from: weekState.visibleDateRange.start, to: weekState.visibleDateRange.end).day,
            7
        )

        // Custom 2-9 days preserve column count
        for count in 2...9 {
            let customState = CalendarAppState(selectedDate: anchor, viewMode: .customDays(count))
            customState.recomputeVisibleDateRange(calendar: utcCalendar)
            let beforeStart = customState.visibleDateRange.start
            customState.slideDays(by: 2, calendar: utcCalendar)
            XCTAssertEqual(
                utcCalendar.dateComponents([.day], from: beforeStart, to: customState.visibleDateRange.start).day,
                2
            )
            XCTAssertEqual(
                utcCalendar.dateComponents([.day], from: customState.visibleDateRange.start, to: customState.visibleDateRange.end).day,
                count
            )
        }

        // Day mode
        let dayState = CalendarAppState(selectedDate: anchor, viewMode: .day)
        dayState.recomputeVisibleDateRange(calendar: utcCalendar)
        dayState.slideDays(by: -1, calendar: utcCalendar)
        XCTAssertEqual(dayState.visibleDateRange.start, date(2027, 1, 5, 0, 0))
        XCTAssertEqual(dayState.visibleDateRange.end, date(2027, 1, 6, 0, 0))

        // Month mode keeps full 42-day grid on slideVisibleWindow
        let monthState = CalendarAppState(selectedDate: anchor, viewMode: .month)
        monthState.slideVisibleWindow(toStart: date(2027, 2, 10), calendar: utcCalendar)
        XCTAssertEqual(
            utcCalendar.dateComponents([.day], from: monthState.visibleDateRange.start, to: monthState.visibleDateRange.end).day,
            42
        )

        // Agenda mode keeps 60-day window on slideVisibleWindow
        let agendaState = CalendarAppState(selectedDate: anchor, viewMode: .agenda)
        agendaState.slideVisibleWindow(toStart: date(2027, 2, 10), calendar: utcCalendar)
        XCTAssertEqual(
            utcCalendar.dateComponents([.day], from: agendaState.visibleDateRange.start, to: agendaState.visibleDateRange.end).day,
            60
        )
    }

    @MainActor
    func testIsolateCalendarRestoresPreviousVisibilityAndHandlesSwitching() {
        let acct = Account(provider: .local, displayName: "Local")
        let calA = CalendarSource(accountID: acct.id, remoteID: "a", title: "A")
        let calB = CalendarSource(accountID: acct.id, remoteID: "b", title: "B")
        let calC = CalendarSource(accountID: acct.id, remoteID: "c", title: "C")

        let state = CalendarAppState(
            visibleCalendarIDs: [calA.id, calC.id],
            accounts: [acct],
            calendars: [calA, calB, calC]
        )

        // Isolate A -> switch directly to B -> un-isolate B restores original {A, C}
        state.isolateCalendar(id: calA.id)
        XCTAssertEqual(state.isolatedCalendarID, calA.id)
        XCTAssertEqual(state.visibleCalendarIDs, [calA.id])

        state.isolateCalendar(id: calB.id)
        XCTAssertEqual(state.isolatedCalendarID, calB.id)
        XCTAssertEqual(state.visibleCalendarIDs, [calB.id])

        state.isolateCalendar(id: calB.id)
        XCTAssertNil(state.isolatedCalendarID)
        XCTAssertEqual(state.visibleCalendarIDs, [calA.id, calC.id])

        // If a calendar in the saved set was deleted, un-isolating excludes deleted IDs.
        state.isolateCalendar(id: calA.id)
        state.calendars = [calA, calB]
        state.isolateCalendar(id: calA.id)
        XCTAssertEqual(state.visibleCalendarIDs, [calA.id])
    }

    @MainActor
    func testToggleInspectorTransitionsFloatingDraftToInspector() {
        let calID = UUID()
        let draft = EventDraft(
            calendarID: calID,
            title: "New Meeting",
            startDate: date(2027, 1, 10, 9, 0),
            endDate: date(2027, 1, 10, 9, 30)
        )
        let state = CalendarAppState(
            editorPresentation: .popover(eventID: nil),
            isInspectorVisible: false,
            activeDraft: draft
        )

        state.toggleInspector()
        XCTAssertTrue(state.isInspectorVisible)
        XCTAssertEqual(state.editorPresentation, .inspector(eventID: nil))
        XCTAssertEqual(state.activeDraft?.id, draft.id)

        state.toggleInspector()
        XCTAssertFalse(state.isInspectorVisible)
        XCTAssertEqual(state.editorPresentation, .hidden)
    }

    // MARK: - ReminderSchedulePlanner Edge Cases

    func testReminderPlannerDSTTransitionAndAlreadyStartedEvents() {
        var nyCal = Calendar(identifier: .gregorian)
        nyCal.timeZone = TimeZone(identifier: "America/New_York")!

        // Spring forward in America/New_York: 2027-03-14 02:00 EST -> 03:00 EDT.
        // Event at 03:30 EDT with 60-minute reminder fires at 01:30 EST (60 real minutes earlier).
        let springStart = date(2027, 3, 14, 3, 30, calendar: nyCal)
        let springEnd = date(2027, 3, 14, 4, 30, calendar: nyCal)
        let nowBeforeSpring = date(2027, 3, 14, 1, 0, calendar: nyCal)

        let springOcc = makeOccurrence(
            title: "DST Morning Call",
            masterStart: springStart,
            masterEnd: springEnd,
            timeZoneID: "America/New_York",
            remindersJSON: #"[{"method":"popup","minutes":60}]"#
        )
        let alreadyStarted = makeOccurrence(
            title: "In Progress",
            masterStart: nowBeforeSpring.addingTimeInterval(-600),
            masterEnd: nowBeforeSpring.addingTimeInterval(1_800),
            timeZoneID: "America/New_York",
            remindersJSON: #"[{"method":"popup","minutes":0}]"#
        )

        let planned = ReminderSchedulePlanner.plan(
            occurrences: [springOcc, alreadyStarted],
            now: nowBeforeSpring,
            defaultOffsetMinutes: 10
        )

        XCTAssertEqual(planned.map(\.title), ["DST Morning Call"])
        XCTAssertEqual(
            springStart.timeIntervalSince(planned[0].fireDate),
            3_600,
            accuracy: 0.1
        )
        XCTAssertEqual(nyCal.component(.hour, from: planned[0].fireDate), 1)
        XCTAssertEqual(nyCal.component(.minute, from: planned[0].fireDate), 30)
    }

    func testReminderPlannerSupportsMixedICSAndGoogleAndCapsAt64() {
        let base = date(2027, 6, 1, 9, 0)
        var occurrences: [EventOccurrence] = []

        for idx in 1...80 {
            let start = base.addingTimeInterval(Double(idx * 30) * 60)
            let end = start.addingTimeInterval(1_800)
            let json = idx.isMultiple(of: 2)
                ? #"[{"method":"popup","minutes":10}]"#
                : #"{"useDefault":false,"overrides":[{"method":"popup","minutes":10}]}"#
            occurrences.append(
                makeOccurrence(
                    title: "Event \(idx)",
                    masterStart: start,
                    masterEnd: end,
                    remindersJSON: json
                )
            )
        }

        // Add a declined event that would otherwise sort first.
        let declinedID = UUID()
        let declined = makeOccurrence(
            eventID: declinedID,
            title: "Declined Early",
            masterStart: base.addingTimeInterval(15 * 60),
            masterEnd: base.addingTimeInterval(45 * 60),
            remindersJSON: #"[{"method":"popup","minutes":5}]"#
        )
        occurrences.append(declined)

        let planned = ReminderSchedulePlanner.plan(
            occurrences: occurrences,
            now: base,
            declinedEventIDs: [declinedID]
        )

        XCTAssertEqual(planned.count, ReminderSchedulePlanner.maxPendingNotifications)
        XCTAssertEqual(planned.first?.title, "Event 1")
        XCTAssertEqual(planned.last?.title, "Event 64")
        XCTAssertFalse(planned.contains(where: { $0.eventID == declinedID }))
    }
}
