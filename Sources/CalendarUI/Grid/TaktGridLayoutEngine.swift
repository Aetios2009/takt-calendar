import CalendarCore
import CoreGraphics
import Foundation

/// Pure layout and formatting engine for the AppKit Time Grid (`VISUAL_SPEC.md` §7.1 & §8).
public enum TaktGridLayoutEngine {
    private struct TimedSlice {
        let event: TaktGridEventItem
        let startMinute: Int
        let endMinute: Int
        let effectiveEndMinute: Int
    }

    /// Filters declined events according to `showDeclinedEvents` (`View → Show Declined Events`).
    public static func filterEvents(
        _ events: [TaktGridEventItem],
        showDeclinedEvents: Bool
    ) -> [TaktGridEventItem] {
        if showDeclinedEvents { return events }
        return events.filter { !$0.isDeclined }
    }

    /// Extracts `Working Location` events for each day column so they render in the Day Header
    /// rather than consuming All-Day strip rows.
    public static func workingLocationsByDay(
        events: [TaktGridEventItem],
        days: [Date],
        calendar: Calendar
    ) -> [Int: TaktGridEventItem] {
        var result: [Int: TaktGridEventItem] = [:]
        for (idx, dayStart) in days.enumerated() {
            guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
            if let match = events.first(where: {
                $0.isWorkingLocation && $0.startDate < dayEnd && $0.endDate > dayStart
            }) {
                result[idx] = match
            }
        }
        return result
    }

    /// Computes header height: `34 pt` standard, `52 pt` when any visible day has a Working Location.
    public static func dayHeaderHeight(hasWorkingLocation: Bool) -> CGFloat {
        hasWorkingLocation ? TaktMetrics.dayHeaderWorkingLocationHeight : TaktMetrics.dayHeaderHeight
    }

