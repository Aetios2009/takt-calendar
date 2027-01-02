import CalendarCore
import Foundation

/// Formatted output for the macOS top `NSStatusItem` menu bar item (`VISUAL_SPEC.md` §10).
public struct MenuBarStatusItemContent: Equatable, Sendable {
    /// Text displayed next to the `14 × 14 pt` template glyph, or `nil` for icon-only mode.
    public let title: String?
    public let accessibilityLabel: String
    public let targetOccurrence: EventOccurrence?
    public let isOngoing: Bool

    public init(
        title: String?,
        accessibilityLabel: String,
        targetOccurrence: EventOccurrence? = nil,
        isOngoing: Bool = false
    ) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel
        self.targetOccurrence = targetOccurrence
        self.isOngoing = isOngoing
    }
}

/// Relative-time summary shown in the `38 pt` Menu Bar Popover header (`VISUAL_SPEC.md` §10).
public struct MenuBarPopoverHeader: Equatable, Sendable {
    public let title: String
    public let eventTitle: String?
    public let isEmpty: Bool
    public let isOngoing: Bool

    public init(
        title: String,
        eventTitle: String? = nil,
        isEmpty: Bool,
        isOngoing: Bool = false
    ) {
        self.title = title
        self.eventTitle = eventTitle
        self.isEmpty = isEmpty
        self.isOngoing = isOngoing
    }
}

/// Chronological day group rendered inside the read-only Menu Bar Popover.
public struct MenuBarDaySection: Identifiable, Equatable, Sendable {
    public let id: String
    public let dayStart: Date
    public let title: String
    public let occurrences: [EventOccurrence]

    public init(
        id: String,
        dayStart: Date,
        title: String,
        occurrences: [EventOccurrence]
    ) {
        self.id = id
        self.dayStart = dayStart
        self.title = title
        self.occurrences = occurrences
    }
}

/// Pure, unit-testable formatter for the Takt Menu Bar status item and popover.
///
/// Key Milestone 1 rules (`MENU_BAR_AND_NOTIFICATIONS.md` §1–2, `VISUAL_SPEC.md` §10):
/// - Timed events only in the top macOS menu bar title (All-Day events stay in the popover).
/// - Defaults to `1 hour` lookahead; collapses to icon-only outside the window.
/// - Popover header shows `Starting in 12 min`, `Design Review · 4m left`,
///   `Ending in 1 day 5 h 4 min`, or `No upcoming events`.
public enum TaktMenuBarFormatter {
    public static let emptyStateText = "No upcoming events"
    public static let defaultMaxTitleLength = 24
    public static let defaultRefreshInterval: TimeInterval = 30.0

    // MARK: - Top Menu Bar Status Item

    public static func statusItemContent(
        occurrences: [EventOccurrence],
        now: Date,
        mode: MenuBarTitleMode,
        visibleCalendarIDs: Set<UUID>? = nil,
        declinedEventIDs: Set<UUID> = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        maxTitleLength: Int = defaultMaxTitleLength
    ) -> MenuBarStatusItemContent {
        guard case let .countdown(rawLookaheadMinutes) = mode else {
            return MenuBarStatusItemContent(title: nil, accessibilityLabel: "Takt")
        }

        let lookaheadSeconds = TimeInterval(max(1, rawLookaheadMinutes)) * 60.0
        guard lookaheadSeconds.isFinite,
              now.timeIntervalSinceReferenceDate.isFinite,
              let target = nextTimedTarget(
            occurrences: occurrences,
            now: now,
            visibleCalendarIDs: visibleCalendarIDs,
            declinedEventIDs: declinedEventIDs,
            attendeesByEventID: attendeesByEventID
        ) else {
            return MenuBarStatusItemContent(title: nil, accessibilityLabel: "Takt")
        }

        let eventTitle = sanitizedTitle(target.occurrence.masterEvent.title)
        let truncated = truncate(eventTitle, maxLength: maxTitleLength)

        if target.isOngoing {
            let remaining = max(1, target.occurrence.occurrenceEnd.timeIntervalSince(now))
            let countdown = compactDuration(seconds: remaining)
            let formatted = "\(truncated) · \(countdown) left"
            let accessibility = "Takt: \(eventTitle), \(countdown) left"
            return MenuBarStatusItemContent(
                title: formatted,
                accessibilityLabel: accessibility,
                targetOccurrence: target.occurrence,
                isOngoing: true
            )
        }

        let untilStart = target.occurrence.occurrenceStart.timeIntervalSince(now)
        guard untilStart <= lookaheadSeconds else {
            return MenuBarStatusItemContent(title: nil, accessibilityLabel: "Takt")
        }

        let countdown = compactDuration(seconds: max(1, untilStart))
        let formatted = "\(truncated) in \(countdown)"
        let accessibility = "Takt: \(eventTitle) in \(countdown)"
        return MenuBarStatusItemContent(
            title: formatted,
            accessibilityLabel: accessibility,
            targetOccurrence: target.occurrence,
            isOngoing: false
        )
    }

