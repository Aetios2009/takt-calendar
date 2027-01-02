import CalendarCore
import Foundation
import Observation

// MARK: - View Modes & Display Enums

/// Active center-canvas calendar mode (`VISUAL_SPEC.md` §6–§7).
public enum CalendarViewMode: Hashable, Codable, Sendable {
    case day
    case week
    case customDays(Int)
    case month
    case agenda

    /// Clamps custom day counts to the supported `2...31` range.
    public static func clampedCustomDays(_ count: Int) -> CalendarViewMode {
        if count <= 1 { return .day }
        return .customDays(min(max(count, 2), 31))
    }

    /// Column count for time-grid modes, or `nil` for `month` and `agenda`.
    public var columnCount: Int? {
        switch self {
        case .day: return 1
        case .week: return 7
        case let .customDays(count): return min(max(count, 2), 31)
        case .month, .agenda: return nil
        }
    }

    public var isTimeGrid: Bool {
        columnCount != nil
    }

    /// Label rendered in the compact Top Bar dropdown (`Week ▾`, `3 Days ▾`, etc.).
    public var dropdownTitle: String {
        switch self {
        case .day: return "Day"
        case .week: return "Week"
        case let .customDays(count): return "\(min(max(count, 2), 31)) Days"
        case .month: return "Month"
        case .agenda: return "Agenda"
        }
    }

    public var shortcutHint: String {
        switch self {
        case .day: return "D"
        case .week: return "W"
        case let .customDays(count): return "\(min(max(count, 2), 31))"
        case .month: return "M"
        case .agenda: return "A"
        }
    }

    /// Standard menu entries shown in the Top Bar view switcher dropdown.
    public static let menuCases: [CalendarViewMode] = [
        .day,
        .week,
        .customDays(9),
        .month,
        .agenda
    ]

    /// Computes the visible `DateInterval` for `mode` given `anchorDate` and `today`.
    /// - `9-Day` anchors on `Today - 1` … `Today + 7` when centered around today, or `anchorDate - 1` … `anchorDate + 7`.
    /// - `2–8 Day` anchors directly on `anchorDate`.
    public static func dateRange(
        for mode: CalendarViewMode,
        anchorDate: Date,
        weekStartsOn: WeekdayStart = .monday,
        calendar baseCalendar: Calendar = .current
    ) -> DateInterval {
        var calendar = baseCalendar
        calendar.firstWeekday = weekStartsOn.firstWeekday
        let anchorDay = calendar.startOfDay(for: anchorDate)

        switch mode {
        case .day:
            let end = calendar.date(byAdding: .day, value: 1, to: anchorDay) ?? anchorDay.addingTimeInterval(86_400)
            return DateInterval(start: anchorDay, end: end)

        case .week:
            let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: anchorDay)
            let start = calendar.date(from: components) ?? anchorDay
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start.addingTimeInterval(7 * 86_400)
            return DateInterval(start: start, end: end)

        case let .customDays(rawCount):
            let count = min(max(rawCount, 2), 31)
            let start: Date
            if count == 9 {
                start = calendar.date(byAdding: .day, value: -1, to: anchorDay) ?? anchorDay
            } else {
                start = anchorDay
            }
            let end = calendar.date(byAdding: .day, value: count, to: start) ?? start.addingTimeInterval(Double(count) * 86_400)
            return DateInterval(start: start, end: end)

        case .month:
            let monthStart = calendar.dateInterval(of: .month, for: anchorDay)?.start ?? anchorDay
            let startComps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: monthStart)
            let gridStart = calendar.date(from: startComps) ?? monthStart
            let gridEnd = calendar.date(byAdding: .day, value: 42, to: gridStart) ?? gridStart.addingTimeInterval(42 * 86_400)
            return DateInterval(start: gridStart, end: gridEnd)

        case .agenda:
            let end = calendar.date(byAdding: .day, value: 60, to: anchorDay) ?? anchorDay.addingTimeInterval(60 * 86_400)
            return DateInterval(start: anchorDay, end: end)
        }
    }
}

/// Time-grid vertical density (`VISUAL_SPEC.md` §7.1).
public enum GridDensity: String, CaseIterable, Codable, Sendable, Identifiable {
    case compact
    case `default`
    case comfortable

    public var id: String { rawValue }

    /// Points per hour for `TimeGridView`.
    public var hourHeight: CGFloat {
        switch self {
        case .compact: return 40
        case .default: return 52
        case .comfortable: return 68
        }
    }

    public var displayName: String {
        switch self {
        case .compact: return "Compact"
        case .default: return "Default"
        case .comfortable: return "Comfortable"
        }
    }

    public var subtitle: String {
        "\(Int(hourHeight)) pt"
    }

    /// Maps to the legacy `CalendarCore.TimeGridDensity` enum while existing canvas views migrate.
    public var timeGridDensity: TimeGridDensity {
        switch self {
        case .compact: return .compact
        case .default: return .default
        case .comfortable: return .comfortable
        }
    }
}

/// Clock display preference (`VISUAL_SPEC.md` §7.1 & §11.1).
public enum TimeFormatPreference: String, CaseIterable, Codable, Sendable, Identifiable {
    case system
    case twelveHour = "12h"
    case twentyFourHour = "24h"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .twelveHour: return "12-hour"
        case .twentyFourHour: return "24-hour"
        }
    }

    /// Resolves whether timestamps should render in 24-hour format.
    public func uses24HourTime(locale: Locale = .autoupdatingCurrent) -> Bool {
        switch self {
        case .twelveHour:
            return false
        case .twentyFourHour:
            return true
        case .system:
            let template = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale) ?? "HH"
            return !template.contains("a")
        }
    }
}

