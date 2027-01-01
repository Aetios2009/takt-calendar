import Foundation

/// RFC 5545 `METHOD` property values for `VCALENDAR`.
public enum ICSMethod: Equatable, Hashable, Sendable {
    case publish
    case request
    case cancel
    case reply
    case other(String)

    public init(rawValue: String) {
        switch rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "PUBLISH": self = .publish
        case "REQUEST": self = .request
        case "CANCEL": self = .cancel
        case "REPLY": self = .reply
        default: self = .other(rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        }
    }

    public var rawValue: String {
        switch self {
        case .publish: return "PUBLISH"
        case .request: return "REQUEST"
        case .cancel: return "CANCEL"
        case .reply: return "REPLY"
        case .other(let value): return value
        }
    }
}

/// Reminder representation compatible with `reminders_json` (`[{method, minutes}]`).
public struct ICSReminder: Codable, Equatable, Hashable, Sendable {
    public var method: String
    public var minutes: Int

    public init(method: String = "popup", minutes: Int) {
        self.method = method
        self.minutes = max(0, minutes)
    }
}

/// Non-fatal diagnostic emitted when parsing an `.ics` payload.
public struct ICSWarning: Equatable, Hashable, Sendable {
    public let line: Int?
    public let uid: String?
    public let message: String

    public init(line: Int? = nil, uid: String? = nil, message: String) {
        self.line = line
        self.uid = uid
        self.message = message
    }
}

/// A parsed `VEVENT` with its domain `Event` and companion metadata.
public struct ICSParsedEvent: Equatable, Sendable {
    public var event: Event
    public var attendees: [EventAttendee]
    public var reminders: [ICSReminder]
    public var sequence: Int?
    public var lastModified: Date?
    public var rawURL: URL?

    public init(
        event: Event,
        attendees: [EventAttendee] = [],
        reminders: [ICSReminder] = [],
        sequence: Int? = nil,
        lastModified: Date? = nil,
        rawURL: URL? = nil
    ) {
        self.event = event
        self.attendees = attendees
        self.reminders = reminders
        self.sequence = sequence
        self.lastModified = lastModified
        self.rawURL = rawURL
    }
}

/// Result of parsing an RFC 5545 `.ics` document.
public struct ICSParseResult: Equatable, Sendable {
    public var method: ICSMethod?
    public var calendarName: String?
    public var parsedEvents: [ICSParsedEvent]
    public var warnings: [ICSWarning]

    /// Convenience accessor returning just the parsed `Event` models.
    public var events: [Event] {
        parsedEvents.map(\.event)
    }

    public init(
        method: ICSMethod? = nil,
        calendarName: String? = nil,
        parsedEvents: [ICSParsedEvent] = [],
        warnings: [ICSWarning] = []
    ) {
        self.method = method
        self.calendarName = calendarName
        self.parsedEvents = parsedEvents
        self.warnings = warnings
    }
}