    /// Computes timed event frames using Notion Calendar's hybrid overlap strategy:
    /// - 2 overlapping events with distinct start times: earlier spans full width, later indents ~24% left (`zIndex = 1`, cutout border).
    /// - 2 simultaneous starts or 3+ concurrent clusters: greedy interval coloring equal columns (`colWidth / N`, 2 pt gutter).
    public static func layoutDayEvents(
        _ events: [TaktGridEventItem],
        dayStart: Date,
        dayEnd: Date,
        dayIndex: Int,
        dayOriginX: CGFloat,
        dayWidth: CGFloat,
        hourHeight: CGFloat,
        minVisualMinutes: Int = 15,
        innerGutter: CGFloat = TaktMetrics.eventHorizontalInset,
        horizontalPadding: CGFloat = TaktMetrics.eventHorizontalInset * 2,
        minTileHeight: CGFloat = 18
    ) -> [TaktPlacedTimedEvent] {
        let dayDurationMinutes = max(1, Int(round(dayEnd.timeIntervalSince(dayStart) / 60.0)))

        var slices: [TimedSlice] = []
        slices.reserveCapacity(events.count)

        for event in events where !event.isAllDay && !event.isWorkingLocation {
            let clampedStart = max(event.startDate, dayStart)
            let clampedEnd = min(event.endDate, dayEnd)
            guard clampedStart < dayEnd else { continue }
            if event.endDate > event.startDate && clampedEnd <= clampedStart {
                continue
            }

            let startMin = max(0, min(dayDurationMinutes - 1, Int(floor(clampedStart.timeIntervalSince(dayStart) / 60.0))))
            let rawEndMin = Int(ceil(clampedEnd.timeIntervalSince(dayStart) / 60.0))
            let endMin = max(startMin, min(dayDurationMinutes, rawEndMin))
            let effectiveEnd = min(dayDurationMinutes, max(endMin, startMin + minVisualMinutes))

            slices.append(
                TimedSlice(
                    event: event,
                    startMinute: startMin,
                    endMinute: endMin,
                    effectiveEndMinute: effectiveEnd
                )
            )
        }

        guard !slices.isEmpty else { return [] }

        // Sort deterministically: start ascending, duration descending, id ascending.
        slices.sort { lhs, rhs in
            if lhs.startMinute != rhs.startMinute {
                return lhs.startMinute < rhs.startMinute
            }
            let lhsDur = lhs.effectiveEndMinute - lhs.startMinute
            let rhsDur = rhs.effectiveEndMinute - rhs.startMinute
            if lhsDur != rhsDur {
                return lhsDur > rhsDur
            }
            return lhs.event.id < rhs.event.id
        }

        // Partition into connected overlap clusters.
        var clusters: [[TimedSlice]] = []
        var currentCluster: [TimedSlice] = []
        var clusterMaxEnd = Int.min

        for slice in slices {
            if currentCluster.isEmpty || slice.startMinute < clusterMaxEnd {
                currentCluster.append(slice)
                clusterMaxEnd = max(clusterMaxEnd, slice.effectiveEndMinute)
            } else {
                clusters.append(currentCluster)
                currentCluster = [slice]
                clusterMaxEnd = slice.effectiveEndMinute
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        let usableWidth = max(1, dayWidth - horizontalPadding)
        let baseOriginX = dayOriginX + horizontalPadding / 2
        var result: [TaktPlacedTimedEvent] = []
        result.reserveCapacity(slices.count)

        for cluster in clusters {
            if cluster.count == 2 && cluster[0].startMinute != cluster[1].startMinute {
                // Hybrid Notion stagger for 2 overlapping events with distinct start times.
                let earlier = cluster[0]
                let later = cluster[1]

                let fullWidth = max(4, usableWidth)
                let earlierY = (CGFloat(earlier.startMinute) / 60.0) * hourHeight
                let earlierRawH = (CGFloat(max(1, earlier.endMinute - earlier.startMinute)) / 60.0) * hourHeight
                let earlierFrame = CGRect(
                    x: baseOriginX,
                    y: earlierY,
                    width: fullWidth,
                    height: max(minTileHeight, earlierRawH)
                )

                let indent = (usableWidth * TaktMetrics.eventOverlapIndentFraction).rounded()
                let laterY = (CGFloat(later.startMinute) / 60.0) * hourHeight
                let laterRawH = (CGFloat(max(1, later.endMinute - later.startMinute)) / 60.0) * hourHeight
                let laterFrame = CGRect(
                    x: baseOriginX + indent,
                    y: laterY,
                    width: max(12, fullWidth - indent),
                    height: max(minTileHeight, laterRawH)
                )

                result.append(
                    TaktPlacedTimedEvent(
                        event: earlier.event,
                        dayIndex: dayIndex,
                        startMinute: earlier.startMinute,
                        endMinute: earlier.endMinute,
                        columnIndex: 0,
                        totalColumns: 2,
                        zIndex: 0,
                        isStaggeredOverlay: false,
                        frame: earlierFrame
                    )
                )
                result.append(
                    TaktPlacedTimedEvent(
                        event: later.event,
                        dayIndex: dayIndex,
                        startMinute: later.startMinute,
                        endMinute: later.endMinute,
                        columnIndex: 1,
                        totalColumns: 2,
                        zIndex: 1,
                        isStaggeredOverlay: true,
                        frame: laterFrame
                    )
                )
            } else {
                // Single event, simultaneous 2-event start (50/50), or 3+ concurrent cluster (equal columns).
                var columnEnds: [Int] = []
                var assignedColumns: [Int] = []
                assignedColumns.reserveCapacity(cluster.count)

                for slice in cluster {
                    var chosenColumn: Int?
                    for col in 0..<columnEnds.count where columnEnds[col] <= slice.startMinute {
                        chosenColumn = col
                        columnEnds[col] = slice.effectiveEndMinute
                        break
                    }
                    if chosenColumn == nil {
                        chosenColumn = columnEnds.count
                        columnEnds.append(slice.effectiveEndMinute)
                    }
                    assignedColumns.append(chosenColumn!)
                }

                let totalColumns = max(1, columnEnds.count)
                let colWidth = usableWidth / CGFloat(totalColumns)

                for (idx, slice) in cluster.enumerated() {
                    let colIndex = assignedColumns[idx]
                    let x = baseOriginX + CGFloat(colIndex) * colWidth + (totalColumns > 1 ? innerGutter / 2 : 0)
                    let width = max(4, totalColumns > 1 ? colWidth - innerGutter : colWidth)
                    let y = (CGFloat(slice.startMinute) / 60.0) * hourHeight
                    let rawHeight = (CGFloat(max(1, slice.endMinute - slice.startMinute)) / 60.0) * hourHeight
                    let height = max(minTileHeight, rawHeight)

                    result.append(
                        TaktPlacedTimedEvent(
                            event: slice.event,
                            dayIndex: dayIndex,
                            startMinute: slice.startMinute,
                            endMinute: slice.endMinute,
                            columnIndex: colIndex,
                            totalColumns: totalColumns,
                            zIndex: colIndex,
                            isStaggeredOverlay: false,
                            frame: CGRect(x: x, y: y, width: width, height: height)
                        )
                    )
                }
            }
        }

        // Return in draw order (lower zIndex first).
        return result.sorted { lhs, rhs in
            if lhs.zIndex != rhs.zIndex { return lhs.zIndex < rhs.zIndex }
            if lhs.startMinute != rhs.startMinute { return lhs.startMinute < rhs.startMinute }
            return lhs.event.id < rhs.event.id
        }
    }

    /// Packs all-day / multi-day events into rows across `days`, excluding `workingLocation` items.
    public static func layoutAllDayEvents(
        _ events: [TaktGridEventItem],
        days: [Date],
        calendar: Calendar
    ) -> [TaktPlacedAllDayEvent] {
        guard !days.isEmpty else { return [] }
        let dayCount = days.count

        struct AllDaySlice {
            let event: TaktGridEventItem
            let startDay: Int
            let endDay: Int
        }

        var slices: [AllDaySlice] = []
        for event in events where event.isAllDay && !event.isWorkingLocation {
            var startIdx: Int?
            var endIdx = 0

            for (idx, dayStart) in days.enumerated() {
                guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
                if event.startDate < dayEnd && event.endDate > dayStart {
                    if startIdx == nil {
                        startIdx = idx
                    }
                    endIdx = idx + 1
                }
            }

            if let start = startIdx, endIdx > start {
                slices.append(AllDaySlice(event: event, startDay: max(0, start), endDay: min(dayCount, endIdx)))
            }
        }

        guard !slices.isEmpty else { return [] }

        slices.sort { lhs, rhs in
            if lhs.startDay != rhs.startDay { return lhs.startDay < rhs.startDay }
            let lhsSpan = lhs.endDay - lhs.startDay
            let rhsSpan = rhs.endDay - rhs.startDay
            if lhsSpan != rhsSpan { return lhsSpan > rhsSpan }
            return lhs.event.id < rhs.event.id
        }

        var rowEnds: [Int] = []
        var placed: [TaktPlacedAllDayEvent] = []
        placed.reserveCapacity(slices.count)

        for slice in slices {
            var chosenRow: Int?
            for row in 0..<rowEnds.count where rowEnds[row] <= slice.startDay {
                chosenRow = row
                rowEnds[row] = slice.endDay
                break
            }
            if chosenRow == nil {
                chosenRow = rowEnds.count
                rowEnds.append(slice.endDay)
            }
            placed.append(
                TaktPlacedAllDayEvent(
                    event: slice.event,
                    startDayIndex: slice.startDay,
                    endDayIndex: slice.endDay,
                    rowIndex: chosenRow!
                )
            )
        }

        return placed
    }

    /// Hit-tests placed events in reverse draw order so staggered overlays win pointer hits.
    public static func hitTest(
        at point: CGPoint,
        placedEvents: [TaktPlacedTimedEvent],
        edgeThreshold: CGFloat = 6.0
    ) -> (event: TaktPlacedTimedEvent, zone: EventHitZone)? {
        for placed in placedEvents.reversed() where placed.frame.contains(point) {
            let canResize = !placed.event.isReadOnly && placed.frame.height >= 16
            if canResize {
                if point.y - placed.frame.minY <= edgeThreshold {
                    return (placed, .topEdge)
                }
                if placed.frame.maxY - point.y <= edgeThreshold {
                    return (placed, .bottomEdge)
                }
            }
            return (placed, .interior)
        }
        return nil
    }
}

/// Shared 12h/24h time & date formatting helpers for Grid, Month, and Agenda views.
public enum TaktGridFormatting {
    private static func makeFormatter(format: String, timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    public static func hourLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        let fmt = makeFormatter(format: use24HourTime ? "HH:mm" : "h a", timeZone: timeZone)
        return fmt.string(from: date)
    }

    public static func timeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        let fmt = makeFormatter(format: use24HourTime ? "HH:mm" : "h:mm a", timeZone: timeZone)
        return fmt.string(from: date)
    }

    public static func compactStartTime(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        let fmt = makeFormatter(format: use24HourTime ? "HH:mm" : "h:mma", timeZone: timeZone)
        return fmt.string(from: date).lowercased()
    }

    public static func nowBadgeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        let fmt = makeFormatter(format: use24HourTime ? "HH:mm" : "h:mm", timeZone: timeZone)
        return fmt.string(from: date)
    }

    public static func timeRange(start: Date, end: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        "\(timeLabel(date: start, use24HourTime: use24HourTime, timeZone: timeZone)) – " +
            "\(timeLabel(date: end, use24HourTime: use24HourTime, timeZone: timeZone))"
    }

    public static func timezoneAcronym(for timeZone: TimeZone, at date: Date = Date()) -> String {
        (timeZone.abbreviation(for: date) ?? "LOC").uppercased()
    }

    public static func isWeekend(_ date: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: date)
        return weekday == 1 || weekday == 7
    }
}