/// Menu bar item title mode (`VISUAL_SPEC.md` §10 & `MENU_BAR_AND_NOTIFICATIONS.md` §1).
public enum MenuBarTitleMode: Hashable, Codable, Sendable {
    case iconOnly
    case countdown(lookaheadMinutes: Int)

    public static let defaultLookaheadMinutes = 60
    public static let supportedLookaheadOptions = [30, 60, 120]
    public static let defaultCountdown = MenuBarTitleMode.countdown(lookaheadMinutes: defaultLookaheadMinutes)

    public var lookaheadMinutes: Int? {
        switch self {
        case .iconOnly: return nil
        case let .countdown(minutes): return max(1, minutes)
        }
    }

    public var isCountdownEnabled: Bool {
        if case .countdown = self { return true }
        return false
    }
}

/// Settings window tabs (`VISUAL_SPEC.md` §11).
public enum SettingsTab: String, CaseIterable, Codable, Sendable, Identifiable {
    case general
    case appearance
    case accounts
    case shortcuts
    case diagnostics

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .accounts: return "Accounts"
        case .shortcuts: return "Shortcuts"
        case .diagnostics: return "Diagnostics"
        }
    }

    public var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .accounts: return "person.2"
        case .shortcuts: return "keyboard"
        case .diagnostics: return "wrench.and.screwdriver"
        }
    }
}

/// Hybrid Event Editor presentation state (`VISUAL_SPEC.md` §9).
public enum EventEditorPresentation: Hashable, Sendable {
    case hidden
    case popover(eventID: UUID?)
    case inspector(eventID: UUID?)
    case quickLook(eventID: UUID)

    public var eventID: UUID? {
        switch self {
        case .hidden: return nil
        case let .popover(eventID), let .inspector(eventID): return eventID
        case let .quickLook(eventID): return eventID
        }
    }

    public var isVisible: Bool {
        if case .hidden = self { return false }
        return true
    }

    public var isFloating: Bool {
        switch self {
        case .popover, .quickLook: return true
        case .hidden, .inspector: return false
        }
    }
}

/// First day of the week preference.
public enum WeekdayStart: String, CaseIterable, Codable, Sendable, Identifiable {
    case monday
    case sunday

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.capitalized
    }

    /// Calendar `firstWeekday` value (`1` = Sunday, `2` = Monday).
    public var firstWeekday: Int {
        switch self {
        case .sunday: return 1
        case .monday: return 2
        }
    }
}

/// Dock & Menu Bar app presence mode (`VISUAL_SPEC.md` §11.1).
public enum DockMenuBarMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case dockAndMenuBar
    case hideDockWhenWindowClosed

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dockAndMenuBar: return "Show in Dock & Menu Bar"
        case .hideDockWhenWindowClosed: return "Hide Dock Icon When Window Closed"
        }
    }
}

/// UI-layer mirror of `CalendarSync.GoogleSendUpdates` keeping `CalendarUI` decoupled from `CalendarSync`.
public enum SendUpdatesPreference: String, CaseIterable, Codable, Sendable {
    case none
    case all
    case externalOnly
}

/// UI-layer mirror of `CalendarSync.RecurrenceEditScope` keeping `CalendarUI` decoupled from `CalendarSync`.
public enum RecurrenceEditScopeOption: String, CaseIterable, Codable, Sendable {
    case this
    case thisAndFollowing
    case all

    public var displayName: String {
        switch self {
        case .this: return "This event"
        case .thisAndFollowing: return "This and following"
        case .all: return "All events"
        }
    }
}

// MARK: - Grid Line Contrast

public enum GridLineContrast: String, CaseIterable, Identifiable, Codable, Sendable {
    case whisper
    case subtle
    case standard

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .whisper: return "Whisper"
        case .subtle: return "Subtle"
        case .standard: return "Standard"
        }
    }

    public func hourLineOpacity(isDark: Bool) -> Double {
        switch self {
        case .whisper: return isDark ? 0.035 : 0.45
        case .subtle: return isDark ? 0.06 : 0.90
        case .standard: return isDark ? 0.11 : 1.0
        }
    }
}

// MARK: - Preferences

/// Persisted user preferences with locked Milestone 1 defaults (`VISUAL_SPEC.md`).
public struct TaktPreferences: Codable, Sendable, Equatable {
    public static let userDefaultsKey = "com.aetios2009.takt.preferences.v1"

    public var themePreset: ThemePreset
    public var matchSystemAppearance: Bool
    public var lastDarkThemePreset: ThemePreset
    public var useOriginalGoogleColors: Bool

    public var weekStartsOn: WeekdayStart
    public var defaultViewMode: CalendarViewMode
    public var defaultEventDurationMinutes: Int
    public var timeFormat: TimeFormatPreference
    public var gridDensity: GridDensity
    public var hourHeightScale: CGFloat
    public var showDeclinedEvents: Bool
    public var showWeekNumbers: Bool
    public var showWeekendShading: Bool
    public var gridLineContrast: GridLineContrast
    /// Reserved empty strip fraction on the right edge of each day column for easy click-to-create.
    public var eventRightGutterFraction: CGFloat
    public var sidebarWidth: CGFloat
    public var inspectorWidth: CGFloat

