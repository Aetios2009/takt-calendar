import AppKit
import CalendarCore
import SwiftUI

/// Callbacks emitted by `TimeGridView` in response to direct manipulation, panning, and header clicks.
@MainActor
public struct TimeGridCallbacks {
    public var onSelectEvent: ((TimeGridEvent?) -> Void)?
    public var onSelectTaktEvent: ((TaktGridEventItem?) -> Void)?
    public var onCreateEvent: ((Date, Date) -> Void)?
    public var onMoveEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onMoveTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)?
    public var onResizeEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onResizeTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)?
    public var onDuplicateEvent: ((TimeGridEvent, Date, Date) -> Void)?
    public var onDuplicateTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)?
    public var onCopyAvailability: ((String, Date, Date) -> Void)?
    public var onPanAnchorChanged: ((Date) -> Void)?
    public var onSelectDate: ((Date) -> Void)?
    public var onDrillDownDay: ((Date) -> Void)?
    public var onChangeDayCount: ((Int) -> Void)?
    public var onChangeSecondaryTimeZone: ((TimeZone?) -> Void)?

    public init(
        onSelectEvent: ((TimeGridEvent?) -> Void)? = nil,
        onSelectTaktEvent: ((TaktGridEventItem?) -> Void)? = nil,
        onCreateEvent: ((Date, Date) -> Void)? = nil,
        onMoveEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onMoveTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)? = nil,
        onResizeEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onResizeTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)? = nil,
        onDuplicateEvent: ((TimeGridEvent, Date, Date) -> Void)? = nil,
        onDuplicateTaktEvent: ((TaktGridEventItem, Date, Date) -> Void)? = nil,
        onCopyAvailability: ((String, Date, Date) -> Void)? = nil,
        onPanAnchorChanged: ((Date) -> Void)? = nil,
        onSelectDate: ((Date) -> Void)? = nil,
        onDrillDownDay: ((Date) -> Void)? = nil,
        onChangeDayCount: ((Int) -> Void)? = nil,
        onChangeSecondaryTimeZone: ((TimeZone?) -> Void)? = nil
    ) {
        self.onSelectEvent = onSelectEvent
        self.onSelectTaktEvent = onSelectTaktEvent
        self.onCreateEvent = onCreateEvent
        self.onMoveEvent = onMoveEvent
        self.onMoveTaktEvent = onMoveTaktEvent
        self.onResizeEvent = onResizeEvent
        self.onResizeTaktEvent = onResizeTaktEvent
        self.onDuplicateEvent = onDuplicateEvent
        self.onDuplicateTaktEvent = onDuplicateTaktEvent
        self.onCopyAvailability = onCopyAvailability
        self.onPanAnchorChanged = onPanAnchorChanged
        self.onSelectDate = onSelectDate
        self.onDrillDownDay = onDrillDownDay
        self.onChangeDayCount = onChangeDayCount
        self.onChangeSecondaryTimeZone = onChangeSecondaryTimeZone
    }
}

/// SwiftUI wrapper around the AppKit `TimeGridContainerView`.
/// Preserved for legacy callers; prefer `TaktTimeGridView(state:actionDelegate:)` for Stage 2 shell integration.
public struct TimeGridRepresentable: NSViewRepresentable {
    public let days: [Date]
    public let events: [TimeGridEvent]
    public let selectedEventID: String?
    public let density: TimeGridDensity
    public let primaryTimeZone: TimeZone
    public let secondaryTimeZone: TimeZone?
    public let isAvailabilityMode: Bool
    public let use24HourTime: Bool
    public let theme: TaktTheme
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
        theme: TaktTheme = .taktDark,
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
        self.theme = theme
        self.callbacks = callbacks
    }

    public func makeNSView(context: Context) -> TimeGridContainerView {
        let view = TimeGridContainerView()
        applyTo(view)
        return view
    }

    public func updateNSView(_ nsView: TimeGridContainerView, context: Context) {
        applyTo(nsView)
    }

    private func applyTo(_ view: TimeGridContainerView) {
        view.apply(
            days: days,
            events: events,
            selectedEventID: selectedEventID,
            density: density,
            primaryTimeZone: primaryTimeZone,
            secondaryTimeZone: secondaryTimeZone,
            isAvailabilityMode: isAvailabilityMode,
            use24HourTime: use24HourTime,
            theme: theme,
            callbacks: callbacks
        )
    }
}

extension NSColor {
    /// Parses `#RRGGBB` or `#RRGGBBAA` hex strings into `NSColor`, falling back to `TaktTheme.taktDark.eventPalette.blue`.
    static func fromHex(_ hex: String) -> NSColor {
        TaktColor(hex: hex, fallback: TaktTheme.taktDark.eventPalette.blue).nsColor
    }
}
