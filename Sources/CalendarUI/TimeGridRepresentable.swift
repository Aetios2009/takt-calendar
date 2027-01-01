import AppKit
import CalendarCore
import SwiftUI

/// Callbacks emitted by `TimeGridView` in response to direct manipulation.
@MainActor
public struct TimeGridCallbacks {
    public var onSelectEvent: ((TimeGridEvent?) -> Void)?
    public var onCreateEvent: ((Date, Date) -> Void)?
    public var onMoveEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onResizeEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onDuplicateEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onCopyAvailability: ((String, Date, Date) -> Void)?

    public init(
        onSelectEvent: ((TimeGridEvent?) -> Void)? = nil,
        onCreateEvent: ((Date, Date) -> Void)? = nil,
        onMoveEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onResizeEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onDuplicateEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onCopyAvailability: ((String, Date, Date) -> Void)? = nil
    ) {
        self.onSelectEvent = onSelectEvent
        self.onCreateEvent = onCreateEvent
        self.onMoveEvent = onMoveEvent
        self.onResizeEvent = onResizeEvent
        self.onDuplicateEvent = onDuplicateEvent
        self.onCopyAvailability = onCopyAvailability
    }
}

/// SwiftUI wrapper around the AppKit `TimeGridContainerView`.
public struct TimeGridRepresentable: NSViewRepresentable {
    public let days: [Date]
    public let events: [TimeGridEvent]
    public let selectedEventID: String?
    public let density: TimeGridDensity
    public let primaryTimeZone: TimeZone
    public let secondaryTimeZone: TimeZone?
    public let isAvailabilityMode: Bool
    public let use24HourTime: Bool
    public let callbacks: TimeGridCallbacks

    public init(
        days: [Date],
        events: [TimeGridEvent],
        selectedEventID: String? = nil,
        density: TimeGridDensity = .default,
        primaryTimeZone: TimeZone = .current,
        secondaryTimeZone: TimeZone? = nil,
        isAvailabilityMode: Bool = false,
        use24HourTime: Bool = false,
        callbacks: TimeGridCallbacks = TimeGridCallbacks()
    ) {
        self.days = days
        self.events = events
        self.selectedEventID = selectedEventID
        self.density = density
        self.primaryTimeZone = primaryTimeZone
        self.secondaryTimeZone = secondaryTimeZone
        self.isAvailabilityMode = isAvailabilityMode
        self.use24HourTime = use24HourTime
        self.callbacks = callbacks
    }

    public func makeNSView(context: Context) -> TimeGridContainerView {
        let view = TimeGridContainerView()
        view.apply(
            days: days,
            events: events,
            selectedEventID: selectedEventID,
            density: density,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            isAvailabilityMode: isAvailabilityMode,
            use24HourTime: use24HourTime,
            callbacks: callbacks
        )
        return view
    }

    public func updateNSView(_ nsView: TimeGridContainerView, context: Context) {
        nsView.apply(
            days: days,
            events: events,
            selectedEventID: selectedEventID,
            density: density,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            isAvailabilityMode: isAvailabilityMode,
            use24HourTime: use24HourTime,
            callbacks: callbacks
        )
    }
}

extension NSColor {
    /// Parses `#RRGGBB` or `#RRGGBBAA` hex strings into `NSColor`, falling back to system blue.
    static func fromHex(_ hex: String) -> NSColor {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6 || cleaned.count == 8, let value = UInt64(cleaned, radix: 16) else {
            return .systemBlue
        }
        if cleaned.count == 6 {
            let r = CGFloat((value >> 16) & 0xFF) / 255.0
            let g = CGFloat((value >> 8) & 0xFF) / 255.0
            let b = CGFloat(value & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
        } else {
            let r = CGFloat((value >> 24) & 0xFF) / 255.0
            let g = CGFloat((value >> 16) & 0xFF) / 255.0
            let b = CGFloat((value >> 8) & 0xFF) / 255.0
            let a = CGFloat(value & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: a)
        }
    }
}
