import CalendarCore
import Foundation

/// A single row item inside an Agenda day section.
public struct AgendaEventRow: Identifiable, Equatable, Sendable {
    public var id: String { "\(dayKey)-\(event.id)" }
    public let dayKey: String
    public let event: TaktGridEventItem
    /// Non-nil for multi-day events (e.g. `"Day 2 of 3"`).
    public let multiDayBadge: String?
    public let isPast: Bool
}

/// Chronological day group rendered in Agenda View (`VISUAL_SPEC.md` §7.3).
public struct AgendaDaySection: Identifiable, Equatable, Sendable {
    public var id: String { dayKey }
    public let dayKey: String
    public let date: Date
    public let isToday: Bool
    public let isTomorrow: Bool
    /// Accent primary prefix (`"Today"` or `"Tomorrow"`), or `nil` for regular formatted dates.
    public let primaryLabel: String?
    /// Secondary muted label (`"Thu, Dec 31"`) or full formatted date (`"Fri, Jan 1, 2027"`).
    public let formattedDateLabel: String
    public let rows: [AgendaEventRow]
}

/// A free-time gap (> 30 min) between non-overlapping timed events in an Agenda day section.
public struct AgendaFreeGap: Identifiable, Equatable, Sendable {
    public var id: String { "gap-\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))" }
    public let start: Date
    public let end: Date

    public var durationMinutes: Int {
        max(0, Int(round(end.timeIntervalSince(start) / 60.0)))
    }

    public var formattedLabel: String {
        let hours = durationMinutes / 60
        let mins = durationMinutes % 60
        if hours > 0 && mins > 0 {
            return "\(hours)h \(mins)m free"
        } else if hours > 0 {
            return "\(hours)h free"
        }
        return "\(mins)m free"
    }
}

/// Pure filter options for the Agenda inline filter bar.
public enum AgendaFilterChip: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case meetings = "Meetings"
    case allDay = "All-day"
    case declined = "Declined"

    public var id: String { rawValue }

    public func matches(_ event: TaktGridEventItem) -> Bool {
        switch self {
        case .all:
            return true
        case .meetings:
            return event.meetingURL != nil
        case .allDay:
            return event.isAllDay
        case .declined:
            return event.isDeclined
        }
    }
}

