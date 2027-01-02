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

/// Pure codec decoding both `[ICSReminder]` JSON arrays and Google-style
/// `{"useDefault": ..., "overrides": [{"method": ..., "minutes": ...}]}` payloads.
public enum EventRemindersCodec {
    private struct GoogleLikeOverride: Decodable {
        let method: String?
        let minutes: Int?
    }

    private struct GoogleLikeEnvelope: Decodable {
        let overrides: [GoogleLikeOverride]?
    }

    public static func decode(from json: String?) -> [ICSReminder] {
        guard let json, let data = json.data(using: .utf8) else { return [] }
        if let array = try? JSONDecoder().decode([ICSReminder].self, from: data) {
            return array.map { ICSReminder(method: $0.method, minutes: $0.minutes) }
        }
        if let wrapped = try? JSONDecoder().decode(GoogleLikeEnvelope.self, from: data),
           let overrides = wrapped.overrides {
            return overrides.compactMap { item in
                guard let minutes = item.minutes else { return nil }
                return ICSReminder(method: item.method ?? "popup", minutes: minutes)
            }
        }
        return []
    }

    public static func encode(_ reminders: [ICSReminder]) -> String? {
        guard !reminders.isEmpty, let data = try? JSONEncoder().encode(reminders) else {
            return nil
        }
        return String(data: data, encoding: .utf8)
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
    public var categories: [String]

    public init(
        event: Event,
        attendees: [EventAttendee] = [],
        reminders: [ICSReminder] = [],
        sequence: Int? = nil,
        lastModified: Date? = nil,
        rawURL: URL? = nil,
        categories: [String] = []
    ) {
        self.event = event
        self.attendees = attendees
        self.reminders = reminders
        self.sequence = sequence
        self.lastModified = lastModified
        self.rawURL = rawURL
        self.categories = categories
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
