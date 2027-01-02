import CalendarCore
@testable import CalendarUI
import Foundation
import XCTest

final class TaktThemeAndStateTests: XCTestCase {
    // MARK: - Theme Presets & Hex Parsing

    func testAllEightPresetsExistAndHaveUniqueIDsAndDisplayNames() {
        let presets = ThemePreset.allCases
        XCTAssertEqual(presets.count, 8)
        XCTAssertEqual(Set(presets.map(\.id)).count, 8)
        XCTAssertEqual(Set(presets.map(\.displayName)).count, 8)
        XCTAssertEqual(
            presets.map(\.displayName),
            ["Takt Dark", "Takt Light", "Catppuccin", "Gruvbox", "Nord", "Rosé Pine", "Solarized", "Tokyo Night"]
        )
        XCTAssertEqual(presets.filter(\.isDark).count, 7)
        XCTAssertFalse(ThemePreset.taktLight.isDark)
    }

    func testTaktColorHexParsingAndFormatting() {
        let six = TaktColor(hex: "#2483E2")
        XCTAssertNotNil(six)
        XCTAssertEqual(six?.hexString, "#2483E2")
        XCTAssertEqual(six?.alpha ?? 0, 1.0, accuracy: 0.001)

        let eight = TaktColor(hex: "#FFFFFF0D")
        XCTAssertNotNil(eight)
        XCTAssertEqual(eight?.hexString, "#FFFFFF0D")
        XCTAssertEqual(eight?.alpha ?? 0, 13.0 / 255.0, accuracy: 0.001)

        let three = TaktColor(hex: "#0F8")
        XCTAssertNotNil(three)
        XCTAssertEqual(three?.hexString, "#00FF88")

        XCTAssertNil(TaktColor(hex: "not-a-color"))
        XCTAssertNil(TaktColor(hex: "#12345"))
    }

    func testAllThemesMeetReadablePrimaryContrast() {
        for theme in TaktTheme.allThemes {
            let primaryRatio = theme.textPrimary.contrastRatio(with: theme.bgCanvas)
            XCTAssertGreaterThanOrEqual(
                primaryRatio,
                4.5,
                "\(theme.preset.displayName) primary text contrast too low: \(primaryRatio)"
            )

            // Exact locked `VISUAL_SPEC.md` §14.2 Solarized `#FDF6E3` on `#268BD2` measures 3.41:1 (AA UI/large text >= 3.0:1).
            let todayRatio = theme.todayText.contrastRatio(with: theme.todayPill)
            XCTAssertGreaterThanOrEqual(
                todayRatio,
                3.0,
                "\(theme.preset.displayName) today pill contrast too low: \(todayRatio)"
            )
        }
    }

    func testMatchSystemAppearanceResolution() {
        XCTAssertEqual(
            ThemePreset.resolve(selected: .nord, matchSystemAppearance: false, systemIsDark: false),
            .nord
        )
        XCTAssertEqual(
            ThemePreset.resolve(selected: .nord, matchSystemAppearance: true, systemIsDark: false),
            .taktLight
        )
        XCTAssertEqual(
            ThemePreset.resolve(selected: .nord, matchSystemAppearance: true, systemIsDark: true),
            .nord
        )
        XCTAssertEqual(
            ThemePreset.resolve(
                selected: .taktLight,
                matchSystemAppearance: true,
                systemIsDark: true,
                preferredDarkPreset: .catppuccin
            ),
            .catppuccin
        )
    }

    func testEventCardTokensDerivationDiffersDarkVsLight() {
        let darkTokens = TaktTheme.taktDark.eventCardTokens(for: .blue)
        let lightTokens = TaktTheme.taktLight.eventCardTokens(for: .blue)

        XCTAssertGreaterThan(darkTokens.textTitle.relativeLuminance, TaktTheme.taktDark.bgCanvas.relativeLuminance)
        XCTAssertLessThan(lightTokens.textTitle.relativeLuminance, TaktTheme.taktLight.bgCanvas.relativeLuminance)
        XCTAssertEqual(darkTokens.textMeta.alpha, 0.76, accuracy: 0.001)
        XCTAssertEqual(darkTokens.bar, TaktTheme.taktDark.eventPalette.blue)
        XCTAssertEqual(lightTokens.bar, TaktTheme.taktLight.eventPalette.blue)
    }

    @MainActor
    func testOriginalGoogleColorsRespectEventColorOverrideOverCalendarColor() {
        let cal = CalendarSource(
            id: UUID(),
            accountID: UUID(),
            remoteID: "school",
            title: "School",
            colorHex: "#8E24AA",
            colorID: "24"
        )
        let event = Event(
            id: UUID(),
            calendarID: cal.id,
            title: "Canceled Lecture",
            startDate: Date(),
            endDate: Date().addingTimeInterval(3600),
            colorID: "11"
        )
        let state = CalendarAppState(
            calendars: [cal],
            preferences: TaktPreferences(useOriginalGoogleColors: true)
        )
        XCTAssertEqual(state.color(for: cal).hexString.uppercased(), "#8E24AA")
        XCTAssertEqual(state.color(for: event).hexString.uppercased(), "#DC2127")
        XCTAssertEqual(EventEditorLogic.parseDurationMinutes("90m"), 90)
        XCTAssertEqual(EventEditorLogic.parseDurationMinutes("1.5h"), 90)
        XCTAssertEqual(EventEditorLogic.parseDurationMinutes("1h 30m"), 90)
        XCTAssertNil(EventEditorLogic.parseDurationMinutes("90"))
    }

