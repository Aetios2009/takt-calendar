import CalendarCore
import CoreGraphics
import Foundation

/// Pure layout and formatting engine for the AppKit Time Grid (`VISUAL_SPEC.md` §7.1 & §8).
public enum TaktGridLayoutEngine {
    private struct TimedSlice {
        let event: TaktGridEventItem
        let startMinute: Int
        let endMinute: Int

        var collisionEndMinute: Int {
            max(startMinute + 1, endMinute)
        }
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
        for (idx, rawDay) in days.enumerated() {
            let dayStart = calendar.startOfDay(for: rawDay)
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

    /// Minimum start-time delta (in minutes) required before applying Notion-style 2-event stagger.
    /// Shorter deltas split 50/50 side-by-side so the earlier event's title remains legible.
    public static let minimumStaggerMinutes: Int = 15

    /// Minimum vertical clearance (in points) between staggered 2-event start edges so the
    /// earlier card's title stays readable above the cutout overlay.
    public static let minimumStaggerVerticalClearance: CGFloat = 22

    /// Returns the effective minimum start-time delta (in minutes) required before applying
    /// Notion-style 2-event stagger at `hourHeight`.
    public static func effectiveMinimumStaggerMinutes(forHourHeight hourHeight: CGFloat) -> Int {
        guard hourHeight > 0 else { return minimumStaggerMinutes }
        let minutesForClearance = Int(ceil((minimumStaggerVerticalClearance / hourHeight) * 60.0))
        return max(minimumStaggerMinutes, minutesForClearance)
    }

    /// Computes timed event frames using Notion Calendar's hybrid overlap strategy:
    /// - 2 overlapping events started >= `effectiveMinimumStaggerMinutes(forHourHeight:)` apart:
    ///   earlier spans full width, later indents ~24% left (`zIndex = 1`, cutout border).
    /// - 2 close/simultaneous starts (vertical clearance < `minimumStaggerVerticalClearance`)
    ///   or 3+ concurrent clusters: greedy interval coloring with rightward column-span expansion.
    public static func layoutDayEvents(
        _ events: [TaktGridEventItem],
        dayStart: Date,
        dayEnd: Date,
        dayIndex: Int,
        dayOriginX: CGFloat,
        dayWidth: CGFloat,
        hourHeight: CGFloat,
        minVisualMinutes: Int = 15,
        innerGutter: CGFloat = 1.5,
        horizontalPadding: CGFloat = 3.0,
        minTileHeight: CGFloat = 18,
        rightGutterFraction: CGFloat = 0.0
    ) -> [TaktPlacedTimedEvent] {
        let dayDurationMinutes = max(1, Int(round(dayEnd.timeIntervalSince(dayStart) / 60.0)))

        var slices: [TimedSlice] = []
        slices.reserveCapacity(events.count)

        for event in events where !event.isAllDay && !event.isWorkingLocation {
            let normalizedEnd = max(event.startDate, event.endDate)
            guard event.startDate < dayEnd else { continue }
            if normalizedEnd > event.startDate {
                guard normalizedEnd > dayStart else { continue }
            } else {
                // Zero-duration (or corrupted negative-duration normalized to zero):
                // render only on the day containing `startDate`.
                guard event.startDate >= dayStart else { continue }
            }

            let clampedStart = max(event.startDate, dayStart)
            let clampedEnd = min(normalizedEnd, dayEnd)

            let startMin = max(0, min(dayDurationMinutes - 1, Int(floor(clampedStart.timeIntervalSince(dayStart) / 60.0))))
            let rawEndMin = Int(ceil(clampedEnd.timeIntervalSince(dayStart) / 60.0))
            let endMin = max(startMin, min(dayDurationMinutes, rawEndMin))

            slices.append(
                TimedSlice(
                    event: event,
                    startMinute: startMin,
                    endMinute: endMin
                )
            )
        }

        guard !slices.isEmpty else { return [] }

        // Sort deterministically: start ascending, true duration descending, id ascending.
        slices.sort { lhs, rhs in
            if lhs.startMinute != rhs.startMinute {
                return lhs.startMinute < rhs.startMinute
            }
            let lhsDur = lhs.collisionEndMinute - lhs.startMinute
            let rhsDur = rhs.collisionEndMinute - rhs.startMinute
            if lhsDur != rhsDur {
                return lhsDur > rhsDur
            }
            return lhs.event.id < rhs.event.id
        }

        // Sorted start minutes for O(log n) visual-height capping against the next event.
        let sortedStartMinutes = slices.map(\.startMinute)
        let floorTileHeight = min(minTileHeight, 12)
        let visualHeightFor: (TimedSlice) -> CGFloat = { slice in
            let rawH = (CGFloat(max(1, slice.endMinute - slice.startMinute)) / 60.0) * hourHeight
            let desiredH = max(floorTileHeight, rawH)
            let targetStart = slice.collisionEndMinute
            var lo = 0
            var hi = sortedStartMinutes.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if sortedStartMinutes[mid] < targetStart {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            guard lo < sortedStartMinutes.count else { return desiredH }
            let nextStart = sortedStartMinutes[lo]
            let maxH = (CGFloat(max(1, nextStart - slice.startMinute)) / 60.0) * hourHeight
            return min(desiredH, max(rawH, maxH))
        }

        // Partition into connected overlap clusters using true event end times.
        var clusters: [[TimedSlice]] = []
        var currentCluster: [TimedSlice] = []
        var clusterMaxEnd = Int.min

        for slice in slices {
            if currentCluster.isEmpty || slice.startMinute < clusterMaxEnd {
                currentCluster.append(slice)
                clusterMaxEnd = max(clusterMaxEnd, slice.collisionEndMinute)
            } else {
                clusters.append(currentCluster)
                currentCluster = [slice]
                clusterMaxEnd = slice.collisionEndMinute
            }
        }
        if !currentCluster.isEmpty {
            clusters.append(currentCluster)
        }

        let clampedRightGutter = rightGutterFraction.isFinite ? min(max(rightGutterFraction, 0), 0.25) : 0
        let usableWidth = max(1, dayWidth * (1 - clampedRightGutter) - horizontalPadding)
        let baseOriginX = dayOriginX + horizontalPadding / 2
        var result: [TaktPlacedTimedEvent] = []
        result.reserveCapacity(slices.count)

        let effectiveStaggerMinutes = effectiveMinimumStaggerMinutes(forHourHeight: hourHeight)

        for cluster in clusters {
            if cluster.count == 2 && (cluster[1].startMinute - cluster[0].startMinute) >= effectiveStaggerMinutes {
                // Hybrid Notion stagger for 2 overlapping events with sufficient vertical clearance.
                let earlier = cluster[0]
                let later = cluster[1]

                let fullWidth = max(4, usableWidth)
                let earlierY = (CGFloat(earlier.startMinute) / 60.0) * hourHeight
                let earlierFrame = CGRect(
                    x: baseOriginX,
                    y: earlierY,
                    width: fullWidth,
                    height: visualHeightFor(earlier)
                )

                let indent = (usableWidth * TaktMetrics.eventOverlapIndentFraction).rounded()
                let laterY = (CGFloat(later.startMinute) / 60.0) * hourHeight
                let laterFrame = CGRect(
                    x: baseOriginX + indent,
                    y: laterY,
                    width: max(12, fullWidth - indent),
                    height: visualHeightFor(later)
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
                // Single event, close 2-event start (< minimumStaggerMinutes -> 50/50), or 3+ concurrent cluster.
                var columnEnds: [Int] = []
                var assignedColumns: [Int] = []
                var slicesByColumn: [[TimedSlice]] = []
                assignedColumns.reserveCapacity(cluster.count)

                for slice in cluster {
                    var chosenColumn: Int?
                    for col in 0..<columnEnds.count where columnEnds[col] <= slice.startMinute {
                        chosenColumn = col
                        columnEnds[col] = slice.collisionEndMinute
                        slicesByColumn[col].append(slice)
                        break
                    }
                    let resolvedColumn: Int
                    if let existingColumn = chosenColumn {
                        resolvedColumn = existingColumn
                    } else {
                        resolvedColumn = columnEnds.count
                        columnEnds.append(slice.collisionEndMinute)
                        slicesByColumn.append([slice])
                    }
                    assignedColumns.append(resolvedColumn)
                }

                let totalColumns = max(1, columnEnds.count)
                let colWidth = usableWidth / CGFloat(totalColumns)

                for (idx, slice) in cluster.enumerated() {
                    let colIndex = assignedColumns[idx]
                    // Rightward column-span expansion (`swift-agenda-grid-kit` pattern):
                    // widen into contiguous free columns to the right while guaranteeing zero overlap.
                    var colSpan = 1
                    while colIndex + colSpan < totalColumns {
                        let nextCol = colIndex + colSpan
                        let collides = slicesByColumn[nextCol].contains { other in
                            slice.startMinute < other.collisionEndMinute
                                && other.startMinute < slice.collisionEndMinute
                        }
                        if collides { break }
                        colSpan += 1
                    }
                    if colSpan > 1 {
                        for targetCol in (colIndex + 1)..<(colIndex + colSpan) {
                            slicesByColumn[targetCol].append(slice)
                        }
                    }

                    let x = baseOriginX + CGFloat(colIndex) * colWidth + (totalColumns > 1 ? innerGutter / 2 : 0)
                    let width = max(4, totalColumns > 1 ? CGFloat(colSpan) * colWidth - innerGutter : colWidth)
                    let y = (CGFloat(slice.startMinute) / 60.0) * hourHeight
                    let height = visualHeightFor(slice)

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
            guard event.endDate > event.startDate else { continue }
            var startIdx: Int?
            var endIdx = 0

            for (idx, rawDay) in days.enumerated() {
                let dayStart = calendar.startOfDay(for: rawDay)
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
            let resolvedRow: Int
            if let existingRow = chosenRow {
                resolvedRow = existingRow
            } else {
                resolvedRow = rowEnds.count
                rowEnds.append(slice.endDay)
            }
            placed.append(
                TaktPlacedAllDayEvent(
                    event: slice.event,
                    startDayIndex: slice.startDay,
                    endDayIndex: slice.endDay,
                    rowIndex: resolvedRow
                )
            )
        }

        return placed
    }

    /// Hit-tests placed events choosing the visually topmost (`zIndex`) card containing `point`.
    /// On equal `zIndex`, the later entry in `placedEvents` wins (matching draw order).
    /// Edge resize thresholds are clamped to 25% of card height so compact 15-min cards keep
    /// at least half their height draggable as `.interior`.
    public static func hitTest(
        at point: CGPoint,
        placedEvents: [TaktPlacedTimedEvent],
        edgeThreshold: CGFloat = 6.0
    ) -> (event: TaktPlacedTimedEvent, zone: EventHitZone)? {
        var best: TaktPlacedTimedEvent?
        for placed in placedEvents where placed.frame.contains(point) {
            if let current = best {
                if placed.zIndex >= current.zIndex {
                    best = placed
                }
            } else {
                best = placed
            }
        }
        guard let winner = best else { return nil }

        let effectiveThreshold = min(edgeThreshold, winner.frame.height * 0.25)
        let canResize = !winner.event.isReadOnly && winner.frame.height >= 16 && effectiveThreshold >= 2.0
        if canResize {
            if point.y - winner.frame.minY <= effectiveThreshold {
                return (winner, .topEdge)
            }
            if winner.frame.maxY - point.y <= effectiveThreshold {
                return (winner, .bottomEdge)
            }
        }
        return (winner, .interior)
    }
}

/// Shared 12h/24h time & date formatting helpers for Grid, Month, and Agenda views.
/// Caches `DateFormatter` instances per `(format, timeZoneID, localeID)` in a thread-safe bounded cache.
public enum TaktGridFormatting {
    private struct FormatterKey: Hashable, Sendable {
        let format: String
        let timeZoneID: String
        let localeID: String
    }

    private final class FormatterCache: @unchecked Sendable {
        private let lock = NSLock()
        private var cache: [FormatterKey: DateFormatter] = [:]
        private let maxEntries = 64

        func string(from date: Date, format: String, timeZone: TimeZone, locale: Locale) -> String {
            let key = FormatterKey(format: format, timeZoneID: timeZone.identifier, localeID: locale.identifier)
            lock.lock()
            defer { lock.unlock() }
            if let existing = cache[key] {
                return existing.string(from: date)
            }
            if cache.count >= maxEntries {
                cache.removeAll(keepingCapacity: true)
            }
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.timeZone = timeZone
            formatter.dateFormat = format
            cache[key] = formatter
            return formatter.string(from: date)
        }
    }

    private static let formatterCache = FormatterCache()

    public static func formattedDate(
        _ date: Date,
        format: String,
        timeZone: TimeZone = .current,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        formatterCache.string(from: date, format: format, timeZone: timeZone, locale: locale)
    }

    public static func hourLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        formattedDate(date, format: use24HourTime ? "HH:mm" : "h a", timeZone: timeZone)
    }

    public static func timeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        formattedDate(date, format: use24HourTime ? "HH:mm" : "h:mm a", timeZone: timeZone)
    }

    public static func compactStartTime(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        formattedDate(date, format: use24HourTime ? "HH:mm" : "h:mma", timeZone: timeZone).lowercased()
    }

    public static func nowBadgeLabel(date: Date, use24HourTime: Bool, timeZone: TimeZone = .current) -> String {
        formattedDate(date, format: use24HourTime ? "HH:mm" : "h:mm", timeZone: timeZone)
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
