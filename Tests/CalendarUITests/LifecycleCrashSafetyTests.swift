import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

@MainActor
final class LifecycleCrashSafetyTests: XCTestCase {
    private let baseDate: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return calendar.date(from: DateComponents(year: 2027, month: 1, day: 15, hour: 10, minute: 0, second: 0)) ?? Date()
    }()
    private let calendarID = UUID()

    private func makeOccurrence(
        id: UUID = UUID(),
        calendarID: UUID? = nil,
        title: String = "Sync",
        start: Date? = nil,
        end: Date? = nil,
        isAllDay: Bool = false,
        status: EventStatus = .confirmed,
        eventType: EventType = .default,
        remindersJSON: String? = nil
    ) -> EventOccurrence {
        let effectiveStart = start ?? baseDate.addingTimeInterval(600)
        let effectiveEnd = end ?? effectiveStart.addingTimeInterval(1_800)
        let event = Event(
            id: id,
            calendarID: calendarID ?? self.calendarID,
            title: title,
            startDate: effectiveStart,
            endDate: effectiveEnd,
            timeZoneID: "UTC",
            isAllDay: isAllDay,
            status: status,
            eventType: eventType,
            remindersJSON: remindersJSON
        )
        return EventOccurrence(masterEvent: event, occurrenceStart: effectiveStart, occurrenceEnd: effectiveEnd)
    }

    // MARK: - TaktMenuBarController Lifecycle & Reentrancy

    func testMenuBarControllerPopoverOperationsBeforeStartAndAfterStopAreSafe() {
        let state = CalendarAppState(preferences: TaktPreferences())
        let controller = TaktMenuBarController(state: state)

        controller.openPopover(now: baseDate)
        controller.togglePopover()
        controller.closePopover()
        controller.stop()
        controller.stop()

        XCTAssertFalse(controller.isRunning)
    }

    func testMenuBarControllerRefreshAfterStopDoesNotRestart() {
        var prefs = TaktPreferences()
        prefs.showMenuBarIcon = false
        let state = CalendarAppState(preferences: prefs)
        let controller = TaktMenuBarController(state: state)

        controller.start()
        XCTAssertTrue(controller.isRunning)

        controller.stop()
        XCTAssertFalse(controller.isRunning)

        controller.refresh(now: baseDate)
        controller.refresh(now: Date(timeIntervalSince1970: .nan))
        controller.refresh(now: .distantFuture)
        controller.togglePopover()
        controller.openPopover(now: baseDate)
        controller.closePopover()

        XCTAssertFalse(controller.isRunning)
    }

    func testMenuBarControllerStartStopRepeatedAndDeinitWithoutStop() {
        var prefs = TaktPreferences()
        prefs.showMenuBarIcon = false
        let state = CalendarAppState(preferences: prefs)

        do {
            let controller = TaktMenuBarController(state: state)
            controller.start()
            controller.start()
            XCTAssertTrue(controller.isRunning)
            // Intentionally do not call stop() to verify deinit safety.
        }

        let policy = TaktMenuBarController.resolvedActivationPolicy(
            dockMenuBarMode: .hideDockWhenWindowClosed,
            showMenuBarIcon: false,
            hasVisibleWindows: false
        )
        XCTAssertEqual(policy, .regular)
    }

    func testMenuBarControllerHandlesNonFiniteNowOnRefresh() {
        var prefs = TaktPreferences()
        prefs.showMenuBarIcon = false
        let state = CalendarAppState(preferences: prefs)
        state.occurrences = [makeOccurrence(title: "Test\0Title\u{0007}\u{001B}")]
        let controller = TaktMenuBarController(state: state)

        controller.start()
        controller.refresh(now: Date(timeIntervalSince1970: .nan))
        controller.refresh(now: Date(timeIntervalSince1970: .infinity))
        controller.refresh(now: Date(timeIntervalSince1970: -.infinity))
        controller.stop()
    }

    // MARK: - TaktMenuBarFormatter Edge Cases & Overflow Safety

    func testSanitizedTitleHandlesEmptyControlCharsEmojiAndHugeStrings() {
        XCTAssertEqual(TaktMenuBarFormatter.sanitizedTitle(""), "Untitled")
        XCTAssertEqual(TaktMenuBarFormatter.sanitizedTitle("   \n\r\t\u{2028}\u{2029}  "), "Untitled")
        XCTAssertEqual(TaktMenuBarFormatter.sanitizedTitle("\0\u{0007}\u{001B}\u{007F}"), "Untitled")

        let controlMixed = "Standup\0\u{0007}\nwith\t\u{001B}Team\u{2028}🎉"
        let cleaned = TaktMenuBarFormatter.sanitizedTitle(controlMixed)
        XCTAssertEqual(cleaned, "Standup with Team 🎉")
        XCTAssertFalse(cleaned.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) })

        let emojiTitle = "👨‍👩‍👧‍👦 Family Trip 🇺🇸"
        XCTAssertEqual(TaktMenuBarFormatter.sanitizedTitle(emojiTitle), emojiTitle)

        let hugeTitle = String(repeating: "A", count: 100_000)
        let sanitizedHuge = TaktMenuBarFormatter.sanitizedTitle(hugeTitle)
        XCTAssertFalse(sanitizedHuge.isEmpty)
        XCTAssertLessThanOrEqual(sanitizedHuge.count, 1_024)
    }

    func testTruncateHandlesTinyLimitsAndEmoji() {
        XCTAssertEqual(TaktMenuBarFormatter.truncate("Hello World", maxLength: 0), "Hel…")
        XCTAssertEqual(TaktMenuBarFormatter.truncate("Hello World", maxLength: -10), "Hel…")
        XCTAssertEqual(TaktMenuBarFormatter.truncate("👨‍👩‍👧‍👦🇺🇸🎉🎊🚀🔥", maxLength: 4), "👨‍👩‍👧‍👦🇺🇸🎉…")
        XCTAssertEqual(TaktMenuBarFormatter.truncate("Short", maxLength: 24), "Short")
    }

    func testDurationsDoNotOverflowOnNonFiniteOrHugeSeconds() {
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: 0), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: -600), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: .nan), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: .infinity), "1m")
        XCTAssertEqual(TaktMenuBarFormatter.compactDuration(seconds: -.infinity), "1m")
        XCTAssertFalse(TaktMenuBarFormatter.compactDuration(seconds: 1e20).isEmpty)

        XCTAssertEqual(TaktMenuBarFormatter.verboseDuration(seconds: .nan), "1 min")
        XCTAssertEqual(TaktMenuBarFormatter.verboseDuration(seconds: .infinity), "1 min")
        XCTAssertFalse(TaktMenuBarFormatter.verboseDuration(seconds: 1e20).isEmpty)
    }

    func testNextTickDelayHandlesNonFiniteInputs() {
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: Date(timeIntervalSince1970: .nan)), 30.0)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: Date(timeIntervalSince1970: .infinity)), 30.0)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: baseDate, interval: .nan), 30.0)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: baseDate, interval: 0), 1.0)
        XCTAssertEqual(TaktMenuBarFormatter.nextTickDelay(now: baseDate, interval: -15), 1.0)
    }

    func testStatusItemContentAndDaySectionsHandleExtremeLookaheadAndHorizon() {
        let upcoming = makeOccurrence(title: "Review", start: baseDate.addingTimeInterval(300))

        let hugeLookahead = TaktMenuBarFormatter.statusItemContent(
            occurrences: [upcoming],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: Int.max)
        )
        XCTAssertEqual(hugeLookahead.title, "Review in 5m")

        let minLookahead = TaktMenuBarFormatter.statusItemContent(
            occurrences: [upcoming],
            now: baseDate,
            mode: .countdown(lookaheadMinutes: Int.min)
        )
        XCTAssertNil(minLookahead.title)

        let nanNow = TaktMenuBarFormatter.statusItemContent(
            occurrences: [upcoming],
            now: Date(timeIntervalSince1970: .nan),
            mode: .countdown(lookaheadMinutes: 60)
        )
        XCTAssertNil(nanNow.title)

        let badOcc = makeOccurrence(
            title: "Bad",
            start: Date(timeIntervalSince1970: .nan),
            end: Date(timeIntervalSince1970: .infinity)
        )
        let sections = TaktMenuBarFormatter.upcomingDaySections(
            occurrences: [badOcc, upcoming],
            now: baseDate,
            horizonDays: Int.max
        )
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections.first?.occurrences.count, 1)

        XCTAssertTrue(
            TaktMenuBarFormatter.upcomingDaySections(
                occurrences: [upcoming],
                now: Date(timeIntervalSince1970: .nan),
                horizonDays: 7
            ).isEmpty
        )
    }

    // MARK: - ReminderSchedulePlanner Overflow & Malformed Payload Safety

    func testNotificationIdentifierHandlesNonFiniteAndExtremeDates() {
        let id = UUID()
        let extremeDates: [Date] = [
            .distantPast,
            .distantFuture,
            Date(timeIntervalSince1970: .nan),
            Date(timeIntervalSince1970: .infinity),
            Date(timeIntervalSince1970: -.infinity),
            Date(timeIntervalSince1970: 1e30),
            Date(timeIntervalSince1970: -1e30)
        ]
        for date in extremeDates {
            let identifier = ReminderSchedulePlanner.notificationIdentifier(
                eventID: id,
                occurrenceStart: date,
                offsetMinutes: 10
            )
            XCTAssertTrue(identifier.hasPrefix(ReminderSchedulePlanner.identifierPrefix))
        }
    }

    func testPlanHandlesNonFiniteDatesMalformedJSONAndHugeOffsets() {
        let valid = makeOccurrence(
            title: "Launch\0\nParty 🎉",
            start: baseDate.addingTimeInterval(3_600),
            remindersJSON: "{\"useDefault\":false,\"overrides\":[{\"method\":\"popup\",\"minutes\":10}]}"
        )
        let malformed = makeOccurrence(
            title: "Malformed JSON",
            start: baseDate.addingTimeInterval(3_600),
            remindersJSON: "{not valid json"
        )
        let hugeOffset = makeOccurrence(
            title: "Huge Offset",
            start: baseDate.addingTimeInterval(3_600),
            remindersJSON: "{\"useDefault\":false,\"overrides\":[{\"method\":\"popup\",\"minutes\":999999999999}]}"
        )
        let nanOcc = makeOccurrence(
            title: "NaN",
            start: Date(timeIntervalSince1970: .nan),
            end: Date(timeIntervalSince1970: .nan)
        )

        let planned = ReminderSchedulePlanner.plan(
            occurrences: [valid, malformed, hugeOffset, nanOcc],
            now: baseDate,
            defaultOffsetMinutes: 10
        )

        XCTAssertEqual(planned.count, 2)
        XCTAssertTrue(planned.allSatisfy { $0.fireDate.timeIntervalSince1970.isFinite })
        XCTAssertTrue(planned.contains { $0.title == "Launch Party 🎉" })

        XCTAssertTrue(
            ReminderSchedulePlanner.plan(
                occurrences: [valid],
                now: Date(timeIntervalSince1970: .nan)
            ).isEmpty
        )
    }

    func testReconcilePreservesNonTaktNotificationsAndRemovesStale() {
        let valid = makeOccurrence(
            title: "Standup",
            start: baseDate.addingTimeInterval(1_800)
        )
        let desired = ReminderSchedulePlanner.plan(occurrences: [valid], now: baseDate)
        let existing: Set<String> = [
            "other.app.notification",
            "\(ReminderSchedulePlanner.identifierPrefix)stale.1.10"
        ]
        let diff = ReminderSchedulePlanner.reconcile(existingPendingIDs: existing, desired: desired)

        XCTAssertEqual(diff.toRemove, ["\(ReminderSchedulePlanner.identifierPrefix)stale.1.10"])
        XCTAssertEqual(diff.toUpsert.count, 1)
    }
}