    func testGoogleColorIDMappingsCoverAllEventAndCalendarIDs() {
        for eventID in 1...11 {
            XCTAssertNotNil(
                TaktColorSlot.fromGoogleEventColorID("\(eventID)"),
                "Missing mapping for Google event colorId \(eventID)"
            )
        }
        for calendarID in 1...24 {
            XCTAssertNotNil(
                TaktColorSlot.fromGoogleCalendarColorID("\(calendarID)"),
                "Missing mapping for Google calendar colorId \(calendarID)"
            )
        }

        // Original Google color override returns exact hex when enabled.
        let original = TaktTheme.taktDark.resolveColor(
            googleColorID: "9",
            isEvent: true,
            originalHex: "#123456",
            useOriginalGoogleColors: true
        )
        XCTAssertEqual(original.hexString, "#123456")

        let themed = TaktTheme.taktDark.resolveColor(
            googleColorID: "9",
            isEvent: true,
            originalHex: "#123456",
            useOriginalGoogleColors: false
        )
        XCTAssertEqual(themed, TaktTheme.taktDark.eventPalette.blue)
    }

    // MARK: - State Contracts & Defaults

    func testTaktPreferencesLockedDefaultsAndCodableRoundTrip() throws {
        let prefs = TaktPreferences.default
        XCTAssertEqual(prefs.themePreset, .taktDark)
        XCTAssertFalse(prefs.matchSystemAppearance)
        XCTAssertFalse(prefs.useOriginalGoogleColors)
        XCTAssertEqual(prefs.defaultViewMode, .week)
        XCTAssertEqual(prefs.gridDensity, .default)
        XCTAssertEqual(prefs.gridDensity.hourHeight, 52)
        XCTAssertEqual(GridDensity.compact.hourHeight, 40)
        XCTAssertEqual(GridDensity.comfortable.hourHeight, 68)
        XCTAssertTrue(prefs.showDeclinedEvents)
        XCTAssertEqual(prefs.menuBarTitleMode, .countdown(lookaheadMinutes: 60))
        XCTAssertEqual(prefs.defaultSendUpdates, .none)
        XCTAssertEqual(prefs.launchAnchorOffsetHours, 2)

        // Launch scroll anchor clamping: 07:00...15:00
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let early = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 3))!
        let midday = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 13))!
        let late = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22))!
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: early, calendar: cal), 7)
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: midday, calendar: cal), 11)
        XCTAssertEqual(prefs.launchScrollAnchorHour(for: late, calendar: cal), 15)

        let data = try JSONEncoder().encode(prefs)
        let decoded = try JSONDecoder().decode(TaktPreferences.self, from: data)
        XCTAssertEqual(decoded, prefs)
    }

    func testCalendarViewModeDateRanges() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        // Thursday Dec 31, 2026
        let anchor = cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 14))!

        let nineDay = CalendarViewMode.dateRange(for: .customDays(9), anchorDate: anchor, calendar: cal)
        let nineStartDay = cal.component(.day, from: nineDay.start)
        XCTAssertEqual(nineStartDay, 30) // Today - 1
        XCTAssertEqual(cal.dateComponents([.day], from: nineDay.start, to: nineDay.end).day, 9)

        let threeDay = CalendarViewMode.dateRange(for: .customDays(3), anchorDate: anchor, calendar: cal)
        XCTAssertEqual(cal.component(.day, from: threeDay.start), 31) // Anchored on selected date
        XCTAssertEqual(cal.dateComponents([.day], from: threeDay.start, to: threeDay.end).day, 3)

        XCTAssertEqual(CalendarViewMode.clampedCustomDays(1), .day)
        XCTAssertEqual(CalendarViewMode.clampedCustomDays(12), .customDays(12))
        XCTAssertEqual(CalendarViewMode.clampedCustomDays(45), .customDays(31))
        XCTAssertEqual(CalendarViewMode.customDays(5).dropdownTitle, "5 Days")
    }

    @MainActor
    func testCalendarAppStateHybridEditorRoutingAndVisibility() {
        let state = CalendarAppState()
        XCTAssertTrue(state.shouldShowWelcome)
        XCTAssertEqual(state.resolvedTheme.preset, .taktDark)

        let eventID = UUID()
        // Closed inspector -> floating popover / quick-look
        state.presentEvent(id: eventID)
        XCTAssertEqual(state.editorPresentation, .popover(eventID: eventID))

        state.presentEvent(id: eventID, quickLook: true)
        XCTAssertEqual(state.editorPresentation, .quickLook(eventID: eventID))

        // Docking transfers event to right inspector and opens it
        state.dockPopoverToInspector()
        XCTAssertTrue(state.isInspectorVisible)
        XCTAssertEqual(state.editorPresentation, .inspector(eventID: eventID))

        // Open inspector routes subsequent selections directly to inspector
        let secondID = UUID()
        state.presentEvent(id: secondID)
        XCTAssertEqual(state.editorPresentation, .inspector(eventID: secondID))

        // Toggle closed dismisses docked inspector presentation
        state.toggleInspector()
        XCTAssertFalse(state.isInspectorVisible)
        XCTAssertEqual(state.editorPresentation, .hidden)

        // Calendar isolation toggle
        let acct = Account(provider: .local, displayName: "Local")
        let calA = CalendarSource(accountID: acct.id, remoteID: "a", title: "A")
        let calB = CalendarSource(accountID: acct.id, remoteID: "b", title: "B")
        state.accounts = [acct]
        state.calendars = [calA, calB]
        state.visibleCalendarIDs = [calA.id, calB.id]
        XCTAssertFalse(state.shouldShowWelcome)

        state.isolateCalendar(id: calA.id)
        XCTAssertEqual(state.visibleCalendarIDs, [calA.id])
        state.isolateCalendar(id: calA.id)
        XCTAssertEqual(state.visibleCalendarIDs, [calA.id, calB.id])
    }
}
