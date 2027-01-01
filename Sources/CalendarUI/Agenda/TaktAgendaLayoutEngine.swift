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

/// Pure chronological grouping engine for Agenda View.
public enum TaktAgendaLayoutEngine {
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

        let keyFormatter = DateFormatter()
        keyFormatter.locale = Locale(identifier: "en_US_POSIX")
        keyFormatter.timeZone = calendar.timeZone
        keyFormatter.dateFormat = "yyyy-MM-dd"

        let shortDateFormatter = DateFormatter()
        shortDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        shortDateFormatter.timeZone = calendar.timeZone
        shortDateFormatter.dateFormat = "EEE, MMM d"

        let fullDateFormatter = DateFormatter()
        fullDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        fullDateFormatter.timeZone = calendar.timeZone
        fullDateFormatter.dateFormat = "EEE, MMM d, yyyy"

        var sections: [AgendaDaySection] = []

        for offset in 0..<daySpan {
            guard let dayStart = calendar.date(byAdding: .day, value: offset, to: startDay),
                  let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                continue
            }

            let isToday = calendar.isDate(dayStart, inSameDayAs: todayStart)
            let isTomorrow = tomorrowStart.map { calendar.isDate(dayStart, inSameDayAs: $0) } ?? false

            let dayEvents = filtered.filter { $0.startDate < dayEnd && $0.endDate > dayStart }
                .sorted { lhs, rhs in
                    if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                    if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }

            // Skip empty days except Today (Today always renders).
            if dayEvents.isEmpty && !isToday {
                continue
            }

            let dayKey = keyFormatter.string(from: dayStart)
            let primaryLabel: String?
            let dateLabel: String
            if isToday {
                primaryLabel = "Today"
                dateLabel = shortDateFormatter.string(from: dayStart)
            } else if isTomorrow {
                primaryLabel = "Tomorrow"
                dateLabel = shortDateFormatter.string(from: dayStart)
            } else {
                primaryLabel = nil
                let sameYear = calendar.component(.year, from: dayStart) == calendar.component(.year, from: todayStart)
                dateLabel = (sameYear ? shortDateFormatter : fullDateFormatter).string(from: dayStart)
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
        let eventStartDay = calendar.startOfDay(for: event.startDate)
        let inclusiveEnd = event.endDate.addingTimeInterval(-1)
        let eventEndDay = calendar.startOfDay(for: max(event.startDate, inclusiveEnd))
        let totalDays = (calendar.dateComponents([.day], from: eventStartDay, to: eventEndDay).day ?? 0) + 1
        guard totalDays >= 2 else { return nil }

        let currentDayIndex = (calendar.dateComponents([.day], from: eventStartDay, to: dayStart).day ?? 0) + 1
        let clamped = min(max(currentDayIndex, 1), totalDays)
        return "Day \(clamped) of \(totalDays)"
    }
}
