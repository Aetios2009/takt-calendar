import AppKit
import CalendarCore
import Foundation

/// Rich UI-layer event representation bridging `CalendarCore.EventOccurrence` into the
/// AppKit time grid, Month view, Agenda view, and native right-click context menus.
public struct TaktGridEventItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let masterEventID: UUID
    public let calendarID: UUID
    public let calendarTitle: String
    public let title: String
    public let location: String?
    public let meetingURL: URL?
    public let htmlLink: URL?
    public let notes: String?
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let color: TaktColor
    public let calendarColor: TaktColor
    public let hasEventColorOverride: Bool
    public let colorID: String?
    public let status: EventStatus
    public let eventType: EventType
    public let visibility: EventVisibility
    public let responseStatus: AttendeeResponseStatus?
    public let isReadOnly: Bool
    public let isRecurring: Bool
    public let isSelfAttendee: Bool
    public let isOrganizer: Bool
    public let isWritableGoogleEvent: Bool

    public init(
        id: String,
        masterEventID: UUID = UUID(),
        calendarID: UUID = UUID(),
        calendarTitle: String = "",
        title: String,
        location: String? = nil,
        meetingURL: URL? = nil,
        htmlLink: URL? = nil,
        notes: String? = nil,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        color: TaktColor = TaktTheme.taktDark.eventPalette.blue,
        calendarColor: TaktColor? = nil,
        hasEventColorOverride: Bool = false,
        colorID: String? = nil,
        status: EventStatus = .confirmed,
        eventType: EventType = .default,
        visibility: EventVisibility = .default,
        responseStatus: AttendeeResponseStatus? = nil,
        isReadOnly: Bool = false,
        isRecurring: Bool = false,
        isSelfAttendee: Bool = false,
        isOrganizer: Bool = true,
        isWritableGoogleEvent: Bool = false
    ) {
        self.id = id
        self.masterEventID = masterEventID
        self.calendarID = calendarID
        self.calendarTitle = calendarTitle
        self.title = title
        self.location = location
        self.meetingURL = meetingURL
        self.htmlLink = htmlLink
        self.notes = notes
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.color = color
        self.calendarColor = calendarColor ?? color
        self.hasEventColorOverride = hasEventColorOverride
        self.colorID = colorID
        self.status = status
        self.eventType = eventType
        self.visibility = visibility
        self.responseStatus = responseStatus
        self.isReadOnly = isReadOnly
        self.isRecurring = isRecurring
        self.isSelfAttendee = isSelfAttendee
        self.isOrganizer = isOrganizer
        self.isWritableGoogleEvent = isWritableGoogleEvent
    }

    public var isDeclined: Bool {
        responseStatus == .declined || status == .cancelled
    }

    public var isTentative: Bool {
        guard !isDeclined && eventType != .outOfOffice else { return false }
        return status == .tentative || responseStatus == .tentative || responseStatus == .needsAction
    }

    public var isFocusTime: Bool {
        eventType == .focusTime
    }

    public var isOutOfOffice: Bool {
        eventType == .outOfOffice
    }

    public var isWorkingLocation: Bool {
        eventType == .workingLocation
    }

    public var isPrivate: Bool {
        visibility == .private
    }

    public var durationMinutes: Int {
        max(0, Int(round(endDate.timeIntervalSince(startDate) / 60.0)))
    }

    /// Lightweight `CalendarCore.TimeGridEvent` projection for compatibility with existing APIs.
    public var asTimeGridEvent: TimeGridEvent {
        TimeGridEvent(
            id: id,
            calendarID: calendarID.uuidString,
            title: title,
            location: location,
            meetingURL: meetingURL,
            startDate: startDate,
            endDate: endDate,
            isAllDay: isAllDay,
            colorHex: color.hexString,
            status: status,
            isReadOnly: isReadOnly
        )
    }

    /// Determines the SF Symbol icon name for a `workingLocation` pill in the day header.
    public var workingLocationSymbolName: String {
        let lower = (title + " " + (location ?? "")).lowercased()
        if lower.contains("home") {
            return "house.fill"
        }
        if lower.contains("office") || lower.contains("hq") || lower.contains("building") {
            return "building.2.fill"
        }
        return "mappin"
    }

    /// Builds a `TaktGridEventItem` from a domain `EventOccurrence` and `CalendarAppState`.
    @MainActor
    public static func from(
        occurrence: EventOccurrence,
        state: CalendarAppState,
        attendeesByEventID: [UUID: [EventAttendee]] = [:]
    ) -> TaktGridEventItem {
        let event = occurrence.masterEvent
        let calendar = state.calendar(forID: event.calendarID)
        let account = calendar.flatMap { cal in
            state.accounts.first { $0.id == cal.accountID }
        }
        let selfAttendee = attendeesByEventID[event.id]?.first(where: \.isSelf)
        let isReadOnly = calendar?.isReadOnly ?? false || (calendar?.accessRole.isReadOnly ?? false)
        let isWritableGoogle = account?.provider == .google && !isReadOnly

        let detectedMeetingURL = event.meetingURL ?? MeetingLinkExtractor.extractURL(
            location: event.location,
            notes: event.notes
        )
        let eventColor = state.color(for: event)
        let hasOverride = !(event.colorID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        return TaktGridEventItem(
            id: occurrence.id,
            masterEventID: event.id,
            calendarID: event.calendarID,
            calendarTitle: calendar?.title ?? "",
            title: event.title.isEmpty ? "(No title)" : event.title,
            location: event.location,
            meetingURL: detectedMeetingURL,
            htmlLink: nil,
            notes: event.notes,
            startDate: occurrence.occurrenceStart,
            endDate: occurrence.occurrenceEnd,
            isAllDay: event.isAllDay,
            color: eventColor,
            calendarColor: calendar.map { state.color(for: $0) } ?? eventColor,
            hasEventColorOverride: hasOverride,
            colorID: event.colorID,
            status: event.status,
            eventType: event.eventType,
            visibility: event.visibility,
            responseStatus: selfAttendee?.responseStatus,
            isReadOnly: isReadOnly,
            isRecurring: event.rrule != nil || event.recurringMasterID != nil,
            isSelfAttendee: selfAttendee != nil,
            isOrganizer: event.isOrganizer,
            isWritableGoogleEvent: isWritableGoogle
        )
    }

    /// Wraps a legacy `CalendarCore.TimeGridEvent` when used via `TimeGridRepresentable`.
    public static func from(legacy event: TimeGridEvent) -> TaktGridEventItem {
        TaktGridEventItem(
            id: event.id,
            masterEventID: UUID(uuidString: event.id) ?? UUID(),
            calendarID: UUID(uuidString: event.calendarID) ?? UUID(),
            calendarTitle: "",
            title: event.title,
            location: event.location,
            meetingURL: event.meetingURL,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            color: TaktColor(hex: event.colorHex, fallback: TaktTheme.taktDark.eventPalette.blue),
            status: event.status,
            eventType: .default,
            visibility: .default,
            isReadOnly: event.isReadOnly
        )
    }
}