    // MARK: - Popover Header

    public static func popoverHeader(
        occurrences: [EventOccurrence],
        now: Date,
        visibleCalendarIDs: Set<UUID>? = nil,
        declinedEventIDs: Set<UUID> = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        maxTitleLength: Int = 26
    ) -> MenuBarPopoverHeader {
        guard let target = nextTimedTarget(
            occurrences: occurrences,
            now: now,
            visibleCalendarIDs: visibleCalendarIDs,
            declinedEventIDs: declinedEventIDs,
            attendeesByEventID: attendeesByEventID
        ) else {
            return MenuBarPopoverHeader(title: emptyStateText, isEmpty: true)
        }

        let eventTitle = sanitizedTitle(target.occurrence.masterEvent.title)
        let truncated = truncate(eventTitle, maxLength: maxTitleLength)

        if target.isOngoing {
            let remaining = max(1, target.occurrence.occurrenceEnd.timeIntervalSince(now))
            if remaining >= 86_400 {
                return MenuBarPopoverHeader(
                    title: "Ending in \(verboseDuration(seconds: remaining))",
                    eventTitle: eventTitle,
                    isEmpty: false,
                    isOngoing: true
                )
            }
            let countdown = compactDuration(seconds: remaining)
            return MenuBarPopoverHeader(
                title: "\(truncated) · \(countdown) left",
                eventTitle: eventTitle,
                isEmpty: false,
                isOngoing: true
            )
        }

        let untilStart = max(1, target.occurrence.occurrenceStart.timeIntervalSince(now))
        return MenuBarPopoverHeader(
            title: "Starting in \(verboseDuration(seconds: untilStart))",
            eventTitle: eventTitle,
            isEmpty: false,
            isOngoing: false
        )
    }

    // MARK: - Popover Day Sections

    public static func upcomingDaySections(
        occurrences: [EventOccurrence],
        now: Date,
        visibleCalendarIDs: Set<UUID>? = nil,
        declinedEventIDs: Set<UUID> = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        horizonDays: Int = 7,
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> [MenuBarDaySection] {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return [] }
        let todayStart = calendar.startOfDay(for: now)
        let clampedHorizon = min(max(1, horizonDays), 3_660)
        let horizonEnd = calendar.date(byAdding: .day, value: clampedHorizon, to: todayStart)
            ?? todayStart.addingTimeInterval(Double(clampedHorizon) * 86_400)

        let relevant = occurrences.filter { occurrence in
            let event = occurrence.masterEvent
            if event.status == .cancelled { return false }
            if !occurrence.occurrenceStart.timeIntervalSinceReferenceDate.isFinite
                || !occurrence.occurrenceEnd.timeIntervalSinceReferenceDate.isFinite {
                return false
            }
            if isDeclined(
                eventID: event.id,
                declinedEventIDs: declinedEventIDs,
                attendeesByEventID: attendeesByEventID
            ) {
                return false
            }
            if let visibleCalendarIDs, !visibleCalendarIDs.contains(event.calendarID) {
                return false
            }
            if occurrence.occurrenceEnd <= now { return false }
            if occurrence.occurrenceStart >= horizonEnd { return false }
            return true
        }

        var grouped: [Date: [EventOccurrence]] = [:]
        for occurrence in relevant {
            let eventDay = calendar.startOfDay(for: occurrence.occurrenceStart)
            let bucketDay = eventDay < todayStart ? todayStart : eventDay
            grouped[bucketDay, default: []].append(occurrence)
        }

        let idFormatter = DateFormatter()
        idFormatter.calendar = calendar
        idFormatter.locale = Locale(identifier: "en_US_POSIX")
        idFormatter.timeZone = calendar.timeZone
        idFormatter.dateFormat = "yyyy-MM-dd"

        return grouped.keys.sorted().map { dayStart in
            let sortedEvents = (grouped[dayStart] ?? []).sorted { lhs, rhs in
                if lhs.masterEvent.isAllDay != rhs.masterEvent.isAllDay {
                    return lhs.masterEvent.isAllDay && !rhs.masterEvent.isAllDay
                }
                if lhs.occurrenceStart != rhs.occurrenceStart {
                    return lhs.occurrenceStart < rhs.occurrenceStart
                }
                if lhs.occurrenceEnd != rhs.occurrenceEnd {
                    return lhs.occurrenceEnd < rhs.occurrenceEnd
                }
                return lhs.masterEvent.title.localizedCaseInsensitiveCompare(rhs.masterEvent.title) == .orderedAscending
            }

            return MenuBarDaySection(
                id: idFormatter.string(from: dayStart),
                dayStart: dayStart,
                title: daySectionTitle(for: dayStart, now: now, calendar: calendar, locale: locale),
                occurrences: sortedEvents
            )
        }
    }

