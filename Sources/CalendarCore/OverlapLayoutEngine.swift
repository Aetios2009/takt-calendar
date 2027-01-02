import CoreGraphics
import Foundation

/// Deterministic overlap column-packing engine for timed events and row-packing engine for all-day spans.
public enum OverlapLayoutEngine {
    private struct TimedSlice {
        let event: TimeGridEvent
        let startMinute: Int
        let endMinute: Int
        let effectiveEndMinute: Int
    }

    /// Computes non-overlapping frames for all timed events intersecting `[dayStart, dayEnd)`.
    public static func layoutDayEvents(
        _ events: [TimeGridEvent],
        dayStart: Date,
        dayEnd: Date,
        dayIndex: Int,
        dayOriginX: CGFloat,
        dayWidth: CGFloat,
        hourHeight: CGFloat,
        minVisualMinutes: Int = 15,
        innerGutter: CGFloat = 2,
        horizontalPadding: CGFloat = 4,
        minTileHeight: CGFloat = 18
    ) -> [PlacedTimedEvent] {
        guard dayStart.timeIntervalSince1970.isFinite,
              dayEnd.timeIntervalSince1970.isFinite else {
            return []
        }
        let rawDayMinutes = dayEnd.timeIntervalSince(dayStart) / 60.0
        guard rawDayMinutes.isFinite else { return [] }
        let dayDurationMinutes = max(1, Int(min(Double(Int.max / 4), max(0, round(rawDayMinutes)))))
        let safeMinVisualMinutes = max(0, minVisualMinutes)

        var slices: [TimedSlice] = []
        slices.reserveCapacity(events.count)

        for event in events where !event.isAllDay {
            guard event.startDate.timeIntervalSince1970.isFinite,
                  event.endDate.timeIntervalSince1970.isFinite else {
                continue
            }
            let clampedStart = max(event.startDate, dayStart)
            let clampedEnd = min(event.endDate, dayEnd)
            guard clampedStart < dayEnd else { continue }
            // Allow zero-duration events starting inside the day, otherwise require positive overlap.
            if event.endDate > event.startDate && clampedEnd <= clampedStart {
                continue
            }

            let rawStartMinutes = clampedStart.timeIntervalSince(dayStart) / 60.0
            let rawEndMinutes = clampedEnd.timeIntervalSince(dayStart) / 60.0
            guard rawStartMinutes.isFinite, rawEndMinutes.isFinite else { continue }
            let clampedRawStart = min(Double(dayDurationMinutes - 1), max(0, floor(rawStartMinutes)))
            let startMin = Int(clampedRawStart)
            let clampedRawEnd = min(Double(dayDurationMinutes), max(Double(startMin), ceil(rawEndMinutes)))
            let endMin = Int(clampedRawEnd)
            let effectiveEnd = min(dayDurationMinutes, max(endMin, startMin + safeMinVisualMinutes))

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

        // 1. Sort by start ascending, duration descending, id ascending for full determinism.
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

        // 2. Partition into connected overlap clusters.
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

        // 3. Greedy interval coloring per cluster + frame computation.
        var result: [PlacedTimedEvent] = []
        result.reserveCapacity(slices.count)

        let safeDayOriginX = dayOriginX.isFinite ? dayOriginX : 0
        let safeDayWidth = dayWidth.isFinite ? max(1, dayWidth) : 1
        let safeHourHeight = hourHeight.isFinite ? max(0, hourHeight) : 0
        let safeInnerGutter = innerGutter.isFinite ? max(0, innerGutter) : 0
        let safeHorizontalPadding = horizontalPadding.isFinite ? max(0, horizontalPadding) : 0
        let safeMinTileHeight = minTileHeight.isFinite ? max(0, minTileHeight) : 0

        let usableWidth = max(1, safeDayWidth - safeHorizontalPadding)
        let baseOriginX = safeDayOriginX + safeHorizontalPadding / 2

        for cluster in clusters {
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
                let finalColumn: Int
                if let existing = chosenColumn {
                    finalColumn = existing
                } else {
                    finalColumn = columnEnds.count
                    columnEnds.append(slice.effectiveEndMinute)
                }
                assignedColumns.append(finalColumn)
            }

            let totalColumns = max(1, columnEnds.count)
            let colWidth = usableWidth / CGFloat(totalColumns)

            for (idx, slice) in cluster.enumerated() {
                let colIndex = assignedColumns[idx]
                let x = baseOriginX + CGFloat(colIndex) * colWidth + safeInnerGutter / 2
                let width = max(4, colWidth - safeInnerGutter)
                let y = (CGFloat(slice.startMinute) / 60.0) * safeHourHeight
                let rawHeight = (CGFloat(max(1, slice.endMinute - slice.startMinute)) / 60.0) * safeHourHeight
                let height = max(safeMinTileHeight, rawHeight)

                result.append(
                    PlacedTimedEvent(
                        event: slice.event,
                        dayIndex: dayIndex,
                        startMinute: slice.startMinute,
                        endMinute: slice.endMinute,
                        columnIndex: colIndex,
                        totalColumns: totalColumns,
                        frame: CGRect(x: x, y: y, width: width, height: height)
                    )
                )
            }
        }

        return result
    }

