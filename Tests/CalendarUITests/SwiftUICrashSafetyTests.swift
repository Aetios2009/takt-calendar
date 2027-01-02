import AppKit
import CalendarCore
@testable import CalendarUI
import Foundation
import SwiftUI
import XCTest

final class SwiftUICrashSafetyTests: XCTestCase {
    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return cal
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)) ?? Date()
    }

    // MARK: - TaktKeyboardMonitorView.Coordinator

    @MainActor
    func testKeyboardMonitorCoordinatorStartStopBalanceAndDismantle() {
        let coordinator = TaktKeyboardMonitorView.Coordinator(
            isTextInputFocused: { false },
            handleEvent: { _ in false }
        )
        let view = NSView(frame: .zero)
        coordinator.hostingView = view

        XCTAssertFalse(coordinator.isMonitoring)

        coordinator.startMonitoring()
        XCTAssertTrue(coordinator.isMonitoring)

        // Calling startMonitoring again must be idempotent.
        coordinator.startMonitoring()
        XCTAssertTrue(coordinator.isMonitoring)

        TaktKeyboardMonitorView.dismantleNSView(view, coordinator: coordinator)
        XCTAssertFalse(coordinator.isMonitoring)
        XCTAssertNil(coordinator.hostingView)

        // Calling stopMonitoring again must be safe.
        coordinator.stopMonitoring()
        XCTAssertFalse(coordinator.isMonitoring)
    }

    @MainActor
    func testKeyboardMonitorCoordinatorDeinitCleansUpMonitor() {
        weak var weakCoordinator: TaktKeyboardMonitorView.Coordinator?
        autoreleasepool {
            let coordinator = TaktKeyboardMonitorView.Coordinator(
                isTextInputFocused: { false },
                handleEvent: { _ in false }
            )
            weakCoordinator = coordinator
            coordinator.startMonitoring()
            XCTAssertTrue(coordinator.isMonitoring)
        }
        XCTAssertNil(weakCoordinator)
    }

    @MainActor
    func testKeyboardMonitorWindowAndResponderNilSafety() {
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.shouldMonitorEvent(eventWindow: nil, hostingWindow: nil))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isComposingTextInput(in: nil))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isFirstResponderTextInput(in: nil))
        XCTAssertFalse(TaktKeyboardMonitorView.Coordinator.isResponderTextInput(nil))
    }

    // MARK: - TaktWindowChromeConfigurator

    @MainActor
    func testWindowChromeConfiguratorNilWindowIsSafe() {
        let view = TaktWindowChromeConfigurator.ChromeConfiguratorView()
        view.theme = .taktDark
        view.applyWindowChrome()
        view.theme = .taktLight
        view.applyWindowChrome()
        XCTAssertNil(view.window)
    }

    // MARK: - EventEditorLogic

    func testEventEditorLogicTreatsCancelledEventsAsReadOnly() {
        let calendar = CalendarSource(
            accountID: UUID(),
            remoteID: "primary",
            title: "Work",
            colorHex: "#5B8DEF",
            isReadOnly: false,
            accessRole: .owner
        )
        let cancelledEvent = Event(
            calendarID: calendar.id,
            title: "Cancelled Meeting",
            startDate: date(2027, 1, 10, 9, 0),
            endDate: date(2027, 1, 10, 10, 0),
            status: .cancelled,
            isOrganizer: true,
            guestsCanModify: true
        )
        XCTAssertTrue(EventEditorLogic.isReadOnly(calendar: calendar, event: cancelledEvent))

        let confirmedEvent = Event(
            calendarID: calendar.id,
            title: "Active Meeting",
            startDate: date(2027, 1, 10, 9, 0),
            endDate: date(2027, 1, 10, 10, 0),
            status: .confirmed,
            isOrganizer: true,
            guestsCanModify: true
        )
        XCTAssertFalse(EventEditorLogic.isReadOnly(calendar: calendar, event: confirmedEvent))
    }

    func testEventEditorLogicSafeWeekdayNameHandlesMalformedSymbolsAndIndices() {
        XCTAssertEqual(
            EventEditorLogic.safeWeekdayName(for: 1, calendar: utcCalendar, symbolsOverride: []),
            "Sunday"
        )
        XCTAssertEqual(
            EventEditorLogic.safeWeekdayName(for: 7, calendar: utcCalendar, symbolsOverride: ["Sun", "Mon"]),
            "Saturday"
        )
        XCTAssertEqual(
            EventEditorLogic.safeWeekdayName(for: -5, calendar: utcCalendar, symbolsOverride: ["Sun", "Mon"]),
            "Sun"
        )
        XCTAssertEqual(
            EventEditorLogic.safeWeekdayName(for: 99, calendar: utcCalendar, symbolsOverride: ["Sun", "Mon"]),
            "Saturday"
        )
    }

    func testEventEditorLogicRepeatPresetsAndEmptyCalendarDraft() {
        let presets = EventEditorLogic.repeatPresets(
            for: date(2027, 1, 15, 10, 0),
            timeZoneID: "Invalid/TimeZone_ID"
        )
        XCTAssertEqual(presets.count, 6)
        XCTAssertNil(presets.first?.rrule)

        let draft = EventEditorLogic.makeNewDraft(
            selectedDate: date(2027, 1, 15, 10, 0),
            calendars: [],
            accounts: [],
            visibleCalendarIDs: []
        )
        XCTAssertNil(draft)
    }

    // MARK: - MiniMonthGridBuilder & TopBar

    func testMiniMonthGridProducesUniqueIDsAcrossDSTTransition() {
        var nyCalendar = Calendar(identifier: .gregorian)
        nyCalendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let march2027 = nyCalendar.date(from: DateComponents(year: 2027, month: 3, day: 14, hour: 12)) ?? Date()

        let grid = MiniMonthGridBuilder.buildGrid(
            for: march2027,
            selectedDate: march2027,
            today: march2027,
            weekStartsOn: .sunday,
            calendar: nyCalendar
        )
        XCTAssertEqual(grid.count, 42)
        XCTAssertEqual(Set(grid.map(\.id)).count, 42)
    }

    func testMiniMonthEventDatesIgnoresCancelledAndCapsExtremeSpans() {
        let calID = UUID()
        let cancelled = Event(
            calendarID: calID,
            title: "Cancelled",
            startDate: date(2027, 1, 5, 10, 0),
            endDate: date(2027, 1, 5, 11, 0),
            status: .cancelled
        )
        let extreme = Event(
            calendarID: calID,
            title: "Huge span",
            startDate: date(2027, 1, 1, 0, 0),
            endDate: date(2030, 1, 1, 0, 0),
            status: .confirmed
        )
        let dates = MiniMonthGridBuilder.eventDates(
            for: [
                EventOccurrence(masterEvent: cancelled, occurrenceStart: cancelled.startDate, occurrenceEnd: cancelled.endDate),
                EventOccurrence(masterEvent: extreme, occurrenceStart: extreme.startDate, occurrenceEnd: extreme.endDate)
            ],
            calendar: utcCalendar
        )
        XCTAssertLessThanOrEqual(dates.count, 63)
        XCTAssertFalse(dates.isEmpty)
    }

    func testTopBarHeaderLabelsWithCustomLocale() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        cal.locale = Locale(identifier: "en_US_POSIX")
        let labels = TaktTopBarView.headerLabels(for: date(2027, 1, 4, 12, 0), calendar: cal)
        XCTAssertEqual(labels.month, "January")
        XCTAssertEqual(labels.year, "2027")
        XCTAssertTrue(labels.weekBadge.hasPrefix("W"))
    }

    // MARK: - Empty-State View Construction

    @MainActor
    func testEmptyStateViewsConstructSafely() {
        let state = CalendarAppState()
        let delegate = NoOpActionDelegate()

        _ = TaktEventEditorView(state: state, actionDelegate: delegate, layoutMode: .dockedInspector, onClose: {}).body
        _ = TaktMainShellView(state: state, actionDelegate: delegate) { Color.clear }.body
        _ = TaktSidebarView(state: state, actionDelegate: delegate).body
        _ = TaktSettingsView(state: state, actionDelegate: delegate).body
        _ = TaktWelcomeView(state: state, actionDelegate: delegate).body
    }
}

@MainActor
private final class NoOpActionDelegate: CalendarUIActionDelegate {}