    public static func daySectionTitle(
        for dayStart: Date,
        now: Date,
        calendar: Calendar = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        if calendar.isDate(dayStart, inSameDayAs: now) {
            return "Today"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           calendar.isDate(dayStart, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEE MMM d, yyyy"
        return formatter.string(from: dayStart)
    }

    public static func formatRowTime(
        occurrence: EventOccurrence,
        uses24HourTime: Bool,
        timeZone: TimeZone = .current,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> String {
        if occurrence.masterEvent.isAllDay {
            return "All-day"
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = uses24HourTime ? "HH:mm" : "h:mm a"
        return formatter.string(from: occurrence.occurrenceStart)
    }

    // MARK: - Low-Power Refresh Scheduling

    /// Computes delay to the next 30-second boundary so the status item stays synchronized
    /// with wall-clock minutes without waking the CPU unnecessarily.
    public static func nextTickDelay(
        now: Date,
        interval: TimeInterval = defaultRefreshInterval
    ) -> TimeInterval {
        let step = interval.isFinite ? max(1.0, interval) : defaultRefreshInterval
        let timestamp = now.timeIntervalSinceReferenceDate
        guard timestamp.isFinite else { return step }
        let remainder = timestamp.truncatingRemainder(dividingBy: step)
        let normalizedRemainder = remainder < 0 ? remainder + step : remainder
        let delay = step - normalizedRemainder
        guard delay.isFinite, delay >= 0.5 else { return step }
        return min(delay, step)
    }

    // MARK: - Duration & Text Helpers

    private static let maxSanitizedInputCharacters = 1_024
    private static let maxCeiledMinutes = 52_560_000 // ~100 years

    private static func ceiledMinutes(from seconds: TimeInterval) -> Int {
        let safeSeconds = seconds.isFinite ? max(0, seconds) : 0
        let adjusted = max(0, safeSeconds - 1e-6)
        let rawMinutes = ceil(adjusted / 60.0)
        guard rawMinutes.isFinite else { return maxCeiledMinutes }
        return max(1, Int(min(rawMinutes, Double(maxCeiledMinutes))))
    }

    /// Compact countdown used in the menu bar (`12m`, `4m`, `1h 05m`, `2d 3h`).
    public static func compactDuration(seconds: TimeInterval) -> String {
        let totalMinutes = ceiledMinutes(from: seconds)
        if totalMinutes < 60 {
            return "\(totalMinutes)m"
        }
        let days = totalMinutes / 1_440
        let remainingAfterDays = totalMinutes % 1_440
        let hours = remainingAfterDays / 60
        let minutes = remainingAfterDays % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        return minutes > 0 ? String(format: "%dh %02dm", hours, minutes) : "\(hours)h"
    }

    /// Verbose relative duration used in the popover header (`12 min`, `1 h 5 min`, `1 day 5 h 4 min`).
    public static func verboseDuration(seconds: TimeInterval) -> String {
        let totalMinutes = ceiledMinutes(from: seconds)
        let days = totalMinutes / 1_440
        let remainingAfterDays = totalMinutes % 1_440
        let hours = remainingAfterDays / 60
        let minutes = remainingAfterDays % 60

        var parts: [String] = []
        if days > 0 {
            parts.append(days == 1 ? "1 day" : "\(days) days")
        }
        if hours > 0 {
            parts.append("\(hours) h")
        }
        if minutes > 0 || parts.isEmpty {
            parts.append("\(minutes) min")
        }
        return parts.joined(separator: " ")
    }

    public static func sanitizedTitle(_ raw: String) -> String {
        let bounded = raw.count > maxSanitizedInputCharacters
            ? String(raw.prefix(maxSanitizedInputCharacters))
            : raw
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(bounded.unicodeScalars.count)
        var previousWasSpace = false
        for scalar in bounded.unicodeScalars {
            let value = scalar.value
            let isControl = value <= 0x1F
                || (0x7F...0x9F).contains(value)
                || value == 0x2028
                || value == 0x2029
            if isControl {
                if !previousWasSpace {
                    scalars.append(" ")
                    previousWasSpace = true
                }
            } else {
                scalars.append(scalar)
                previousWasSpace = CharacterSet.whitespaces.contains(scalar)
            }
        }
        let singleLine = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return singleLine.isEmpty ? "Untitled" : singleLine
    }

    public static func truncate(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = max(4, maxLength)
        guard trimmed.count > limit else { return trimmed }
        let prefix = trimmed.prefix(limit - 1).trimmingCharacters(in: .whitespaces)
        return "\(prefix)…"
    }

    // MARK: - Candidate Selection

    private struct TimedTarget {
        let occurrence: EventOccurrence
        let isOngoing: Bool
    }

    private static func isDeclined(
        eventID: UUID,
        declinedEventIDs: Set<UUID>,
        attendeesByEventID: [UUID: [EventAttendee]]
    ) -> Bool {
        if declinedEventIDs.contains(eventID) {
            return true
        }
        if let attendees = attendeesByEventID[eventID],
           attendees.contains(where: { $0.isSelf && $0.responseStatus == .declined }) {
            return true
        }
        return false
    }

    private static func nextTimedTarget(
        occurrences: [EventOccurrence],
        now: Date,
        visibleCalendarIDs: Set<UUID>?,
        declinedEventIDs: Set<UUID>,
        attendeesByEventID: [UUID: [EventAttendee]]
    ) -> TimedTarget? {
        guard now.timeIntervalSinceReferenceDate.isFinite else { return nil }
        let eligible = occurrences.filter { occurrence in
            let event = occurrence.masterEvent
            guard event.status != .cancelled else { return false }
            guard !event.isAllDay else { return false }
            guard event.eventType != .workingLocation else { return false }
            guard occurrence.occurrenceStart.timeIntervalSinceReferenceDate.isFinite,
                  occurrence.occurrenceEnd.timeIntervalSinceReferenceDate.isFinite else { return false }
            guard !isDeclined(
                eventID: event.id,
                declinedEventIDs: declinedEventIDs,
                attendeesByEventID: attendeesByEventID
            ) else {
                return false
            }
            if let visibleCalendarIDs, !visibleCalendarIDs.contains(event.calendarID) {
                return false
            }
            return occurrence.occurrenceEnd > now
        }

        let ongoing = eligible
            .filter { $0.occurrenceStart <= now }
            .sorted { lhs, rhs in
                if lhs.occurrenceEnd != rhs.occurrenceEnd {
                    return lhs.occurrenceEnd < rhs.occurrenceEnd
                }
                if lhs.occurrenceStart != rhs.occurrenceStart {
                    return lhs.occurrenceStart < rhs.occurrenceStart
                }
                return lhs.masterEvent.title.localizedCaseInsensitiveCompare(rhs.masterEvent.title) == .orderedAscending
            }

        if let current = ongoing.first {
            return TimedTarget(occurrence: current, isOngoing: true)
        }

        let upcoming = eligible
            .filter { $0.occurrenceStart > now }
            .sorted { lhs, rhs in
                if lhs.occurrenceStart != rhs.occurrenceStart {
                    return lhs.occurrenceStart < rhs.occurrenceStart
                }
                if lhs.occurrenceEnd != rhs.occurrenceEnd {
                    return lhs.occurrenceEnd < rhs.occurrenceEnd
                }
                return lhs.masterEvent.title.localizedCaseInsensitiveCompare(rhs.masterEvent.title) == .orderedAscending
            }

        if let next = upcoming.first {
            return TimedTarget(occurrence: next, isOngoing: false)
        }

        return nil
    }
}