    /// Scroll anchor offset in hours behind `now` (clamped between `07:00` and `15:00`).
    public var launchAnchorOffsetHours: Int
    public var workingHoursStart: Int
    public var workingHoursEnd: Int

    public var menuBarTitleMode: MenuBarTitleMode
    public var showMenuBarIcon: Bool
    public var dockMenuBarMode: DockMenuBarMode
    public var launchAtLogin: Bool

    public var defaultSendUpdates: SendUpdatesPreference
    public var defaultReminderMinutes: Int
    public var hasCompletedOnboarding: Bool

    public var showWeatherInHeaders: Bool
    public var weatherCityName: String
    public var weatherLatitude: Double
    public var weatherLongitude: Double
    public var weatherUseCelsius: Bool
    /// Optional secondary timezone identifier displayed in a left rail beside the primary gutter.
    public var secondaryTimeZoneID: String?

    public init(
        themePreset: ThemePreset = .taktDark,
        matchSystemAppearance: Bool = false,
        lastDarkThemePreset: ThemePreset = .taktDark,
        useOriginalGoogleColors: Bool = false,
        weekStartsOn: WeekdayStart = .monday,
        defaultViewMode: CalendarViewMode = .week,
        defaultEventDurationMinutes: Int = 30,
        timeFormat: TimeFormatPreference = .system,
        gridDensity: GridDensity = .default,
        hourHeightScale: CGFloat = 1.0,
        showDeclinedEvents: Bool = true,
        showWeekNumbers: Bool = true,
        showWeekendShading: Bool = false,
        gridLineContrast: GridLineContrast = .subtle,
        eventRightGutterFraction: CGFloat = 0.06,
        sidebarWidth: CGFloat = 220,
        inspectorWidth: CGFloat = 280,
        launchAnchorOffsetHours: Int = 2,
        workingHoursStart: Int = 9,
        workingHoursEnd: Int = 18,
        menuBarTitleMode: MenuBarTitleMode = .defaultCountdown,
        showMenuBarIcon: Bool = true,
        dockMenuBarMode: DockMenuBarMode = .dockAndMenuBar,
        launchAtLogin: Bool = false,
        defaultSendUpdates: SendUpdatesPreference = .none,
        defaultReminderMinutes: Int = 10,
        hasCompletedOnboarding: Bool = false,
        showWeatherInHeaders: Bool = false,
        weatherCityName: String = "San Francisco",
        weatherLatitude: Double = 37.7749,
        weatherLongitude: Double = -122.4194,
        weatherUseCelsius: Bool = false,
        secondaryTimeZoneID: String? = nil
    ) {
        self.themePreset = themePreset
        self.matchSystemAppearance = matchSystemAppearance
        self.lastDarkThemePreset = lastDarkThemePreset.isDark ? lastDarkThemePreset : .taktDark
        self.useOriginalGoogleColors = useOriginalGoogleColors
        self.weekStartsOn = weekStartsOn
        self.defaultViewMode = defaultViewMode
        self.defaultEventDurationMinutes = defaultEventDurationMinutes
        self.timeFormat = timeFormat
        self.gridDensity = gridDensity
        self.hourHeightScale = Self.clampedHourHeightScale(hourHeightScale)
        self.showDeclinedEvents = showDeclinedEvents
        self.showWeekNumbers = showWeekNumbers
        self.showWeekendShading = showWeekendShading
        self.gridLineContrast = gridLineContrast
        self.eventRightGutterFraction = Self.clampedRightGutterFraction(eventRightGutterFraction)
        self.sidebarWidth = Self.clampedSidebarWidth(sidebarWidth)
        self.inspectorWidth = Self.clampedInspectorWidth(inspectorWidth)
        self.launchAnchorOffsetHours = launchAnchorOffsetHours
        self.workingHoursStart = workingHoursStart
        self.workingHoursEnd = workingHoursEnd
        self.menuBarTitleMode = menuBarTitleMode
        self.showMenuBarIcon = showMenuBarIcon
        self.dockMenuBarMode = dockMenuBarMode
        self.launchAtLogin = launchAtLogin
        self.defaultSendUpdates = defaultSendUpdates
        self.defaultReminderMinutes = defaultReminderMinutes
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.showWeatherInHeaders = showWeatherInHeaders
        self.weatherCityName = weatherCityName
        self.weatherLatitude = weatherLatitude.isFinite ? weatherLatitude : 37.7749
        self.weatherLongitude = weatherLongitude.isFinite ? weatherLongitude : -122.4194
        self.weatherUseCelsius = weatherUseCelsius
        self.secondaryTimeZoneID = secondaryTimeZoneID
    }

    public static let `default` = TaktPreferences()

    public static let minHourHeightScale: CGFloat = 0.6
    public static let maxHourHeightScale: CGFloat = 2.2
    public static let minSidebarWidth: CGFloat = 180
    public static let maxSidebarWidth: CGFloat = 320
    public static let minInspectorWidth: CGFloat = 240
    public static let maxInspectorWidth: CGFloat = 400

