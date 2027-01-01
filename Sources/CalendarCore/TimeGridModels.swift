import CoreGraphics
import Foundation

/// Confirmation status of a calendar event.
public enum EventStatus: String, Codable, Sendable, Equatable {
    case confirmed
    case tentative
    case cancelled
}

/// Lightweight, immutable event representation consumed by the time-grid layout engine and canvas.
public struct TimeGridEvent: Identifiable, Equatable, Sendable {
    public let id: String
    public let calendarID: String
    public let title: String
    public let location: String?
    public let meetingURL: URL?
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let colorHex: String
    public let status: EventStatus
    public let isReadOnly: Bool

    public init(
        id: String,
        calendarID: String = "default",
        title: String,
        location: String? = nil,
        meetingURL: URL? = nil,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        colorHex: String = "#3B82F6",
        status: EventStatus = .confirmed,
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.calendarID = calendarID
        self.title = title
        self.location = location
        self.meetingURL = meetingURL
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.colorHex = colorHex
        self.status = status
        self.isReadOnly = isReadOnly
    }
}

/// Vertical density presets for the hourly time grid.
public enum TimeGridDensity: String, CaseIterable, Sendable {
    case compact
    case `default`
    case comfortable

    /// Points per hour for this density preset.
    public var hourHeight: CGFloat {
        switch self {
        case .compact: return 44
        case .default: return 60
        case .comfortable: return 80
        }
    }
}

/// Snap interval in minutes for drag-to-create, move, and resize.
public enum SnapGranularity: Int, Sendable {
    case fifteenMinutes = 15
    case fiveMinutes = 5
}

/// A timed event after overlap column-packing for a specific day column.
public struct PlacedTimedEvent: Equatable, Sendable {
    public let event: TimeGridEvent
    public let dayIndex: Int
    public let startMinute: Int
    public let endMinute: Int
    public let columnIndex: Int
    public let totalColumns: Int
    public let frame: CGRect

    public init(
        event: TimeGridEvent,
        dayIndex: Int,
        startMinute: Int,
        endMinute: Int,
        columnIndex: Int,
        totalColumns: Int,
        frame: CGRect
    ) {
        self.event = event
        self.dayIndex = dayIndex
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.columnIndex = columnIndex
        self.totalColumns = totalColumns
        self.frame = frame
    }
}

/// An all-day or multi-day event packed into a horizontal strip row.
public struct PlacedAllDayEvent: Equatable, Sendable {
    public let event: TimeGridEvent
    public let startDayIndex: Int
    public let endDayIndex: Int
    public let rowIndex: Int

    public init(
        event: TimeGridEvent,
        startDayIndex: Int,
        endDayIndex: Int,
        rowIndex: Int
    ) {
        self.event = event
        self.startDayIndex = startDayIndex
        self.endDayIndex = endDayIndex
        self.rowIndex = rowIndex
    }
}
