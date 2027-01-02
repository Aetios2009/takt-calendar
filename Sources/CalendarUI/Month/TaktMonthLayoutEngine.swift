import CalendarCore
import CoreGraphics
import Foundation

/// A multi-day or all-day ribbon segment clipped to a single week row in Month View.
public struct MonthSpanSegment: Identifiable, Equatable, Sendable {
    public var id: String { "\(event.id)-w\(weekIndex)-r\(rowIndex)" }
    public let event: TaktGridEventItem
    public let weekIndex: Int
    public let startColumn: Int
    public let endColumn: Int // exclusive (1...7)
    public let rowIndex: Int
    /// `true` when the event continues from the previous week row (flatten left corners).
    public let clipsStart: Bool
    /// `true` when the event continues into the next week row (flatten right corners).
    public let clipsEnd: Bool

    public var columnSpan: Int { max(1, endColumn - startColumn) }
}

/// Packed layout for a single week row in Month View (`VISUAL_SPEC.md` §7.2).
public struct MonthWeekRowLayout: Identifiable, Sendable {
    public var id: Int { weekIndex }
    public let weekIndex: Int
    public let days: [Date]
    public let spanningSegments: [MonthSpanSegment]
    /// Timed (single-day) events sorted chronologically per day column index (`0...6`).
    public let timedEventsByColumn: [[TaktGridEventItem]]
    /// All events (spanning + timed) intersecting each day column (`0...6`) for the overflow popover.
    public let allEventsByColumn: [[TaktGridEventItem]]
    /// Number of horizontal spanning rows occupied in each day column (`0...6`).
    public let spanRowCountByColumn: [Int]
}

/// Pure Month View layout engine: grid generation, multi-day week-row wrapping,
/// weekday headers, and dynamic `+N more` overflow slot calculation.
public enum TaktMonthLayoutEngine {
    /// Computes the dynamic slot budget for each week row (`max(1, floor((rowHeight - 26) / 20))`).
    public static func maxVisibleSlots(forRowHeight rowHeight: CGFloat) -> Int {
        max(1, Int(floor((rowHeight - 26.0) / 20.0)))
    }