    public static func clampedHourHeightScale(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 1.0 }
        return min(max(value, minHourHeightScale), maxHourHeightScale)
    }

    public static func clampedRightGutterFraction(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 0.06 }
        return min(max(value, 0.0), 0.18)
    }

    public static func clampedSidebarWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 220 }
        return min(max(value, minSidebarWidth), maxSidebarWidth)
    }

    public static func clampedInspectorWidth(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 280 }
        return min(max(value, minInspectorWidth), maxInspectorWidth)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        themePreset = try container.decode(ThemePreset.self, forKey: .themePreset)
        matchSystemAppearance = try container.decode(Bool.self, forKey: .matchSystemAppearance)
        lastDarkThemePreset = try container.decode(ThemePreset.self, forKey: .lastDarkThemePreset)
        useOriginalGoogleColors = try container.decode(Bool.self, forKey: .useOriginalGoogleColors)
        weekStartsOn = try container.decode(WeekdayStart.self, forKey: .weekStartsOn)
        defaultViewMode = try container.decode(CalendarViewMode.self, forKey: .defaultViewMode)
        defaultEventDurationMinutes = try container.decode(Int.self, forKey: .defaultEventDurationMinutes)
        timeFormat = try container.decode(TimeFormatPreference.self, forKey: .timeFormat)
        gridDensity = try container.decode(GridDensity.self, forKey: .gridDensity)
        let decodedScale = try container.decodeIfPresent(CGFloat.self, forKey: .hourHeightScale) ?? 1.0
        hourHeightScale = Self.clampedHourHeightScale(decodedScale)
        showDeclinedEvents = try container.decode(Bool.self, forKey: .showDeclinedEvents)
        showWeekNumbers = try container.decodeIfPresent(Bool.self, forKey: .showWeekNumbers) ?? true
        showWeekendShading = try container.decodeIfPresent(Bool.self, forKey: .showWeekendShading) ?? false
        gridLineContrast = try container.decodeIfPresent(GridLineContrast.self, forKey: .gridLineContrast) ?? .subtle
        let decodedGutter = try container.decodeIfPresent(CGFloat.self, forKey: .eventRightGutterFraction) ?? 0.06
        eventRightGutterFraction = Self.clampedRightGutterFraction(decodedGutter)
        let decodedSidebar = try container.decodeIfPresent(CGFloat.self, forKey: .sidebarWidth) ?? 220
        sidebarWidth = Self.clampedSidebarWidth(decodedSidebar)
        let decodedInspector = try container.decodeIfPresent(CGFloat.self, forKey: .inspectorWidth) ?? 280
        inspectorWidth = Self.clampedInspectorWidth(decodedInspector)
        launchAnchorOffsetHours = try container.decode(Int.self, forKey: .launchAnchorOffsetHours)
        workingHoursStart = try container.decode(Int.self, forKey: .workingHoursStart)
        workingHoursEnd = try container.decode(Int.self, forKey: .workingHoursEnd)
        menuBarTitleMode = try container.decode(MenuBarTitleMode.self, forKey: .menuBarTitleMode)
        showMenuBarIcon = try container.decode(Bool.self, forKey: .showMenuBarIcon)
        dockMenuBarMode = try container.decode(DockMenuBarMode.self, forKey: .dockMenuBarMode)
        launchAtLogin = try container.decode(Bool.self, forKey: .launchAtLogin)
        defaultSendUpdates = try container.decode(SendUpdatesPreference.self, forKey: .defaultSendUpdates)
        defaultReminderMinutes = try container.decode(Int.self, forKey: .defaultReminderMinutes)
        hasCompletedOnboarding = try container.decode(Bool.self, forKey: .hasCompletedOnboarding)
        showWeatherInHeaders = try container.decodeIfPresent(Bool.self, forKey: .showWeatherInHeaders) ?? false
        weatherCityName = try container.decodeIfPresent(String.self, forKey: .weatherCityName) ?? "San Francisco"
        let lat = try container.decodeIfPresent(Double.self, forKey: .weatherLatitude) ?? 37.7749
        let lon = try container.decodeIfPresent(Double.self, forKey: .weatherLongitude) ?? -122.4194
        weatherLatitude = lat.isFinite ? lat : 37.7749
        weatherLongitude = lon.isFinite ? lon : -122.4194
        weatherUseCelsius = try container.decodeIfPresent(Bool.self, forKey: .weatherUseCelsius) ?? false
        secondaryTimeZoneID = try container.decodeIfPresent(String.self, forKey: .secondaryTimeZoneID)
    }

    /// Computes the initial grid scroll hour (`now - 2h`, clamped to `07:00...15:00`).
    public func launchScrollAnchorHour(for now: Date = Date(), calendar: Calendar = .current) -> Int {
        let currentHour = calendar.component(.hour, from: now)
        let target = currentHour - launchAnchorOffsetHours
        return min(max(target, 7), 15)
    }

    public static func load(from defaults: UserDefaults = .standard) -> TaktPreferences {
        guard let data = defaults.data(forKey: userDefaultsKey),
              let decoded = try? JSONDecoder().decode(TaktPreferences.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.userDefaultsKey)
    }
}

// MARK: - Decoupled Sync Summaries & Drafts