/// Event card visual presentation flags derived from duration, width, and event type
/// (`VISUAL_SPEC.md` §8.1 & §8.3).
public struct TaktEventCardPresentation: Equatable, Sendable {
    public let isCompact: Bool
    public let showVideoBadge: Bool
    public let showPrivateBadge: Bool
    public let showRecurringBadge: Bool
    public let showFocusGlyph: Bool
    public let showOutOfOfficeGlyph: Bool
    public let useDashedBorder: Bool
    public let useHatching: Bool
    public let useTentativeStripes: Bool
    public let useStrikethrough: Bool
    public let cardOpacity: Double

    public static func compute(
        for event: TaktGridEventItem,
        durationMinutes: Int,
        cardWidth: CGFloat,
        isPast: Bool
    ) -> TaktEventCardPresentation {
        let isCompactDuration = durationMinutes <= 30
        let isNarrowColumn = cardWidth < 88
        let isCompact = isCompactDuration || isNarrowColumn
        let canShowBadges = durationMinutes >= 45 && !isNarrowColumn

        let baseOpacity: Double
        if event.isDeclined {
            baseOpacity = TaktMetrics.declinedEventOpacity
        } else if isPast {
            baseOpacity = TaktMetrics.pastEventOpacity
        } else {
            baseOpacity = 1.0
        }

        return TaktEventCardPresentation(
            isCompact: isCompact,
            showVideoBadge: canShowBadges && event.meetingURL != nil,
            showPrivateBadge: canShowBadges && event.isPrivate,
            showRecurringBadge: canShowBadges && event.isRecurring,
            showFocusGlyph: event.isFocusTime,
            showOutOfOfficeGlyph: event.isOutOfOffice,
            useDashedBorder: event.isFocusTime,
            useHatching: event.isOutOfOffice,
            useTentativeStripes: event.isTentative && !event.isFocusTime && !event.isOutOfOffice,
            useStrikethrough: event.isDeclined,
            cardOpacity: baseOpacity
        )
    }
}

/// A timed event after hybrid overlap layout (Notion-style 2-event stagger or equal columns).
public struct TaktPlacedTimedEvent: Equatable, Sendable {
    public let event: TaktGridEventItem
    public let dayIndex: Int
    public let startMinute: Int
    public let endMinute: Int
    public let columnIndex: Int
    public let totalColumns: Int
    public let zIndex: Int
    public let isStaggeredOverlay: Bool
    public let frame: CGRect

    public init(
        event: TaktGridEventItem,
        dayIndex: Int,
        startMinute: Int,
        endMinute: Int,
        columnIndex: Int,
        totalColumns: Int,
        zIndex: Int,
        isStaggeredOverlay: Bool,
        frame: CGRect
    ) {
        self.event = event
        self.dayIndex = dayIndex
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.columnIndex = columnIndex
        self.totalColumns = totalColumns
        self.zIndex = zIndex
        self.isStaggeredOverlay = isStaggeredOverlay
        self.frame = frame
    }
}

/// An all-day or multi-day event packed into a horizontal strip row.
public struct TaktPlacedAllDayEvent: Equatable, Sendable {
    public let event: TaktGridEventItem
    public let startDayIndex: Int
    public let endDayIndex: Int
    public let rowIndex: Int

    public init(event: TaktGridEventItem, startDayIndex: Int, endDayIndex: Int, rowIndex: Int) {
        self.event = event
        self.startDayIndex = startDayIndex
        self.endDayIndex = endDayIndex
        self.rowIndex = rowIndex
    }
}

/// Google palette slot to `colorId` helper for the Event Card `Color ▸` submenu.
public extension TaktColorSlot {
    var googleEventColorID: String {
        switch self {
        case .blue: return "9"
        case .purple: return "3"
        case .green: return "10"
        case .amber: return "6"
        case .red: return "11"
        case .teal: return "7"
        }
    }
}