/// Pure chronological grouping engine for Agenda View.
public enum TaktAgendaLayoutEngine {
    /// Returns a formatted Markdown agenda summary for a day section.
    public static func markdownSummary(
        for section: AgendaDaySection,
        use24HourTime: Bool,
        timeZone: TimeZone
    ) -> String {
        let headerTitle: String
        if let primary = section.primaryLabel {
            headerTitle = "\(primary) — \(section.formattedDateLabel)"
        } else {
            headerTitle = section.formattedDateLabel
        }
        var lines = ["## \(headerTitle)"]
        if section.rows.isEmpty {
            lines.append("- No events")
            return lines.joined(separator: "\n")
        }
        for row in section.rows {
            let item = row.event
            let timeText = item.isAllDay
                ? "All-day"
                : TaktGridFormatting.timeRange(
                    start: item.startDate,
                    end: item.endDate,
                    use24HourTime: use24HourTime,
                    timeZone: timeZone
                )
            var line = "- **\(timeText)** · \(item.title)"
            if let badge = row.multiDayBadge {
                line += " (\(badge))"
            }
            if let meetingURL = item.meetingURL {
                line += " — [Join](\(meetingURL.absoluteString))"
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// Computes free-time gap (> 30 min) keyed by the preceding row's `id` within ordered timed rows.
    public static func freeGapsByPrecedingRowID(
        in timedRows: [AgendaEventRow],
        minimumGapMinutes: Int = 30
    ) -> [String: AgendaFreeGap] {
        guard timedRows.count >= 2 else { return [:] }
        var gaps: [String: AgendaFreeGap] = [:]
        var latestEnd = timedRows[0].event.endDate
        for index in 1..<timedRows.count {
            let prev = timedRows[index - 1]
            let next = timedRows[index]
            if next.event.startDate > latestEnd {
                let gapMinutes = next.event.startDate.timeIntervalSince(latestEnd) / 60.0
                if gapMinutes > Double(minimumGapMinutes) {
                    gaps[prev.id] = AgendaFreeGap(start: latestEnd, end: next.event.startDate)
                }
            }
            if next.event.endDate > latestEnd {
                latestEnd = next.event.endDate
            }
        }
        return gaps
    }

    /// Groups visible events into chronological day sections across `[range.start, range.end)`.
    /// - Empty future days are skipped so the list stays dense.
    /// - `Today` always renders at the top (showing `"No events"` when empty).
    public static func buildSections(
        events rawEvents: [TaktGridEventItem],
        in range: DateInterval,
        today: Date = Date(),
        showDeclinedEvents: Bool = true,
        calendar: Calendar = .current
    ) -> [AgendaDaySection] {
        let filtered = TaktGridLayoutEngine.filterEvents(rawEvents, showDeclinedEvents: showDeclinedEvents)
            .filter { !$0.isWorkingLocation }

        let startDay = calendar.startOfDay(for: range.start)
        let todayStart = calendar.startOfDay(for: today)
        let tomorrowStart = calendar.date(byAdding: .day, value: 1, to: todayStart)
        let endDay = calendar.startOfDay(for: range.end)
        let daySpan = max(1, calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 60)

        var sections: [AgendaDaySection] = []

        for offset in 0..<daySpan {
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: startDay),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                continue
            }

            let isToday = calendar.isDate(dayStart, inSameDayAs: todayStart)
            let isTomorrow = tomorrowStart.map { calendar.isDate(dayStart, inSameDayAs: $0) } ?? false

            let dayEvents = filtered.filter { event in
                if event.isAllDay {
                    return event.endDate > event.startDate && event.startDate < dayEnd && event.endDate > dayStart
                }
                let normalizedEnd = max(event.startDate, event.endDate)
                if normalizedEnd > event.startDate {
                    return event.startDate < dayEnd && normalizedEnd > dayStart
                }
                return event.startDate >= dayStart && event.startDate < dayEnd
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
                return lhs.id < rhs.id
            }

            // Skip empty days except Today (Today always renders).
            if dayEvents.isEmpty && !isToday {
                continue
            }

            let dayKey = TaktGridFormatting.formattedDate(
                dayStart,
                format: "yyyy-MM-dd",
                timeZone: calendar.timeZone,
                locale: Locale(identifier: "en_US_POSIX")
            )
            let primaryLabel: String?
            let dateLabel: String
            if isToday {
                primaryLabel = "Today"
                dateLabel = TaktGridFormatting.formattedDate(dayStart, format: "EEE, MMM d", timeZone: calendar.timeZone)
            } else if isTomorrow {
                primaryLabel = "Tomorrow"
                dateLabel = TaktGridFormatting.formattedDate(dayStart, format: "EEE, MMM d", timeZone: calendar.timeZone)
            } else {
                primaryLabel = nil
                let sameYear = calendar.component(.year, from: dayStart) == calendar.component(.year, from: todayStart)
                let format = sameYear ? "EEE, MMM d" : "EEE, MMM d, yyyy"
                dateLabel = TaktGridFormatting.formattedDate(dayStart, format: format, timeZone: calendar.timeZone)
            }

            let rows = dayEvents.map { event -> AgendaEventRow in
                let badge = multiDayBadge(for: event, on: dayStart, calendar: calendar)
                return AgendaEventRow(
                    dayKey: dayKey,
                    event: event,
                    multiDayBadge: badge,
                    isPast: event.endDate <= today
                )
            }

            sections.append(
                AgendaDaySection(
                    dayKey: dayKey,
                    date: dayStart,
                    isToday: isToday,
                    isTomorrow: isTomorrow,
                    primaryLabel: primaryLabel,
                    formattedDateLabel: dateLabel,
                    rows: rows
                )
            )
        }

        return sections
    }

    /// Returns `"Day N of M"` when an event spans 2 or more calendar days, or `nil` for single-day events.
    public static func multiDayBadge(
        for event: TaktGridEventItem,
        on dayStart: Date,
        calendar: Calendar = .current
    ) -> String? {
        let normalizedDayStart = calendar.startOfDay(for: dayStart)
        let eventStartDay = calendar.startOfDay(for: event.startDate)
        let normalizedEnd = max(event.startDate, event.endDate)
        let inclusiveEnd = normalizedEnd > event.startDate
            ? normalizedEnd.addingTimeInterval(-0.001)
            : event.startDate
        let eventEndDay = calendar.startOfDay(for: inclusiveEnd)
        let totalDays = (calendar.dateComponents([.day], from: eventStartDay, to: eventEndDay).day ?? 0) + 1
        guard totalDays >= 2 else { return nil }

        let currentDayIndex = (calendar.dateComponents([.day], from: eventStartDay, to: normalizedDayStart).day ?? 0) + 1
        let clamped = min(max(currentDayIndex, 1), totalDays)
        return "Day \(clamped) of \(totalDays)"
    }
}