public struct AccountSyncSummary: Identifiable, Hashable, Sendable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public var isSyncing: Bool
    public var needsReauth: Bool
    public var lastSuccessfulSync: Date?
    public var backoffSeconds: TimeInterval?
    public var lastErrorSummary: String?
    public var pendingMutationCount: Int

    public init(
        accountID: UUID,
        isSyncing: Bool = false,
        needsReauth: Bool = false,
        lastSuccessfulSync: Date? = nil,
        backoffSeconds: TimeInterval? = nil,
        lastErrorSummary: String? = nil,
        pendingMutationCount: Int = 0
    ) {
        self.accountID = accountID
        self.isSyncing = isSyncing
        self.needsReauth = needsReauth
        self.lastSuccessfulSync = lastSuccessfulSync
        self.backoffSeconds = backoffSeconds
        self.lastErrorSummary = lastErrorSummary
        self.pendingMutationCount = pendingMutationCount
    }
}

public struct SyncConflictSummary: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let accountID: UUID
    public let calendarID: UUID
    public let eventID: UUID
    public let eventTitle: String
    public let detectedAt: Date

    public init(
        id: UUID = UUID(),
        accountID: UUID,
        calendarID: UUID,
        eventID: UUID,
        eventTitle: String,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.calendarID = calendarID
        self.eventID = eventID
        self.eventTitle = eventTitle
        self.detectedAt = detectedAt
    }
}

public enum CalendarSyncStatus: Hashable, Sendable {
    case idle
    case syncing
    case offline
    case needsReauth
    case error(String)
}

/// Editable draft payload used by the Hybrid Event Editor (Inspector & Floating Popover).
public struct EventDraft: Identifiable, Hashable, Sendable {
    public let id: UUID
    public var existingEventID: UUID?
    public var originalOccurrenceStart: Date?
    public var calendarID: UUID
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var timeZoneID: String
    public var isAllDay: Bool
    public var rrule: String?
    public var location: String
    public var meetingURL: URL?
    public var notes: String
    public var transparency: EventTransparency
    public var visibility: EventVisibility
    public var colorID: String?
    public var reminderMinutes: Int?
    public var requestGoogleMeet: Bool
    public var attendees: [EventAttendee]

    public init(
        id: UUID = UUID(),
        existingEventID: UUID? = nil,
        originalOccurrenceStart: Date? = nil,
        calendarID: UUID,
        title: String = "",
        startDate: Date,
        endDate: Date,
        timeZoneID: String = TimeZone.current.identifier,
        isAllDay: Bool = false,
        rrule: String? = nil,
        location: String = "",
        meetingURL: URL? = nil,
        notes: String = "",
        transparency: EventTransparency = .opaque,
        visibility: EventVisibility = .default,
        colorID: String? = nil,
        reminderMinutes: Int? = 10,
        requestGoogleMeet: Bool = false,
        attendees: [EventAttendee] = []
    ) {
        self.id = id
        self.existingEventID = existingEventID
        self.originalOccurrenceStart = originalOccurrenceStart
        self.calendarID = calendarID
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.timeZoneID = timeZoneID
        self.isAllDay = isAllDay
        self.rrule = rrule
        self.location = location
        self.meetingURL = meetingURL
        self.notes = notes
        self.transparency = transparency
        self.visibility = visibility
        self.colorID = colorID
        self.reminderMinutes = reminderMinutes
        self.requestGoogleMeet = requestGoogleMeet
        self.attendees = attendees
    }
}

// MARK: - Decoupled Data & Action Protocols

/// Read-only data provider allowing `CalendarUI` previews, tests, and views to remain decoupled
/// from concrete `CalendarSync` actors. Wired directly to `EventStore` + `SyncCoordinator` in Stage 2.
public protocol CalendarDataProviding: Sendable {
    func loadAccounts() async throws -> [Account]
    func loadCalendars() async throws -> [CalendarSource]
    func loadOccurrences(in window: DateInterval, calendarIDs: Set<UUID>?) async throws -> [EventOccurrence]
    func loadAttendees(forEventID eventID: UUID) async throws -> [EventAttendee]
    func searchRecentAttendees(prefix: String, limit: Int) async throws -> [RecentAttendee]
    func loadAccountSyncSummaries() async -> [AccountSyncSummary]
    func loadConflicts() async -> [SyncConflictSummary]
}

public extension CalendarDataProviding {
    func loadAttendees(forEventID eventID: UUID) async throws -> [EventAttendee] { [] }
    func searchRecentAttendees(prefix: String, limit: Int) async throws -> [RecentAttendee] { [] }
    func loadAccountSyncSummaries() async -> [AccountSyncSummary] { [] }
    func loadConflicts() async -> [SyncConflictSummary] { [] }
}

/// UI action delegate implemented by the Stage 2 app shell coordinator to route mutations,
/// OAuth, `.ics`, sync, and lifecycle actions without coupling views to `CalendarSync`.
@MainActor
public protocol CalendarUIActionDelegate: AnyObject {
    // Event actions
    func saveEvent(draft: EventDraft, recurrenceScope: RecurrenceEditScopeOption, sendUpdates: SendUpdatesPreference)
    func deleteEvent(eventID: UUID, recurrenceScope: RecurrenceEditScopeOption, sendUpdates: SendUpdatesPreference)
    func duplicateEvent(eventID: UUID, startDate: Date?, endDate: Date?)
    func moveEvent(eventID: UUID, startDate: Date, endDate: Date, recurrenceScope: RecurrenceEditScopeOption)
    func resizeEvent(eventID: UUID, startDate: Date, endDate: Date, recurrenceScope: RecurrenceEditScopeOption)
    func updateEventRSVP(eventID: UUID, status: AttendeeResponseStatus)
    func moveEventToCalendar(eventID: UUID, targetCalendarID: UUID)
    func setEventColor(eventID: UUID, colorID: String?)
    func openMeetingURL(_ url: URL)

