import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class MenuBarSettingsTests: XCTestCase {
    private var calendar: Calendar!
    private var baseDate: Date!
    private var calendarID: UUID!

    override func setUp() {
        super.setUp()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // Thursday, Dec 31, 2026 10:00:00 UTC
        baseDate = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 10, minute: 0, second: 0))!
        calendarID = UUID()
    }

    private func makeOccurrence(
        id: UUID = UUID(),
        calendarID: UUID? = nil,
        title: String,
        startOffsetMinutes: Int,
        durationMinutes: Int = 30,
        isAllDay: Bool = false,
        status: EventStatus = .confirmed,
        eventType: EventType = .default,
        remindersJSON: String? = nil,
        timeZoneID: String = "UTC"
    ) -> EventOccurrence {
        let start = baseDate.addingTimeInterval(TimeInterval(startOffsetMinutes * 60))
        let end = start.addingTimeInterval(TimeInterval(durationMinutes * 60))
        let event = Event(
            id: id,
            calendarID: calendarID ?? self.calendarID,
            title: title,
            startDate: start,
            endDate: end,
            timeZoneID: timeZoneID,
            isAllDay: isAllDay,
            status: status,
            eventType: eventType,
            remindersJSON: remindersJSON
        )
        return EventOccurrence(masterEvent: event, occurrenceStart: start, occurrenceEnd: end)
    }

    // MARK: - TaktMenuBarFormatter: Status Item Title

    func testStatusItemOngoingEventShowsRemainingTime() {
        let ongoing = makeOccurrence(title: "Design Review", startOffsetMinutes: -26, durationMinutes: 30)
        let upcoming = makeOccurrence(title: "Standup", startOffsetMinutes: 12)

        let result = TaktMenuBarFormatter.statusItemContent(
            occurrences: [upcoming, ongoing],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: 60)
        )

        XCTAssertEqual(result.title, "Design Review · 4m left")
        XCTAssertTrue(result.isOngoing)
        XCTAssertEqual(result.targetOccurrence?.id, ongoing.id)
    }

    func testStatusItemUpcomingInsideLookahead() {
        let standup = makeOccurrence(title: "Standup", startOffsetMinutes: 12)

        let result = TaktMenuBarFormatter.statusItemContent(
            occurrences: [standup],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: 60)
        )

        XCTAssertEqual(result.title, "Standup in 12m")
        XCTAssertFalse(result.isOngoing)
        XCTAssertEqual(result.targetOccurrence?.id, standup.id)
    }

    func testStatusItemOutsideLookaheadCollapsesToIconOnly() {
        let later = makeOccurrence(title: "Afternoon Sync", startOffsetMinutes: 90)

        let result = TaktMenuBarFormatter.statusItemContent(
            occurrences: [later],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: 60)
        )

        XCTAssertNil(result.title)
        XCTAssertEqual(result.accessibilityLabel, "Takt")
        XCTAssertNil(result.targetOccurrence)
    }

    func testStatusItemLookaheadModes30m60m120mAndIconOnly() {
        let in45 = makeOccurrence(title: "Design Critique", startOffsetMinutes: 45)
        let in95 = makeOccurrence(title: "Planning", startOffsetMinutes: 95)

        XCTAssertNil(
            TaktMenuBarFormatter.statusItemContent(occurrences: [in45], now: baseDate, mode: .iconOnly).title
        )
        XCTAssertNil(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [in45],
                now: baseDate,
                mode: .countdown(lookaheadMinutes: 30)
            ).title
        )
        XCTAssertEqual(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [in45],
                now: baseDate,
                mode: .countdown(lookaheadMinutes: 60)
            ).title,
            "Design Critique in 45m"
        )
        XCTAssertNil(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [in95],
                now: baseDate,
                mode: .countdown(lookaheadMinutes: 60)
            ).title
        )
        XCTAssertEqual(
            TaktMenuBarFormatter.statusItemContent(
                occurrences: [in95],
                now: baseDate,
                mode: .countdown(lookaheadMinutes: 120)
            ).title,
            "Planning in 1h 35m"
        )
    }

    func testStatusItemExcludesAllDayCancelledWorkingLocationAndHiddenCalendars() {
        let hiddenCalendarID = UUID()
        let allDay = makeOccurrence(title: "Company Holiday", startOffsetMinutes: -600, durationMinutes: 1_440, isAllDay: true)
        let cancelled = makeOccurrence(title: "Cancelled Sync", startOffsetMinutes: 5, status: .cancelled)
        let workingLoc = makeOccurrence(title: "Office", startOffsetMinutes: 5, eventType: .workingLocation)
        let hidden = makeOccurrence(calendarID: hiddenCalendarID, title: "Secret", startOffsetMinutes: 10)

        let result = TaktMenuBarFormatter.statusItemContent(
            occurrences: [allDay, cancelled, workingLoc, hidden],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: 60),
            visibleCalendarIDs: [calendarID]
        )

        XCTAssertNil(result.title)
        XCTAssertNil(result.targetOccurrence)
    }

    func testStatusItemTruncatesLongTitlesCleanly() {
        let longEvent = makeOccurrence(
            title: "Quarterly Architecture and Reliability Alignment Review",
            startOffsetMinutes: 8
        )
        let result = TaktMenuBarFormatter.statusItemContent(
            occurrences: [longEvent],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: 60),
            maxTitleLength: 20
        )

        XCTAssertNotNil(result.title)
        XCTAssertTrue(result.title?.contains("… in 8m") == true)
        XCTAssertTrue(result.accessibilityLabel.contains("Quarterly Architecture"))
    }

    // MARK: - TaktMenuBarFormatter: Popover Header & Day Sections

    func testPopoverHeaderRelativeFormatsAndEmptyState() {
        // Empty
        let empty = TaktMenuBarFormatter.popoverHeader(occurrences: [], now: baseDate)
        XCTAssertEqual(empty.title, "No upcoming events")
        XCTAssertTrue(empty.isEmpty)

        // All-day only -> still No upcoming events in timed header
        let allDay = makeOccurrence(title: "New Year's Eve", startOffsetMinutes: -600, durationMinutes: 1_440, isAllDay: true)
        let allDayOnly = TaktMenuBarFormatter.popoverHeader(occurrences: [allDay], now: baseDate)
        XCTAssertEqual(allDayOnly.title, "No upcoming events")
        XCTAssertTrue(allDayOnly.isEmpty)

        // Upcoming in 12 min
        let standup = makeOccurrence(title: "Standup", startOffsetMinutes: 12)
        let upcomingHeader = TaktMenuBarFormatter.popoverHeader(occurrences: [standup], now: baseDate)
        XCTAssertEqual(upcomingHeader.title, "Starting in 12 min")
        XCTAssertFalse(upcomingHeader.isEmpty)
        XCTAssertFalse(upcomingHeader.isOngoing)

        // Ongoing 4m left
        let active = makeOccurrence(title: "Design Review", startOffsetMinutes: -26, durationMinutes: 30)
        let activeHeader = TaktMenuBarFormatter.popoverHeader(occurrences: [active], now: baseDate)
        XCTAssertEqual(activeHeader.title, "Design Review · 4m left")
        XCTAssertTrue(activeHeader.isOngoing)

        // Long ongoing event ending in 1 day 5 h 4 min
        let longActive = makeOccurrence(
            title: "Hackathon",
            startOffsetMinutes: -60,
            durationMinutes: 60 + 1_440 + (5 * 60) + 4
        )
        let longHeader = TaktMenuBarFormatter.popoverHeader(occurrences: [longActive], now: baseDate)
        XCTAssertEqual(longHeader.title, "Ending in 1 day 5 h 4 min")
        XCTAssertTrue(longHeader.isOngoing)
    }

    func testPopoverDaySectionsIncludeAllDayAndFormatHeaders() {
        let allDayToday = makeOccurrence(title: "Year End", startOffsetMinutes: -600, durationMinutes: 1_440, isAllDay: true)
        let todayTimed = makeOccurrence(title: "Standup", startOffsetMinutes: 30)
        let tomorrowTimed = makeOccurrence(title: "New Year Brunch", startOffsetMinutes: 1_440 + 60)
        let satJan2 = makeOccurrence(title: "Deep Work", startOffsetMinutes: (2 * 1_440) + 120)
        let cancelled = makeOccurrence(title: "Skip Me", startOffsetMinutes: 15, status: .cancelled)

        let sections = TaktMenuBarFormatter.upcomingDaySections(
            occurrences: [satJan2, todayTimed, allDayToday, tomorrowTimed, cancelled],
            now: baseDate,
            visibleCalendarIDs: [calendarID],
            horizonDays: 7,
            calendar: calendar
        )

        XCTAssertEqual(sections.map(\.title), ["Today", "Tomorrow", "Sat Jan 2, 2027"])
        // All-day event appears first in Today's section inside popover
        XCTAssertEqual(sections[0].occurrences.map(\.masterEvent.title), ["Year End", "Standup"])
        XCTAssertEqual(sections[1].occurrences.map(\.masterEvent.title), ["New Year Brunch"])
        XCTAssertEqual(sections[2].occurrences.map(\.masterEvent.title), ["Deep Work"])
    }

    func testRowTimeFormattingAndRefreshBoundary() {
        let allDay = makeOccurrence(title: "Holiday", startOffsetMinutes: 0, isAllDay: true)
        let timed = makeOccurrence(title: "Check-in", startOffsetMinutes: 210) // 13:30 UTC
        let utc = TimeZone(secondsFromGMT: 0)!

        XCTAssertEqual(TaktMenuBarFormatter.formatRowTime(occurrence: allDay, uses24HourTime: true, timeZone: utc), "All-day")
        XCTAssertEqual(TaktMenuBarFormatter.formatRowTime(occurrence: timed, uses24HourTime: true, timeZone: utc), "13:30")
        XCTAssertEqual(TaktMenuBarFormatter.formatRowTime(occurrence: timed, uses24HourTime: false, timeZone: utc), "1:30 PM")

        let atSecond12 = baseDate.addingTimeInterval(12)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: atSecond12), 18, accuracy: 0.001)
    }

    // MARK: - ReminderSchedulePlanner

    func testReminderPlannerDefaultAndCustomOverrides() {
        let defaultEvent = makeOccurrence(title: "Default Reminder", startOffsetMinutes: 30)
        let customJSON = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":15},{"method":"popup","minutes":5},{"method":"email","minutes":60}]}"#
        let customEvent = makeOccurrence(title: "Custom Reminder", startOffsetMinutes: 60, remindersJSON: customJSON)
        let disabledJSON = #"{"useDefault":false,"overrides":[]}"#
        let disabledEvent = makeOccurrence(title: "Silent", startOffsetMinutes: 45, remindersJSON: disabledJSON)

        let planned = ReminderSchedulePlanner.plan(
            occurrences: [defaultEvent, customEvent, disabledEvent],
            now: baseDate,
            defaultOffsetMinutes: 10
        )

        XCTAssertEqual(planned.count, 3)
        XCTAssertEqual(planned.map(\.title), ["Default Reminder", "Custom Reminder", "Custom Reminder"])
        XCTAssertEqual(planned.map(\.offsetMinutes), [10, 15, 5])
    }

    func testReminderPlannerExcludesDeclinedCancelledAllDayAndPastFireDates() {
        let declinedID = UUID()
        let attendeeDeclinedID = UUID()

        let declinedBySet = makeOccurrence(id: declinedID, title: "Declined Set", startOffsetMinutes: 30)
        let declinedByAttendee = makeOccurrence(id: attendeeDeclinedID, title: "Declined Self", startOffsetMinutes: 35)
        let cancelled = makeOccurrence(title: "Cancelled", startOffsetMinutes: 40, status: .cancelled)
        let allDay = makeOccurrence(title: "Holiday", startOffsetMinutes: 60, durationMinutes: 1_440, isAllDay: true)
        let tooSoon = makeOccurrence(title: "Already Past Alert", startOffsetMinutes: 5) // 5 - 10 = -5 min <= now
        let valid = makeOccurrence(title: "Valid Meeting", startOffsetMinutes: 25)

        let attendees: [UUID: [EventAttendee]] = [
            attendeeDeclinedID: [
                EventAttendee(
                    eventID: attendeeDeclinedID,
                    email: "me@example.com",
                    responseStatus: .declined,
                    isSelf: true
                )
            ]
        ]

        let planned = ReminderSchedulePlanner.plan(
            occurrences: [declinedBySet, declinedByAttendee, cancelled, allDay, tooSoon, valid],
            now: baseDate,
            defaultOffsetMinutes: 10,
            declinedEventIDs: [declinedID],
            attendeesByEventID: attendees
        )

        XCTAssertEqual(planned.map(\.title), ["Valid Meeting"])
    }

    func testReminderPlannerDeduplicatesAcrossDuplicateOccurrencesAndOverrides() {
        let sharedID = UUID()
        let duplicateOverrideJSON = #"{"useDefault":false,"overrides":[{"method":"popup","minutes":10},{"method":"popup","minutes":10}]}"#
        let occA = makeOccurrence(id: sharedID, title: "Standup", startOffsetMinutes: 30, remindersJSON: duplicateOverrideJSON)
        let occB = makeOccurrence(id: sharedID, title: "Standup", startOffsetMinutes: 30, remindersJSON: duplicateOverrideJSON)

        let planned = ReminderSchedulePlanner.plan(
            occurrences: [occA, occB],
            now: baseDate,
            defaultOffsetMinutes: 10
        )

        XCTAssertEqual(planned.count, 1)
    }

    func testReminderPlannerCapsAt64SoonestReminders() {
        let events = (1...100).map { index in
            makeOccurrence(
                title: "Event \(index)",
                startOffsetMinutes: 20 + (index * 10)
            )
        }.reversed()

        let planned = ReminderSchedulePlanner.plan(
            occurrences: Array(events),
            now: baseDate,
            defaultOffsetMinutes: 10
        )

        XCTAssertEqual(planned.count, ReminderSchedulePlanner.maxPendingNotifications)
        XCTAssertEqual(planned.count, 64)
        XCTAssertEqual(planned.first?.title, "Event 1")
        XCTAssertEqual(planned.last?.title, "Event 64")
    }

    func testReminderPlannerReconcileRemovesStaleIDsAfterEditReschedule() {
        let eventID = UUID()
        let original = makeOccurrence(id: eventID, title: "Design Sync", startOffsetMinutes: 60)
        let rescheduled = makeOccurrence(id: eventID, title: "Design Sync (Moved)", startOffsetMinutes: 120)

        let firstPlan = ReminderSchedulePlanner.plan(occurrences: [original], now: baseDate, defaultOffsetMinutes: 10)
        let existingIDs = Set(firstPlan.map(\.id)).union(["unrelated.notification.id"])

        let secondPlan = ReminderSchedulePlanner.plan(occurrences: [rescheduled], now: baseDate, defaultOffsetMinutes: 10)
        let diff = ReminderSchedulePlanner.reconcile(existingPendingIDs: existingIDs, desired: secondPlan)

        // Old Takt reminder removed, unrelated OS notification untouched, new reminder upserted
        XCTAssertEqual(diff.toRemove, firstPlan.map(\.id))
        XCTAssertEqual(diff.toUpsert.map(\.title), ["Design Sync (Moved)"])
        XCTAssertNotEqual(diff.toUpsert.first?.id, firstPlan.first?.id)
    }

    // MARK: - Dock Policy & Launch at Login Bundle Guard

    @MainActor
    func testDockActivationPolicyZombieStateGuard() {
        XCTAssertEqual(
            TaktMenuBarController.resolvedActivationPolicy(
                dockMenuBarMode: .dockAndMenuBar,
                showMenuBarIcon: true,
                hasVisibleWindows: false
            ),
            .regular
        )
        XCTAssertEqual(
            TaktMenuBarController.resolvedActivationPolicy(
                dockMenuBarMode: .hideDockWhenWindowClosed,
                showMenuBarIcon: true,
                hasVisibleWindows: false
            ),
            .accessory
        )
        XCTAssertEqual(
            TaktMenuBarController.resolvedActivationPolicy(
                dockMenuBarMode: .hideDockWhenWindowClosed,
                showMenuBarIcon: true,
                hasVisibleWindows: true
            ),
            .regular
        )
        // Zombie-state guard: hiding menu bar icon always forces Dock visibility (.regular).
        XCTAssertEqual(
            TaktMenuBarController.resolvedActivationPolicy(
                dockMenuBarMode: .hideDockWhenWindowClosed,
                showMenuBarIcon: false,
                hasVisibleWindows: false
            ),
            .regular
        )
    }

    @MainActor
    func testLaunchAtLoginBundleLocationWarnings() {
        XCTAssertNotNil(SystemLaunchAtLoginService.bundleLocationWarning(for: URL(fileURLWithPath: "/usr/local/bin/TaktMVP")))
        XCTAssertNotNil(SystemLaunchAtLoginService.bundleLocationWarning(for: URL(fileURLWithPath: "/Volumes/Takt/Takt.app")))
        XCTAssertNil(SystemLaunchAtLoginService.bundleLocationWarning(for: URL(fileURLWithPath: "/Applications/Takt.app")))
    }
}