    /// Returns localized short weekday names ordered according to `weekStartsOn`.
    public static func weekdayHeaders(weekStartsOn: WeekdayStart) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        let symbols = formatter.shortWeekdaySymbols ?? ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        guard symbols.count == 7 else {
            switch weekStartsOn {
            case .monday:
                return ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
            case .sunday:
                return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
            }
        }
        switch weekStartsOn {
        case .monday:
            return Array(symbols[1...]) + [symbols[0]]
        case .sunday:
            return symbols
        }
    }

    /// Generates 5 or 6 week rows (each with 7 days) covering the month containing `anchorDate`.
    public static func monthWeeks(
        for anchorDate: Date,
        weekStartsOn: WeekdayStart,
        calendar baseCalendar: Calendar = .current
    ) -> [[Date]] {
        var calendar = baseCalendar
        calendar.firstWeekday = weekStartsOn.firstWeekday

        let rawMonthStart = calendar.dateInterval(of: .month, for: anchorDate)?.start ?? anchorDate
        let monthStart = calendar.startOfDay(for: rawMonthStart)
        let weekday = calendar.component(.weekday, from: monthStart)
        let leadingDays = (weekday - calendar.firstWeekday + 7) % 7
        let rawGridStart = calendar.date(byAdding: .day, value: -leadingDays, to: monthStart) ?? monthStart
        let gridStart = calendar.startOfDay(for: rawGridStart)

        let monthRange = calendar.range(of: .day, in: .month, for: monthStart) ?? 1..<32
        let rawLastDay = calendar.date(byAdding: .day, value: monthRange.count - 1, to: monthStart) ?? monthStart
        let monthLastDay = calendar.startOfDay(for: rawLastDay)
        let daysFromGridStart = calendar.dateComponents([.day], from: gridStart, to: monthLastDay).day ?? 30
        let weekCount = (daysFromGridStart / 7) + 1
        let clampedWeeks = min(max(weekCount, 5), 6)

        var weeks: [[Date]] = []
        weeks.reserveCapacity(clampedWeeks)
        for weekIdx in 0..<clampedWeeks {
            var row: [Date] = []
            row.reserveCapacity(7)
            for colIdx in 0..<7 {
                let offset = weekIdx * 7 + colIdx
                let day = calendar.date(byAdding: .day, value: offset, to: gridStart) ?? gridStart.addingTimeInterval(Double(offset) * 86_400)
                row.append(calendar.startOfDay(for: day))
            }
            weeks.append(row)
        }
        return weeks
    }

    /// Computes complete week-row layouts including wrapped multi-day spanning bars and timed rows.
    public static func layoutMonth(
        events rawEvents: [TaktGridEventItem],
        weeks: [[Date]],
        showDeclinedEvents: Bool,
        calendar: Calendar = .current
    ) -> [MonthWeekRowLayout] {
        let filtered = TaktGridLayoutEngine.filterEvents(rawEvents, showDeclinedEvents: showDeclinedEvents)
            .filter { !$0.isWorkingLocation }

        return weeks.enumerated().map { weekIndex, weekDays in
            layoutWeekRow(
                weekIndex: weekIndex,
                days: weekDays,
                events: filtered,
                calendar: calendar
            )
        }
    }

    private static func layoutWeekRow(
        weekIndex: Int,
        days: [Date],
        events: [TaktGridEventItem],
        calendar: Calendar
    ) -> MonthWeekRowLayout {
        let weekDays = Array(days.prefix(7))
        guard let firstDay = weekDays.first,
              let lastDay = weekDays.last,
              let weekEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: lastDay)) else {
            return MonthWeekRowLayout(
                weekIndex: weekIndex,
                days: weekDays,
                spanningSegments: [],
                timedEventsByColumn: Array(repeating: [], count: 7),
                allEventsByColumn: Array(repeating: [], count: 7),
                spanRowCountByColumn: Array(repeating: 0, count: 7)
            )
        }
        let weekStart = calendar.startOfDay(for: firstDay)

        // Partition events into spanning/all-day ribbons vs single-day timed rows.
        struct RawSpan {
            let event: TaktGridEventItem
            let startCol: Int
            let endCol: Int
            let clipsStart: Bool
            let clipsEnd: Bool
        }

        var rawSpans: [RawSpan] = []
        var timedByCol: [[TaktGridEventItem]] = Array(repeating: [], count: 7)
        var allByCol: [[TaktGridEventItem]] = Array(repeating: [], count: 7)

        for event in events {
            let normalizedEnd = event.isAllDay ? event.endDate : max(event.startDate, event.endDate)
            if event.isAllDay {
                guard normalizedEnd > event.startDate && event.startDate < weekEnd && normalizedEnd > weekStart else {
                    continue
                }
            } else if normalizedEnd > event.startDate {
                guard event.startDate < weekEnd && normalizedEnd > weekStart else { continue }
            } else {
                guard event.startDate >= weekStart && event.startDate < weekEnd else { continue }
            }

            var firstCol: Int?
            var lastColExclusive = 0
            for (col, rawDay) in weekDays.enumerated() {
                let dayStart = calendar.startOfDay(for: rawDay)
                guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
                let intersects: Bool
                if normalizedEnd > event.startDate {
                    intersects = event.startDate < dayEnd && normalizedEnd > dayStart
                } else {
                    intersects = event.startDate >= dayStart && event.startDate < dayEnd
                }
                if intersects {
                    if firstCol == nil { firstCol = col }
                    lastColExclusive = col + 1
                    allByCol[col].append(event)
                }
            }

            guard let startCol = firstCol, lastColExclusive > startCol else { continue }

            let inclusiveEnd = normalizedEnd > event.startDate
                ? normalizedEnd.addingTimeInterval(-0.001)
                : event.startDate
            let isMultiDay = !calendar.isDate(event.startDate, inSameDayAs: inclusiveEnd)
            if event.isAllDay || isMultiDay {
                rawSpans.append(
                    RawSpan(
                        event: event,
                        startCol: startCol,
                        endCol: min(7, lastColExclusive),
                        clipsStart: event.startDate < weekStart,
                        clipsEnd: normalizedEnd > weekEnd
                    )
                )
            } else {
                timedByCol[startCol].append(event)
            }
        }

        // Sort spanning events: earlier start first, longer span first, title/id deterministic.
        rawSpans.sort { lhs, rhs in
            if lhs.startCol != rhs.startCol { return lhs.startCol < rhs.startCol }
            let lhsSpan = lhs.endCol - lhs.startCol
            let rhsSpan = rhs.endCol - rhs.startCol
            if lhsSpan != rhsSpan { return lhsSpan > rhsSpan }
            return lhs.event.id < rhs.event.id
        }

        // Pack spans into horizontal rows.
        var rowEnds: [Int] = []
        var segments: [MonthSpanSegment] = []
        var spanRowCountByCol = Array(repeating: 0, count: 7)

        for span in rawSpans {
            var chosenRow: Int?
            for row in 0..<rowEnds.count where rowEnds[row] <= span.startCol {
                chosenRow = row
                rowEnds[row] = span.endCol
                break
            }
            let row: Int
            if let existingRow = chosenRow {
                row = existingRow
            } else {
                row = rowEnds.count
                rowEnds.append(span.endCol)
            }
            for col in span.startCol..<span.endCol {
                spanRowCountByCol[col] = max(spanRowCountByCol[col], row + 1)
            }
            segments.append(
                MonthSpanSegment(
                    event: span.event,
                    weekIndex: weekIndex,
                    startColumn: span.startCol,
                    endColumn: span.endCol,
                    rowIndex: row,
                    clipsStart: span.clipsStart,
                    clipsEnd: span.clipsEnd
                )
            )
        }

        // Sort timed and popover lists chronologically with deterministic tie-breakers.
        let sortEvents: (TaktGridEventItem, TaktGridEventItem) -> Bool = { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            if lhs.startDate != rhs.startDate { return lhs.startDate < rhs.startDate }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame { return titleOrder == .orderedAscending }
            return lhs.id < rhs.id
        }

        for col in 0..<7 {
            timedByCol[col].sort(by: sortEvents)
            allByCol[col].sort(by: sortEvents)
        }

        return MonthWeekRowLayout(
            weekIndex: weekIndex,
            days: weekDays,
            spanningSegments: segments,
            timedEventsByColumn: timedByCol,
            allEventsByColumn: allByCol,
            spanRowCountByColumn: spanRowCountByCol
        )
    }

    /// Calculates visible timed events and hidden `+N more` overflow count for a column.
    public static func columnOverflow(
        visibleSpanRows: Int,
        timedEvents: [TaktGridEventItem],
        maxSlots: Int
    ) -> (visibleSpansLimit: Int, visibleTimed: [TaktGridEventItem], overflowCount: Int) {
        let totalItems = visibleSpanRows + timedEvents.count
        if totalItems <= maxSlots {
            return (visibleSpanRows, timedEvents, 0)
        }
        // Reserve bottom slot for `+N more` pill.
        let usableSlots = max(0, maxSlots - 1)
        let allowedSpans = min(visibleSpanRows, usableSlots)
        let remainingForTimed = max(0, usableSlots - allowedSpans)
        let shownTimed = Array(timedEvents.prefix(remainingForTimed))
        let hiddenCount = (visibleSpanRows - allowedSpans) + (timedEvents.count - shownTimed.count)
        return (allowedSpans, shownTimed, max(0, hiddenCount))
    }
}