    // Calendar & account actions
    func setCalendarVisibility(calendarID: UUID, isVisible: Bool)
    func renameLocalCalendar(calendarID: UUID, title: String)
    func deleteLocalCalendar(calendarID: UUID)
    func createLocalCalendar(title: String)
    func connectGoogleAccount()
    func cancelGoogleSignIn()
    func reconnectAccount(accountID: UUID)
    func signOutAccount(accountID: UUID)
    func importICS()
    func exportCalendarICS(calendarID: UUID)
    func exportEventICS(eventID: UUID)

    // Sync & diagnostics
    func syncAllNow()
    func reapplyConflict(conflictID: UUID)
    func dismissConflict(conflictID: UUID)
    func exportRedactedDebugLogs()
    func resetLocalCache()

    // Preferences & app lifecycle
    func updatePreferences(_ preferences: TaktPreferences)
    func openMainWindow()
    func openSettings(tab: SettingsTab)
    func quitApp()
}

public extension CalendarUIActionDelegate {
    func saveEvent(draft: EventDraft, recurrenceScope: RecurrenceEditScopeOption, sendUpdates: SendUpdatesPreference) {}
    func deleteEvent(eventID: UUID, recurrenceScope: RecurrenceEditScopeOption, sendUpdates: SendUpdatesPreference) {}
    func duplicateEvent(eventID: UUID, startDate: Date?, endDate: Date?) {}
    func moveEvent(eventID: UUID, startDate: Date, endDate: Date, recurrenceScope: RecurrenceEditScopeOption) {}
    func resizeEvent(eventID: UUID, startDate: Date, endDate: Date, recurrenceScope: RecurrenceEditScopeOption) {}
    func updateEventRSVP(eventID: UUID, status: AttendeeResponseStatus) {}
    func moveEventToCalendar(eventID: UUID, targetCalendarID: UUID) {}
    func setEventColor(eventID: UUID, colorID: String?) {}
    func openMeetingURL(_ url: URL) {}

    func setCalendarVisibility(calendarID: UUID, isVisible: Bool) {}
    func renameLocalCalendar(calendarID: UUID, title: String) {}
    func deleteLocalCalendar(calendarID: UUID) {}
    func createLocalCalendar(title: String) {}
    func connectGoogleAccount() {}
    func cancelGoogleSignIn() {}
    func reconnectAccount(accountID: UUID) {}
    func signOutAccount(accountID: UUID) {}
    func importICS() {}
    func exportCalendarICS(calendarID: UUID) {}
    func exportEventICS(eventID: UUID) {}

    func syncAllNow() {}
    func reapplyConflict(conflictID: UUID) {}
    func dismissConflict(conflictID: UUID) {}
    func exportRedactedDebugLogs() {}
    func resetLocalCache() {}

    func updatePreferences(_ preferences: TaktPreferences) {}
    func openMainWindow() {}
    func openSettings(tab: SettingsTab) {}
    func quitApp() {}
}

// MARK: - Observable App State

/// Shared `@Observable` state container that all Stage 1 views bind against.
@Observable
@MainActor
public final class CalendarAppState {
    public var selectedDate: Date
    public var visibleDateRange: DateInterval
    public var viewMode: CalendarViewMode
    public var visibleCalendarIDs: Set<UUID>
    public var isolatedCalendarID: UUID?
    public var selectedEventID: UUID?
    public var selectedOccurrenceID: String?
    public var editorPresentation: EventEditorPresentation
    public var isSidebarVisible: Bool
    public var isInspectorVisible: Bool

    public var accounts: [Account]
    public var calendars: [CalendarSource]
    public var occurrences: [EventOccurrence]
    public var attendeesByEventID: [UUID: [EventAttendee]]
    public var preferences: TaktPreferences

    public var isOnline: Bool
    public var pendingMutationCount: Int
    public var conflicts: [SyncConflictSummary]
    public var accountSyncSummaries: [UUID: AccountSyncSummary]
    public var syncStatus: CalendarSyncStatus

    public var activeSettingsTab: SettingsTab
    public var isSettingsModalVisible: Bool
    public var systemColorSchemeIsDark: Bool
    public var activeDraft: EventDraft?
    private var preIsolationVisibleCalendarIDs: Set<UUID>?

