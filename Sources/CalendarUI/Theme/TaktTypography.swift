import AppKit
import CoreGraphics
import Foundation
import SwiftUI

/// Exact layout and animation metrics from `docs/VISUAL_SPEC.md`.
public enum TaktMetrics {
    // Window chrome
    public static let welcomeWidth: CGFloat = 460
    public static let welcomeHeight: CGFloat = 380
    public static let mainMinWidth: CGFloat = 920
    public static let mainMinHeight: CGFloat = 620
    public static let mainDefaultWidth: CGFloat = 1240
    public static let mainDefaultHeight: CGFloat = 800
    public static let settingsWidth: CGFloat = 540
    public static let settingsHeight: CGFloat = 440
    public static let windowCornerRadius: CGFloat = 12
    public static let trafficLightInset: CGFloat = 16
    public static let trafficLightCollapsedClearance: CGFloat = 78

    // Primary panes
    public static let topBarHeight: CGFloat = 48
    public static let sidebarWidth: CGFloat = 220
    public static let sidebarHorizontalPadding: CGFloat = 16
    public static let sidebarTopClearance: CGFloat = 44
    public static let inspectorWidth: CGFloat = 280
    public static let popoverWidth: CGFloat = 300
    public static let popoverMinHeight: CGFloat = 240
    public static let popoverMaxHeight: CGFloat = 440
    public static let menuBarPopoverWidth: CGFloat = 320
    public static let menuBarPopoverMaxHeight: CGFloat = 440
    public static let menuBarGlyphSize: CGFloat = 14

    // Time grid
    public static let timeGutterWidth: CGFloat = 54
    public static let dayHeaderHeight: CGFloat = 34
    public static let dayHeaderWorkingLocationHeight: CGFloat = 52
    public static let allDayRowHeight: CGFloat = 24
    public static let allDayMaxVisibleRows: Int = 3
    public static let nowDotDiameter: CGFloat = 7
    public static let nowBadgeWidth: CGFloat = 42
    public static let nowBadgeHeight: CGFloat = 16
    public static let nowBadgeCornerRadius: CGFloat = 4

    // Event card geometry
    public static let eventCornerRadius: CGFloat = 5
    public static let eventAccentBarWidth: CGFloat = 3
    public static let eventHorizontalInset: CGFloat = 2
    public static let eventVerticalGap: CGFloat = 1
    public static let eventOverlapIndentFraction: CGFloat = 0.24
    public static let pastEventOpacity: Double = 0.48
    public static let declinedEventOpacity: Double = 0.40

    // Month & Agenda
    public static let monthWeekdayStripHeight: CGFloat = 24
    public static let monthDayHeaderHeight: CGFloat = 22
    public static let monthMultiDayBarHeight: CGFloat = 19
    public static let monthTimedRowHeight: CGFloat = 18
    public static let monthOverflowPopoverWidth: CGFloat = 240
    public static let agendaMaxWidth: CGFloat = 720
    public static let agendaHeaderHeight: CGFloat = 34
    public static let agendaRowMinHeight: CGFloat = 44

    // Controls & radii
    public static let controlHeight: CGFloat = 26
    public static let controlCornerRadius: CGFloat = 6
    public static let popoverCornerRadius: CGFloat = 10
    public static let themeCardWidth: CGFloat = 112
    public static let themeCardHeight: CGFloat = 62
    public static let themeCardSpacing: CGFloat = 12

    // Motion
    public static let paneAnimationDuration: TimeInterval = 0.18
    public static let popoverAnimationDuration: TimeInterval = 0.12

    /// Returns a `1 px` hairline width aligned to the backing scale factor.
    public static func hairlineWidth(scale: CGFloat = 2.0) -> CGFloat {
        1.0 / max(1.0, scale)
    }
}

/// Exact typography tokens from `docs/VISUAL_SPEC.md` §4.
/// Apply `.monospacedDigit()` on all times, dates, week badges, and countdowns.
public enum TaktTypography {
    public static let topBarMonthFont: Font = .system(size: 20, weight: .semibold)
    public static let topBarYearFont: Font = .system(size: 20, weight: .regular).monospacedDigit()
    public static let weekBadgeFont: Font = .system(size: 11, weight: .medium).monospacedDigit()
    public static let topBarControlFont: Font = .system(size: 12, weight: .medium)

    public static let sidebarMiniMonthTitleFont: Font = .system(size: 13, weight: .semibold).monospacedDigit()
    public static let sidebarWeekdayFont: Font = .system(size: 10.5, weight: .medium)
    public static let sidebarMiniMonthDayFont: Font = .system(size: 11.5, weight: .regular).monospacedDigit()
    public static let sidebarMiniMonthTodayFont: Font = .system(size: 11.5, weight: .semibold).monospacedDigit()
    public static let sidebarAccountHeaderFont: Font = .system(size: 10, weight: .semibold)
    public static let sidebarCalendarRowFont: Font = .system(size: 12.5, weight: .regular)

    public static let dayHeaderWeekdayFont: Font = .system(size: 11.5, weight: .regular)
    public static let dayHeaderNumberFont: Font = .system(size: 13.5, weight: .semibold).monospacedDigit()
    public static let timeGutterHourFont: Font = .system(size: 10.5, weight: .regular).monospacedDigit()
    public static let timezoneAcronymFont: Font = .system(size: 10, weight: .semibold)

    public static let eventTitleFont: Font = .system(size: 12, weight: .semibold)
    public static let eventTimeFont: Font = .system(size: 10.5, weight: .regular).monospacedDigit()
    public static let eventCompactTitleFont: Font = .system(size: 11.5, weight: .semibold)
    public static let allDayPillFont: Font = .system(size: 11.5, weight: .medium)

    public static let agendaDayHeaderFont: Font = .system(size: 13, weight: .semibold).monospacedDigit()
    public static let inspectorTitleFont: Font = .system(size: 15, weight: .semibold)
    public static let inspectorFieldFont: Font = .system(size: 12.5, weight: .regular)
    public static let keycapFont: Font = .system(size: 10.5, weight: .medium).monospacedDigit()

    // AppKit `NSFont` accessors for `TimeGridView`
    @MainActor public static let dayHeaderWeekdayNSFont: NSFont = .systemFont(ofSize: 11.5, weight: .regular)
    @MainActor public static let dayHeaderNumberNSFont: NSFont = .monospacedDigitSystemFont(ofSize: 13.5, weight: .semibold)
    @MainActor public static let timeGutterHourNSFont: NSFont = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
    @MainActor public static let timezoneAcronymNSFont: NSFont = .systemFont(ofSize: 10, weight: .semibold)
    @MainActor public static let nowBadgeNSFont: NSFont = .monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    @MainActor public static let eventTitleNSFont: NSFont = .systemFont(ofSize: 12, weight: .semibold)
    @MainActor public static let eventTimeNSFont: NSFont = .monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
    @MainActor public static let eventCompactTitleNSFont: NSFont = .systemFont(ofSize: 11.5, weight: .semibold)
    @MainActor public static let allDayPillNSFont: NSFont = .systemFont(ofSize: 11.5, weight: .medium)
}