    /// Packs all-day or multi-day events into horizontal rows across `days`.
    public static func layoutAllDayEvents(
        _ events: [TimeGridEvent],
        days: [Date],
        calendar: Calendar
    ) -> [PlacedAllDayEvent] {
        guard !days.isEmpty else { return [] }
        let dayCount = days.count

        struct AllDaySlice {
            let event: TimeGridEvent
            let startDay: Int
            let endDay: Int // exclusive
        }

        var slices: [AllDaySlice] = []
        for event in events where event.isAllDay {
            guard event.startDate.timeIntervalSince1970.isFinite,
                  event.endDate.timeIntervalSince1970.isFinite,
                  event.endDate > event.startDate else {
                continue
            }
            var startIdx: Int?
            var endIdx = 0

            for (idx, dayStart) in days.enumerated() {
                guard dayStart.timeIntervalSince1970.isFinite,
                      let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { continue }
                if event.startDate < dayEnd && event.endDate > dayStart {
                    if startIdx == nil {
                        startIdx = idx
                    }
                    endIdx = idx + 1
                }
            }

            if let start = startIdx, endIdx > start {
                slices.append(
                    AllDaySlice(
                        event: event,
                        startDay: max(0, start),
                        endDay: min(dayCount, endIdx)
                    )
                )
            }
        }

        guard !slices.isEmpty else { return [] }

        slices.sort { lhs, rhs in
            if lhs.startDay != rhs.startDay {
                return lhs.startDay < rhs.startDay
            }
            let lhsSpan = lhs.endDay - lhs.startDay
            let rhsSpan = rhs.endDay - rhs.startDay
            if lhsSpan != rhsSpan {
                return lhsSpan > rhsSpan
            }
            return lhs.event.id < rhs.event.id
        }

        var rowEnds: [Int] = []
        var placed: [PlacedAllDayEvent] = []
        placed.reserveCapacity(slices.count)

        for slice in slices {
            var chosenRow: Int?
            for row in 0..<rowEnds.count where rowEnds[row] <= slice.startDay {
                chosenRow = row
                rowEnds[row] = slice.endDay
                break
            }
            let finalRow: Int
            if let existing = chosenRow {
                finalRow = existing
            } else {
                finalRow = rowEnds.count
                rowEnds.append(slice.endDay)
            }
            placed.append(
                PlacedAllDayEvent(
                    event: slice.event,
                    startDayIndex: slice.startDay,
                    endDayIndex: slice.endDay,
                    rowIndex: finalRow
                )
            )
        }

        return placed
    }
}