    public init(
        selectedDate: Date = Date(),
        visibleDateRange: DateInterval? = nil,
        viewMode: CalendarViewMode? = nil,
        visibleCalendarIDs: Set<UUID> = [],
        isolatedCalendarID: UUID? = nil,
        selectedEventID: UUID? = nil,
        selectedOccurrenceID: String? = nil,
        editorPresentation: EventEditorPresentation = .hidden,
        isSidebarVisible: Bool = true,
        isInspectorVisible: Bool = false,
        accounts: [Account] = [],
        calendars: [CalendarSource] = [],
        occurrences: [EventOccurrence] = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        preferences: TaktPreferences = .default,
        isOnline: Bool = true,
        pendingMutationCount: Int = 0,
        conflicts: [SyncConflictSummary] = [],
        accountSyncSummaries: [UUID: AccountSyncSummary] = [:],
        syncStatus: CalendarSyncStatus = .idle,
        activeSettingsTab: SettingsTab = .general,
        isSettingsModalVisible: Bool = false,
        systemColorSchemeIsDark: Bool = true,
        activeDraft: EventDraft? = nil
    ) {
        let resolvedMode = viewMode ?? preferences.defaultViewMode
        self.selectedDate = selectedDate
        self.viewMode = resolvedMode
        self.visibleDateRange = visibleDateRange ?? CalendarViewMode.dateRange(
            for: resolvedMode,
            anchorDate: selectedDate,
            weekStartsOn: preferences.weekStartsOn
        )
        self.visibleCalendarIDs = visibleCalendarIDs
        self.isolatedCalendarID = isolatedCalendarID
        self.selectedEventID = selectedEventID
        self.selectedOccurrenceID = selectedOccurrenceID
        self.editorPresentation = editorPresentation
        self.isSidebarVisible = isSidebarVisible
        self.isInspectorVisible = isInspectorVisible
        self.accounts = accounts
        self.calendars = calendars
        self.occurrences = occurrences
        self.attendeesByEventID = attendeesByEventID
        self.preferences = preferences
        self.isOnline = isOnline
        self.pendingMutationCount = pendingMutationCount
        self.conflicts = conflicts
        self.accountSyncSummaries = accountSyncSummaries
        self.syncStatus = syncStatus
        self.activeSettingsTab = activeSettingsTab
        self.isSettingsModalVisible = isSettingsModalVisible
        self.systemColorSchemeIsDark = systemColorSchemeIsDark
        self.activeDraft = activeDraft
    }

    // MARK: - Derived Properties

    public var resolvedTheme: TaktTheme {
        TaktTheme.resolved(
            selected: preferences.themePreset,
            matchSystemAppearance: preferences.matchSystemAppearance,
            systemIsDark: systemColorSchemeIsDark,
            preferredDarkPreset: preferences.lastDarkThemePreset
        )
    }

    public var shouldShowWelcome: Bool {
        accounts.isEmpty && calendars.isEmpty
    }

    public var effectiveUses24HourTime: Bool {
        preferences.timeFormat.uses24HourTime()
    }

    public var visibleOccurrences: [EventOccurrence] {
        occurrences.filter { visibleCalendarIDs.contains($0.masterEvent.calendarID) }
    }

    public var selectedOccurrence: EventOccurrence? {
        guard let selectedEventID else { return nil }
        return occurrences.first { $0.masterEvent.id == selectedEventID }
    }

    public func calendar(forID id: UUID) -> CalendarSource? {
        calendars.first { $0.id == id }
    }

    public func color(for calendar: CalendarSource) -> TaktColor {
        resolvedTheme.resolveColor(
            googleColorID: calendar.colorID,
            isEvent: false,
            originalHex: calendar.colorHex,
            useOriginalGoogleColors: preferences.useOriginalGoogleColors
        )
    }

    public func color(for event: Event) -> TaktColor {
        let calendar = calendar(forID: event.calendarID)
        if let rawColorID = event.colorID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawColorID.isEmpty {
            return resolvedTheme.resolveColor(
                googleColorID: rawColorID,
                isEvent: true,
                originalHex: TaktColorSlot.googleEventHex(for: rawColorID),
                useOriginalGoogleColors: preferences.useOriginalGoogleColors
            )
        }
        if let calendar {
            return color(for: calendar)
        }
        return resolvedTheme.eventPalette.blue
    }

    // MARK: - Navigation & Chrome Helpers

    public func recomputeVisibleDateRange(calendar: Calendar = .current) {
        visibleDateRange = CalendarViewMode.dateRange(
            for: viewMode,
            anchorDate: selectedDate,
            weekStartsOn: preferences.weekStartsOn,
            calendar: calendar
        )
    }

    public func selectViewMode(_ mode: CalendarViewMode, calendar: Calendar = .current) {
        viewMode = mode
        recomputeVisibleDateRange(calendar: calendar)
    }

    public func jumpToToday(now: Date = Date(), calendar: Calendar = .current) {
        selectedDate = now
        recomputeVisibleDateRange(calendar: calendar)
    }

    public func stepPeriod(by delta: Int, calendar: Calendar = .current) {
        let target: Date?
        switch viewMode {
        case .day:
            target = calendar.date(byAdding: .day, value: delta, to: selectedDate)
        case .week:
            target = calendar.date(byAdding: .day, value: delta * 7, to: selectedDate)
        case let .customDays(count):
            let step = count == 9 ? 7 : min(max(count, 2), 9)
            target = calendar.date(byAdding: .day, value: delta * step, to: selectedDate)
        case .month:
            target = calendar.date(byAdding: .month, value: delta, to: selectedDate)
        case .agenda:
            target = calendar.date(byAdding: .day, value: delta * 14, to: selectedDate)
        }
        if let target {
            selectedDate = target
            recomputeVisibleDateRange(calendar: calendar)
        }
    }

    public func slideDays(by delta: Int, calendar: Calendar = .current) {
        switch viewMode {
        case .week, .customDays:
            guard let targetStart = calendar.date(byAdding: .day, value: delta, to: visibleDateRange.start) else {
                return
            }
            slideVisibleWindow(toStart: targetStart, calendar: calendar)
        case .day, .month, .agenda:
            guard let target = calendar.date(byAdding: .day, value: delta, to: selectedDate) else { return }
            selectedDate = target
            recomputeVisibleDateRange(calendar: calendar)
        }
    }

