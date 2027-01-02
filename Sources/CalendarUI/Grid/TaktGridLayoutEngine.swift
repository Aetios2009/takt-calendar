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
        let nestedIndent = max(7, min(14, (usableWidth * 0.055).rounded()))

        struct PlacedRecord {
            let slice: TimedSlice
            let colIndex: Int
            let totalColumns: Int
            let zIndex: Int
            let depth: Int // 0 = base/column, 1 = nested stacked card, 2 = right floating overlay
            let isStaggeredOverlay: Bool
            let x: CGFloat
            let width: CGFloat
            let y: CGFloat
            let height: CGFloat
        }

        for cluster in clusters {
            if cluster.count == 1 {
                let only = cluster[0]
                let y = (CGFloat(only.startMinute) / 60.0) * hourHeight
                let h = visualHeightFor(only)
                result.append(
                    TaktPlacedTimedEvent(
                        event: only.event,
                        dayIndex: dayIndex,
                        startMinute: only.startMinute,
                        endMinute: only.endMinute,
                        columnIndex: 0,
                        totalColumns: 1,
                        zIndex: 0,
                        isStaggeredOverlay: false,
                        frame: CGRect(x: baseOriginX, y: y, width: max(4, usableWidth), height: h)
                    )
                )
                continue
            }

            if cluster.count == 2 && (cluster[1].startMinute - cluster[0].startMinute) >= effectiveStaggerMinutes {
                // Notion Calendar 2-event stagger: earlier spans full width, later indents ~5.5% left on top.
                let earlier = cluster[0]
                let later = cluster[1]

                let fullWidth = max(4, usableWidth)
                let earlierY = (CGFloat(earlier.startMinute) / 60.0) * hourHeight
                let laterY = (CGFloat(later.startMinute) / 60.0) * hourHeight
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
                        frame: CGRect(x: baseOriginX, y: earlierY, width: fullWidth, height: visualHeightFor(earlier))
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
                        frame: CGRect(
                            x: baseOriginX + nestedIndent,
                            y: laterY,
                            width: max(12, fullWidth - nestedIndent),
                            height: visualHeightFor(later)
                        )
                    )
                )
                continue
            }

            // Detect whether this cluster has a long background "anchor" event (Notion Calendar pattern):
            // e.g. Mon 14 `Excused (8:00–5:15)` hosting `Pause`, `Change: Deutsch`, `Informatik`, `AP Calc`, etc.,
            // OR Wed 16 `Sport (12:15–3:30)` hosting `Change: Mathematik` & `Break`,
            // OR Fri 18 `Change: Weihnacht (8:00–11:30)` hosting `Cancelled: Deutsch`.
            let anchor = cluster[0]
            let anchorChildren = cluster.dropFirst().filter {
                ($0.startMinute - anchor.startMinute) >= effectiveStaggerMinutes
                    && $0.startMinute < anchor.collisionEndMinute
            }
            let hasLongAnchor = !anchorChildren.isEmpty
                && (anchor.collisionEndMinute - anchor.startMinute) >= 90

            if hasLongAnchor {
                var records: [PlacedRecord] = []
                records.reserveCapacity(cluster.count)

                // Separate top-level concurrent events that start alongside the anchor (`delta < stagger`)
                let topConcurrent = cluster.filter { ($0.startMinute - anchor.startMinute) < effectiveStaggerMinutes }
                let topCols = max(1, topConcurrent.count)
                let topSlotWidth = usableWidth / CGFloat(topCols)

                for (colIdx, slice) in topConcurrent.enumerated() {
                    let y = (CGFloat(slice.startMinute) / 60.0) * hourHeight
                    let h = visualHeightFor(slice)
                    let x: CGFloat
                    let width: CGFloat
                    if colIdx == 0 {
                        x = baseOriginX
                        if topCols == 1 {
                            width = max(4, usableWidth)
                        } else if topCols == 2 {
                            // Anchor behind a single concurrent peer peeks wider beneath it (~70% width).
                            width = max(12, (usableWidth * 0.72).rounded())
                        } else {
                            width = max(12, (usableWidth * 0.68).rounded())
                        }
                    } else {
                        let rawX = baseOriginX + CGFloat(colIdx) * topSlotWidth
                        x = rawX
                        let baseW = colIdx == topCols - 1
                            ? max(12, baseOriginX + usableWidth - rawX)
                            : max(12, min(baseOriginX + usableWidth - rawX, topSlotWidth * 1.18))
                        width = baseW
                    }
                    records.append(
                        PlacedRecord(
                            slice: slice,
                            colIndex: colIdx,
                            totalColumns: topCols,
                            zIndex: colIdx,
                            depth: 0,
                            isStaggeredOverlay: colIdx > 0,
                            x: x,
                            width: width,
                            y: y,
                            height: h
                        )
                    )
                }

                // Place every subsequent event (`delta >= stagger` from anchor) using Notion's nested-stacking rule:
                // - If it only overlaps `depth == 0` (the anchor), or `depth == 1` is free at its start:
                //   indent ~5.5% from left edge and span cleanly to `usableWidth` (`z = 1`).
                // - If `depth == 1` is already occupied by an earlier nested event at its start:
                //   float cleanly on the right third (`66.7% .. 100%`) at `z = 2` so both stay legible!
                let remaining = cluster.filter { ($0.startMinute - anchor.startMinute) >= effectiveStaggerMinutes }
                for slice in remaining {
                    let overlapping = records.filter { rec in
                        rec.slice.startMinute < slice.collisionEndMinute
                            && slice.startMinute < rec.slice.collisionEndMinute
                    }
                    let overlapsDepth1 = overlapping.contains { $0.depth == 1 }
                    let overlapsAnchorOnly = !overlapping.isEmpty && overlapping.allSatisfy { $0.depth == 0 && $0.colIndex == 0 }
                    let y = (CGFloat(slice.startMinute) / 60.0) * hourHeight
                    let h = visualHeightFor(slice)

                    if overlapsDepth1 {
                        // Right-side floating overlay (e.g. `Final Exam` 2:45–4:45 over `Informatik` & `AP Calculus`).
                        let floatX = baseOriginX + (usableWidth * 0.667).rounded()
                        let floatW = max(16, baseOriginX + usableWidth - floatX)
                        let maxZ = overlapping.map(\.zIndex).max() ?? 1
                        records.append(
                            PlacedRecord(
                                slice: slice,
                                colIndex: 2,
                                totalColumns: 3,
                                zIndex: maxZ + 1,
                                depth: 2,
                                isStaggeredOverlay: true,
                                x: floatX,
                                width: floatW,
                                y: y,
                                height: h
                            )
                        )
                    } else if overlapsAnchorOnly || overlapping.allSatisfy({ $0.depth != 1 }) {
                        // Check if a concurrent peer from `topConcurrent` (col > 0) overlaps this slice.
                        let overlappingRightPeer = overlapping.first { $0.depth == 0 && $0.colIndex > 0 }
                        if let peer = overlappingRightPeer,
                           (slice.startMinute - peer.slice.startMinute) < effectiveStaggerMinutes {
                            let peerW = max(12, peer.x - baseOriginX - innerGutter)
                            records.append(
                                PlacedRecord(
                                    slice: slice,
                                    colIndex: 0,
                                    totalColumns: 2,
                                    zIndex: 1,
                                    depth: 1,
                                    isStaggeredOverlay: true,
                                    x: baseOriginX + nestedIndent,
                                    width: max(12, peerW - nestedIndent),
                                    y: y,
                                    height: h
                                )
                            )
                        } else {
                            // Standard Notion nested child: crisp 5.5% left indent, full width to right edge!
                            records.append(
                                PlacedRecord(
                                    slice: slice,
                                    colIndex: 1,
                                    totalColumns: 2,
                                    zIndex: 1,
                                    depth: 1,
                                    isStaggeredOverlay: true,
                                    x: baseOriginX + nestedIndent,
                                    width: max(12, usableWidth - nestedIndent),
                                    y: y,
                                    height: h
                                )
                            )
                        }
                    }
                }

                for rec in records {
                    result.append(
                        TaktPlacedTimedEvent(
                            event: rec.slice.event,
                            dayIndex: dayIndex,
                            startMinute: rec.slice.startMinute,
                            endMinute: rec.slice.endMinute,
                            columnIndex: rec.colIndex,
                            totalColumns: rec.totalColumns,
                            zIndex: rec.zIndex,
                            isStaggeredOverlay: rec.isStaggeredOverlay,
                            frame: CGRect(x: rec.x, y: rec.y, width: rec.width, height: rec.height)
                        )
                    )
                }
                continue
            }

            // General concurrent cluster (e.g., 2 simultaneous starts, Wed `Chamber|Chess|Mittag`,
            // Tue `U.S. History|vs. Summit|Geschichte`, Fri `Debate|Mittag|Join|Jazz|Drafts Tylar`):
            // Greedy interval coloring with Notion-style cascading overhang width & cutout borders.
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

                let x = baseOriginX + CGFloat(colIndex) * colWidth
                let maxRemainingWidth = max(4, baseOriginX + usableWidth - x)
                let baseSlotSpanWidth = CGFloat(colSpan) * colWidth
                let isLastCol = (colIndex + colSpan) >= totalColumns
                let adjustedX: CGFloat
                let width: CGFloat
                if totalColumns >= 3 && !isLastCol {
                    // Cascading overhang: widen card slightly underneath its right neighbor so titles remain readable!
                    adjustedX = x
                    let overhang = totalColumns >= 4 ? colWidth * 0.45 : colWidth * 0.20
                    width = max(4, min(maxRemainingWidth, baseSlotSpanWidth + overhang))
                } else if totalColumns > 1 {
                    let leadGap = colIndex > 0 ? innerGutter / 2 : 0
                    let trailGap = isLastCol ? 0 : innerGutter / 2
                    adjustedX = x + leadGap
                    width = max(4, min(baseOriginX + usableWidth - adjustedX, baseSlotSpanWidth - leadGap - trailGap))
                } else {
                    adjustedX = x
                    width = max(4, maxRemainingWidth)
                }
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
                        isStaggeredOverlay: colIndex > 0,
                        frame: CGRect(x: adjustedX, y: y, width: width, height: height)
                    )
                )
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
            if lhs.event.title != rhs.event.title { return lhs.event.title < rhs.event.title }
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
