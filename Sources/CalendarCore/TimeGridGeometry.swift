import CoreGraphics
import Foundation

/// Sub-region of an event block hit by the pointer.
public enum EventHitZone: Equatable, Sendable {
    case interior
    case topEdge
    case bottomEdge
}

/// Result of an O(1) hit-test on the time grid canvas.
public enum TimeGridHitResult: Equatable, Sendable {
    case none
    case event(PlacedTimedEvent, zone: EventHitZone)
}

/// Pure coordinate-to-time and O(1) hit-testing math for `TimeGridView`.
public struct TimeGridGeometry: Sendable {
    public let days: [Date]
    public let calendar: Calendar
    public let dayColumnWidth: CGFloat
    public let hourHeight: CGFloat

    public init(
        days: [Date],
        calendar: Calendar,
        dayColumnWidth: CGFloat,
        hourHeight: CGFloat
    ) {
        self.days = days
        self.calendar = calendar
        self.dayColumnWidth = dayColumnWidth.isFinite ? max(1, dayColumnWidth) : 1
        self.hourHeight = hourHeight.isFinite ? max(1, hourHeight) : 1
    }

    /// Returns the clamped day column index for a horizontal canvas coordinate.
    public func dayIndex(forX x: CGFloat) -> Int {
        guard !days.isEmpty else { return 0 }
        guard x.isFinite else {
            return x == .infinity ? days.count - 1 : 0
        }
        let raw = floor(Double(x) / Double(dayColumnWidth))
        if raw <= 0 { return 0 }
        if raw >= Double(days.count - 1) { return days.count - 1 }
        return Int(raw)
    }

    /// DST-safe minute count for a specific day column (1440 normally, 1380/1500 on DST transitions).
    public func dayDurationMinutes(forDayIndex index: Int) -> Int {
        guard days.indices.contains(index) else { return 1440 }
        let dayStart = days[index]
        guard dayStart.timeIntervalSince1970.isFinite,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart),
              dayEnd.timeIntervalSince1970.isFinite else {
            return 1440
        }
        let rawMinutes = dayEnd.timeIntervalSince(dayStart) / 60.0
        guard rawMinutes.isFinite else { return 1440 }
        return max(60, Int(min(Double(Int.max / 4), max(0, round(rawMinutes)))))
    }

    /// Converts a vertical canvas coordinate into a snapped minute offset from start of day.
    public func minuteOffset(
        forY y: CGFloat,
        dayIndex: Int,
        snap: SnapGranularity
    ) -> Int {
        let maxMinutes = dayDurationMinutes(forDayIndex: dayIndex)
        guard y.isFinite else {
            return y == .infinity ? maxMinutes : 0
        }
        let rawMinutes = (Double(y) / Double(hourHeight)) * 60.0
        guard rawMinutes.isFinite else { return 0 }
        if rawMinutes <= 0 { return 0 }
        if rawMinutes >= Double(maxMinutes) { return maxMinutes }
        let step = Double(snap.rawValue)
        let snapped = Int(round(rawMinutes / step)) * snap.rawValue
        return max(0, min(maxMinutes, snapped))
    }

    /// Converts `(dayIndex, minuteOffset)` to an absolute `Date` in the configured calendar/timezone.
    public func date(forDayIndex dayIndex: Int, minuteOffset: Int) -> Date {
        guard days.indices.contains(dayIndex) else { return Date() }
        return calendar.date(byAdding: .minute, value: minuteOffset, to: days[dayIndex]) ?? days[dayIndex]
    }

    /// Returns the Y coordinate for `date` within `dayIndex`, or `nil` if out of bounds.
    public func yPosition(forDate date: Date, dayIndex: Int) -> CGFloat? {
        guard days.indices.contains(dayIndex), date.timeIntervalSince1970.isFinite else { return nil }
        let dayStart = days[dayIndex]
        guard dayStart.timeIntervalSince1970.isFinite,
              let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return nil }
        guard date >= dayStart && date <= dayEnd else { return nil }
        let minutes = date.timeIntervalSince(dayStart) / 60.0
        guard minutes.isFinite else { return nil }
        return CGFloat(minutes / 60.0) * hourHeight
    }

    /// Hit-tests placed events in O(1) day-bucket lookup (scanning reverse z-order within the single day).
    public func hitTestEvent(
        at point: CGPoint,
        placedEventsByDay: [[PlacedTimedEvent]],
        edgeThreshold: CGFloat = 6.0
    ) -> TimeGridHitResult {
        guard !days.isEmpty, point.x.isFinite, point.y.isFinite else { return .none }
        let safeThreshold = edgeThreshold.isFinite ? max(0, edgeThreshold) : 0
        let col = dayIndex(forX: point.x)
        guard placedEventsByDay.indices.contains(col) else { return .none }

        let dayEvents = placedEventsByDay[col]
        for placed in dayEvents.reversed() where placed.frame.contains(point) {
            let canResize = !placed.event.isReadOnly && placed.frame.height >= 16
            if canResize {
                if point.y - placed.frame.minY <= safeThreshold {
                    return .event(placed, zone: .topEdge)
                }
                if placed.frame.maxY - point.y <= safeThreshold {
                    return .event(placed, zone: .bottomEdge)
                }
            }
            return .event(placed, zone: .interior)
        }
        return .none
    }
}