    /// Shifts the visible time-grid window directly to `startDate` without snapping Week view
    /// back to the week start boundary, enabling smooth horizontal trackpad panning.
    public func slideVisibleWindow(toStart startDate: Date, calendar: Calendar = .current) {
        let startDay = calendar.startOfDay(for: startDate)
        guard let columnCount = viewMode.columnCount else {
            selectedDate = startDay
            recomputeVisibleDateRange(calendar: calendar)
            return
        }

        let clampedCount = max(1, min(31, columnCount))
        let endDay = calendar.date(byAdding: .day, value: clampedCount, to: startDay)
            ?? startDay.addingTimeInterval(Double(clampedCount) * 86_400)

        if case let .customDays(count) = viewMode, count == 9 {
            selectedDate = calendar.date(byAdding: .day, value: 1, to: startDay) ?? startDay
        } else {
            selectedDate = startDay
        }
        visibleDateRange = DateInterval(start: startDay, end: endDay)
    }

    /// Chooses the default destination calendar for new events, preferring a visible writable
    /// primary Google calendar before falling back to other writable or local calendars.
    public func preferredNewEventCalendar() -> CalendarSource? {
        Self.preferredNewEventCalendar(
            calendars: calendars,
            accounts: accounts,
            visibleCalendarIDs: visibleCalendarIDs
        )
    }

    public nonisolated static func preferredNewEventCalendar(
        calendars: [CalendarSource],
        accounts: [Account] = [],
        visibleCalendarIDs: Set<UUID> = []
    ) -> CalendarSource? {
        let googleAccountIDs = Set(accounts.filter { $0.provider == .google }.map(\.id))
        let writable = calendars.filter { !$0.isReadOnly && !$0.accessRole.isReadOnly }
        guard !writable.isEmpty else { return nil }

        let visibleWritable = writable.filter { visibleCalendarIDs.contains($0.id) }
        return visibleWritable.first(where: { $0.isPrimary && googleAccountIDs.contains($0.accountID) })
            ?? visibleWritable.first(where: { googleAccountIDs.contains($0.accountID) })
            ?? visibleWritable.first(where: \.isPrimary)
            ?? visibleWritable.first
            ?? writable.first(where: { $0.isPrimary && googleAccountIDs.contains($0.accountID) })
            ?? writable.first(where: { googleAccountIDs.contains($0.accountID) })
            ?? writable.first(where: \.isPrimary)
            ?? writable.first
    }

    public func toggleSidebar() {
        isSidebarVisible.toggle()
    }

    public func toggleInspector() {
        isInspectorVisible.toggle()
        if isInspectorVisible {
            if let currentID = editorPresentation.eventID ?? selectedEventID {
                editorPresentation = .inspector(eventID: currentID)
            } else if activeDraft != nil || editorPresentation.isFloating {
                editorPresentation = .inspector(eventID: nil)
            }
        } else if case .inspector = editorPresentation {
            editorPresentation = .hidden
        }
    }

    /// Implements the Hybrid Event Editor routing rule (`VISUAL_SPEC.md` §9):
    /// docked inspector when open, anchored floating popover / quick-look when closed.
    public func presentEvent(id: UUID?, quickLook: Bool = false) {
        selectedEventID = id
        if id == nil {
            selectedOccurrenceID = nil
        }
        if isInspectorVisible {
            editorPresentation = .inspector(eventID: id)
        } else if quickLook, let id {
            editorPresentation = .quickLook(eventID: id)
        } else {
            editorPresentation = .popover(eventID: id)
        }
    }

    public func dockPopoverToInspector() {
        let targetID = editorPresentation.eventID ?? selectedEventID
        isInspectorVisible = true
        editorPresentation = .inspector(eventID: targetID)
    }

    public func dismissEditor() {
        editorPresentation = .hidden
        activeDraft = nil
        selectedOccurrenceID = nil
    }

    public func zoomGrid(by factor: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        preferences.hourHeightScale = TaktPreferences.clampedHourHeightScale(preferences.hourHeightScale * factor)
    }

    public func resetGridZoom() {
        preferences.hourHeightScale = 1.0
    }

    public func setCalendarVisibility(id: UUID, isVisible: Bool) {
        isolatedCalendarID = nil
        preIsolationVisibleCalendarIDs = nil
        if isVisible {
            visibleCalendarIDs.insert(id)
        } else {
            visibleCalendarIDs.remove(id)
        }
    }

    public func isolateCalendar(id: UUID) {
        if isolatedCalendarID == id {
            isolatedCalendarID = nil
            let allIDs = Set(calendars.map(\.id))
            if let previous = preIsolationVisibleCalendarIDs {
                let restored = previous.intersection(allIDs)
                visibleCalendarIDs = restored.isEmpty ? allIDs : restored
            } else {
                visibleCalendarIDs = allIDs
            }
            preIsolationVisibleCalendarIDs = nil
        } else {
            if isolatedCalendarID == nil {
                preIsolationVisibleCalendarIDs = visibleCalendarIDs
            }
            isolatedCalendarID = id
            visibleCalendarIDs = [id]
        }
    }
}
