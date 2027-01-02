import CalendarCore
import Foundation

// MARK: - Generic JSON Preservation

/// Lightweight recursive JSON value used to preserve unknown Google event sub-properties
/// (e.g., `focusTimeProperties`, `workingLocationProperties`, `outOfOfficeProperties`).
public enum JSONValue: Codable, Sendable, Equatable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public static let maxNestingDepth = 64

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let number = try? container.decode(Double.self) {
            self = .number(number)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if decoder.codingPath.count >= Self.maxNestingDepth {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "JSON nesting depth exceeded maximum limit"
            )
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unsupported JSON value"
            )
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value):
            try container.encode(value)
        case let .number(value):
            if value.isFinite {
                try container.encode(value)
            } else {
                try container.encodeNil()
            }
        case let .bool(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case .null:
            try container.encodeNil()
        }
    }
}

private struct LossyDecodable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: any Decoder) throws {
        do {
            value = try T(from: decoder)
        } catch {
            value = nil
        }
    }
}

private extension String {
    var trimmedNilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Calendar List DTOs

public struct GoogleCalendarListResponse: Codable, Sendable, Equatable {
    public let items: [GoogleCalendarListEntry]?
    public let nextPageToken: String?
    public let nextSyncToken: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextPageToken
        case nextSyncToken
    }

    public init(
        items: [GoogleCalendarListEntry]? = nil,
        nextPageToken: String? = nil,
        nextSyncToken: String? = nil
    ) {
        self.items = items
        self.nextPageToken = nextPageToken
        self.nextSyncToken = nextSyncToken
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let lossyItems = try? container.decodeIfPresent([LossyDecodable<GoogleCalendarListEntry>].self, forKey: .items) {
            items = lossyItems.compactMap(\.value)
        } else {
            items = nil
        }
        nextPageToken = try? container.decodeIfPresent(String.self, forKey: .nextPageToken)
        nextSyncToken = try? container.decodeIfPresent(String.self, forKey: .nextSyncToken)
    }
}

public struct GoogleCalendarListEntry: Codable, Sendable, Equatable {
    public let id: String
    public let summary: String?
    public let summaryOverride: String?
    public let primary: Bool?
    public let accessRole: String?
    public let colorId: String?
    public let backgroundColor: String?
    public let selected: Bool?
    public let timeZone: String?

    public init(
        id: String,
        summary: String? = nil,
        summaryOverride: String? = nil,
        primary: Bool? = nil,
        accessRole: String? = nil,
        colorId: String? = nil,
        backgroundColor: String? = nil,
        selected: Bool? = nil,
        timeZone: String? = nil
    ) {
        self.id = id
        self.summary = summary
        self.summaryOverride = summaryOverride
        self.primary = primary
        self.accessRole = accessRole
        self.colorId = colorId
        self.backgroundColor = backgroundColor
        self.selected = selected
        self.timeZone = timeZone
    }

    /// Maps a Google calendar list entry into a local `CalendarSource`.
    /// Initializes `isVisible` from `selected ?? true` on first discovery, and preserves
    /// local `id`, `isVisible`, and `syncToken` on subsequent updates.
    public func toDomain(
        accountID: UUID,
        existingCalendar: CalendarSource? = nil
    ) -> CalendarSource {
        let role = accessRole.flatMap(CalendarAccessRole.init(rawValue:)) ?? .owner
        let title = summaryOverride?.trimmedNilIfEmpty ?? summary?.trimmedNilIfEmpty ?? id
        let colorHex = backgroundColor?.trimmedNilIfEmpty ?? existingCalendar?.colorHex ?? "#0A84FF"
        let isVisible = existingCalendar?.isVisible ?? (selected ?? true)
        return CalendarSource(
            id: existingCalendar?.id ?? UUID(),
            accountID: accountID,
            remoteID: id,
            title: title,
            colorHex: colorHex,
            isVisible: isVisible,
            isReadOnly: role.isReadOnly,
            isPrimary: primary ?? false,
            syncToken: existingCalendar?.syncToken,
            colorID: colorId?.trimmedNilIfEmpty,
            accessRole: role
        )
    }
}

// MARK: - Event DTOs

public struct GoogleEventsListResponse: Codable, Sendable, Equatable {
    public let items: [GoogleEventDTO]?
    public let nextPageToken: String?
    public let nextSyncToken: String?

    enum CodingKeys: String, CodingKey {
        case items
        case nextPageToken
        case nextSyncToken
    }

    public init(
        items: [GoogleEventDTO]? = nil,
        nextPageToken: String? = nil,
        nextSyncToken: String? = nil
    ) {
        self.items = items
        self.nextPageToken = nextPageToken
        self.nextSyncToken = nextSyncToken
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let lossyItems = try? container.decodeIfPresent([LossyDecodable<GoogleEventDTO>].self, forKey: .items) {
            items = lossyItems.compactMap(\.value)
        } else {
            items = nil
        }
        nextPageToken = try? container.decodeIfPresent(String.self, forKey: .nextPageToken)
        nextSyncToken = try? container.decodeIfPresent(String.self, forKey: .nextSyncToken)
    }
}

public struct GoogleEventDateTime: Codable, Sendable, Equatable {
    public let date: String?
    public let dateTime: String?
    public let timeZone: String?

    public init(date: String? = nil, dateTime: String? = nil, timeZone: String? = nil) {
        self.date = date
        self.dateTime = dateTime
        self.timeZone = timeZone
    }
}

public struct GoogleEventOrganizer: Codable, Sendable, Equatable {
    public let email: String?
    public let displayName: String?
    public let isSelf: Bool?

    enum CodingKeys: String, CodingKey {
        case email
        case displayName
        case isSelf = "self"
    }

    public init(email: String? = nil, displayName: String? = nil, isSelf: Bool? = nil) {
        self.email = email
        self.displayName = displayName
        self.isSelf = isSelf
    }
}

public struct GoogleEventAttendee: Codable, Sendable, Equatable {
    public let email: String?
    public let displayName: String?
    public let responseStatus: String?
    public let optional: Bool?
    public let organizer: Bool?
    public let isSelf: Bool?
    public let comment: String?

    enum CodingKeys: String, CodingKey {
        case email
        case displayName
        case responseStatus
        case optional
        case organizer
        case isSelf = "self"
        case comment
    }

    public init(
        email: String? = nil,
        displayName: String? = nil,
        responseStatus: String? = nil,
        optional: Bool? = nil,
        organizer: Bool? = nil,
        isSelf: Bool? = nil,
        comment: String? = nil
    ) {
        self.email = email
        self.displayName = displayName
        self.responseStatus = responseStatus
        self.optional = optional
        self.organizer = organizer
        self.isSelf = isSelf
        self.comment = comment
    }
}

public struct GoogleConferenceSolutionKey: Codable, Sendable, Equatable {
    public let type: String?

    public init(type: String? = nil) {
        self.type = type
    }
}

public struct GoogleConferenceStatus: Codable, Sendable, Equatable {
    public let statusCode: String?

    public init(statusCode: String? = nil) {
        self.statusCode = statusCode
    }
}

public struct GoogleConferenceCreateRequest: Codable, Sendable, Equatable {
    public let requestId: String?
    public let conferenceSolutionKey: GoogleConferenceSolutionKey?
    public let status: GoogleConferenceStatus?

    public init(
        requestId: String? = nil,
        conferenceSolutionKey: GoogleConferenceSolutionKey? = nil,
        status: GoogleConferenceStatus? = nil
    ) {
        self.requestId = requestId
        self.conferenceSolutionKey = conferenceSolutionKey
        self.status = status
    }
}

public struct GoogleConferenceEntryPoint: Codable, Sendable, Equatable {
    public let entryPointType: String?
    public let uri: String?
    public let label: String?
    public let pin: String?
    public let accessCode: String?
    public let meetingCode: String?
    public let passcode: String?
    public let password: String?

    public init(
        entryPointType: String? = nil,
        uri: String? = nil,
        label: String? = nil,
        pin: String? = nil,
        accessCode: String? = nil,
        meetingCode: String? = nil,
        passcode: String? = nil,
        password: String? = nil
    ) {
        self.entryPointType = entryPointType
        self.uri = uri
        self.label = label
        self.pin = pin
        self.accessCode = accessCode
        self.meetingCode = meetingCode
        self.passcode = passcode
        self.password = password
    }
}

public struct GoogleConferenceSolution: Codable, Sendable, Equatable {
    public let key: GoogleConferenceSolutionKey?
    public let name: String?
    public let iconUri: String?

    public init(key: GoogleConferenceSolutionKey? = nil, name: String? = nil, iconUri: String? = nil) {
        self.key = key
        self.name = name
        self.iconUri = iconUri
    }
}

public struct GoogleConferenceData: Codable, Sendable, Equatable {
    public let createRequest: GoogleConferenceCreateRequest?
    public let entryPoints: [GoogleConferenceEntryPoint]?
    public let conferenceSolution: GoogleConferenceSolution?
    public let conferenceId: String?
    public let notes: String?
    public let signature: String?

    public init(
        createRequest: GoogleConferenceCreateRequest? = nil,
        entryPoints: [GoogleConferenceEntryPoint]? = nil,
        conferenceSolution: GoogleConferenceSolution? = nil,
        conferenceId: String? = nil,
        notes: String? = nil,
        signature: String? = nil
    ) {
        self.createRequest = createRequest
        self.entryPoints = entryPoints
        self.conferenceSolution = conferenceSolution
        self.conferenceId = conferenceId
        self.notes = notes
        self.signature = signature
    }

    public static func makeGoogleMeetCreateRequest(requestID: String = UUID().uuidString) -> GoogleConferenceData {
        GoogleConferenceData(
            createRequest: GoogleConferenceCreateRequest(
                requestId: requestID,
                conferenceSolutionKey: GoogleConferenceSolutionKey(type: "hangoutsMeet")
            )
        )
    }

    public var primaryVideoURL: URL? {
        guard let raw = entryPoints?.first(where: { $0.entryPointType == "video" })?.uri?.trimmedNilIfEmpty else {
            return nil
        }
        return URL(string: raw)
    }

    enum CodingKeys: String, CodingKey {
        case createRequest
        case entryPoints
        case conferenceSolution
        case conferenceId
        case notes
        case signature
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        createRequest = try? container.decodeIfPresent(GoogleConferenceCreateRequest.self, forKey: .createRequest)
        if let lossy = try? container.decodeIfPresent([LossyDecodable<GoogleConferenceEntryPoint>].self, forKey: .entryPoints) {
            entryPoints = lossy.compactMap(\.value)
        } else {
            entryPoints = nil
        }
        conferenceSolution = try? container.decodeIfPresent(GoogleConferenceSolution.self, forKey: .conferenceSolution)
        conferenceId = try? container.decodeIfPresent(String.self, forKey: .conferenceId)
        notes = try? container.decodeIfPresent(String.self, forKey: .notes)
        signature = try? container.decodeIfPresent(String.self, forKey: .signature)
    }
}

public struct GoogleEventReminderOverride: Codable, Sendable, Equatable {
    public let method: String?
    public let minutes: Int?

    public init(method: String? = nil, minutes: Int? = nil) {
        self.method = method
        self.minutes = minutes
    }
}

public struct GoogleEventReminders: Codable, Sendable, Equatable {
    public let useDefault: Bool?
    public let overrides: [GoogleEventReminderOverride]?

    enum CodingKeys: String, CodingKey {
        case useDefault
        case overrides
    }

    public init(useDefault: Bool? = nil, overrides: [GoogleEventReminderOverride]? = nil) {
        self.useDefault = useDefault
        self.overrides = overrides
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        useDefault = try? container.decodeIfPresent(Bool.self, forKey: .useDefault)
        if let lossy = try? container.decodeIfPresent([LossyDecodable<GoogleEventReminderOverride>].self, forKey: .overrides) {
            overrides = lossy.compactMap(\.value)
        } else {
            overrides = nil
        }
    }
}

public struct GoogleEventDTO: Codable, Sendable, Equatable {
    private struct DynamicCodingKey: CodingKey {
        var stringValue: String
        var intValue: Int?

        init?(stringValue: String) {
            self.stringValue = stringValue
            self.intValue = nil
        }

        init?(intValue: Int) {
            self.stringValue = "\(intValue)"
            self.intValue = intValue
        }
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id
        case iCalUID
        case status
        case summary
        case description
        case location
        case hangoutLink
        case start
        case end
        case recurrence
        case recurringEventId
        case originalStartTime
        case etag
        case updated
        case eventType
        case colorId
        case transparency
        case visibility
        case organizer
        case guestsCanModify
        case guestsCanInviteOthers
        case guestsCanSeeOtherGuests
        case attendees
        case conferenceData
        case reminders
        case focusTimeProperties
        case workingLocationProperties
        case outOfOfficeProperties
    }

    public var id: String?
    public var iCalUID: String?
    public var status: String?
    public var summary: String?
    public var description: String?
    public var location: String?
    public var hangoutLink: String?
    public var start: GoogleEventDateTime?
    public var end: GoogleEventDateTime?
    public var recurrence: [String]?
    public var recurringEventId: String?
    public var originalStartTime: GoogleEventDateTime?
    public var etag: String?
    public var updated: String?
    public var eventType: String?
    public var colorId: String?
    public var transparency: String?
    public var visibility: String?
    public var organizer: GoogleEventOrganizer?
    public var guestsCanModify: Bool?
    public var guestsCanInviteOthers: Bool?
    public var guestsCanSeeOtherGuests: Bool?
    public var attendees: [GoogleEventAttendee]?
    public var conferenceData: GoogleConferenceData?
    public var reminders: GoogleEventReminders?
    public var focusTimeProperties: JSONValue?
    public var workingLocationProperties: JSONValue?
    public var outOfOfficeProperties: JSONValue?
    public var unknownFields: [String: JSONValue]?

    public init(
        id: String? = nil,
        iCalUID: String? = nil,
        status: String? = nil,
        summary: String? = nil,
        description: String? = nil,
        location: String? = nil,
        hangoutLink: String? = nil,
        start: GoogleEventDateTime? = nil,
        end: GoogleEventDateTime? = nil,
        recurrence: [String]? = nil,
        recurringEventId: String? = nil,
        originalStartTime: GoogleEventDateTime? = nil,
        etag: String? = nil,
        updated: String? = nil,
        eventType: String? = nil,
        colorId: String? = nil,
        transparency: String? = nil,
        visibility: String? = nil,
        organizer: GoogleEventOrganizer? = nil,
        guestsCanModify: Bool? = nil,
        guestsCanInviteOthers: Bool? = nil,
        guestsCanSeeOtherGuests: Bool? = nil,
        attendees: [GoogleEventAttendee]? = nil,
        conferenceData: GoogleConferenceData? = nil,
        reminders: GoogleEventReminders? = nil,
        focusTimeProperties: JSONValue? = nil,
        workingLocationProperties: JSONValue? = nil,
        outOfOfficeProperties: JSONValue? = nil,
        unknownFields: [String: JSONValue]? = nil
    ) {
        self.id = id
        self.iCalUID = iCalUID
        self.status = status
        self.summary = summary
        self.description = description
        self.location = location
        self.hangoutLink = hangoutLink
        self.start = start
        self.end = end
        self.recurrence = recurrence
        self.recurringEventId = recurringEventId
        self.originalStartTime = originalStartTime
        self.etag = etag
        self.updated = updated
        self.eventType = eventType
        self.colorId = colorId
        self.transparency = transparency
        self.visibility = visibility
        self.organizer = organizer
        self.guestsCanModify = guestsCanModify
        self.guestsCanInviteOthers = guestsCanInviteOthers
        self.guestsCanSeeOtherGuests = guestsCanSeeOtherGuests
        self.attendees = attendees
        self.conferenceData = conferenceData
        self.reminders = reminders
        self.focusTimeProperties = focusTimeProperties
        self.workingLocationProperties = workingLocationProperties
        self.outOfOfficeProperties = outOfOfficeProperties
        self.unknownFields = unknownFields
    }

    public static let maxUnknownFields = 256

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try? container.decodeIfPresent(String.self, forKey: .id)
        iCalUID = try? container.decodeIfPresent(String.self, forKey: .iCalUID)
        status = try? container.decodeIfPresent(String.self, forKey: .status)
        summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        description = try? container.decodeIfPresent(String.self, forKey: .description)
        location = try? container.decodeIfPresent(String.self, forKey: .location)
        hangoutLink = try? container.decodeIfPresent(String.self, forKey: .hangoutLink)
        start = try? container.decodeIfPresent(GoogleEventDateTime.self, forKey: .start)
        end = try? container.decodeIfPresent(GoogleEventDateTime.self, forKey: .end)
        recurrence = try? container.decodeIfPresent([String].self, forKey: .recurrence)
        recurringEventId = try? container.decodeIfPresent(String.self, forKey: .recurringEventId)
        originalStartTime = try? container.decodeIfPresent(GoogleEventDateTime.self, forKey: .originalStartTime)
        etag = try? container.decodeIfPresent(String.self, forKey: .etag)
        updated = try? container.decodeIfPresent(String.self, forKey: .updated)
        eventType = try? container.decodeIfPresent(String.self, forKey: .eventType)
        colorId = try? container.decodeIfPresent(String.self, forKey: .colorId)
        transparency = try? container.decodeIfPresent(String.self, forKey: .transparency)
        visibility = try? container.decodeIfPresent(String.self, forKey: .visibility)
        organizer = try? container.decodeIfPresent(GoogleEventOrganizer.self, forKey: .organizer)
        guestsCanModify = try? container.decodeIfPresent(Bool.self, forKey: .guestsCanModify)
        guestsCanInviteOthers = try? container.decodeIfPresent(Bool.self, forKey: .guestsCanInviteOthers)
        guestsCanSeeOtherGuests = try? container.decodeIfPresent(Bool.self, forKey: .guestsCanSeeOtherGuests)
        if let lossyAttendees = try? container.decodeIfPresent([LossyDecodable<GoogleEventAttendee>].self, forKey: .attendees) {
            attendees = lossyAttendees.compactMap(\.value)
        } else {
            attendees = nil
        }
        conferenceData = try? container.decodeIfPresent(GoogleConferenceData.self, forKey: .conferenceData)
        reminders = try? container.decodeIfPresent(GoogleEventReminders.self, forKey: .reminders)
        focusTimeProperties = try? container.decodeIfPresent(JSONValue.self, forKey: .focusTimeProperties)
        workingLocationProperties = try? container.decodeIfPresent(JSONValue.self, forKey: .workingLocationProperties)
        outOfOfficeProperties = try? container.decodeIfPresent(JSONValue.self, forKey: .outOfOfficeProperties)

        let knownKeys = Set(CodingKeys.allCases.map(\.rawValue))
        var extras: [String: JSONValue] = [:]
        if let dynamicContainer = try? decoder.container(keyedBy: DynamicCodingKey.self) {
            for key in dynamicContainer.allKeys where !knownKeys.contains(key.stringValue) {
                if extras.count >= Self.maxUnknownFields {
                    break
                }
                if let value = try? dynamicContainer.decode(JSONValue.self, forKey: key) {
                    extras[key.stringValue] = value
                }
            }
        }
        unknownFields = extras.isEmpty ? nil : extras
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(id, forKey: .id)
        try container.encodeIfPresent(iCalUID, forKey: .iCalUID)
        try container.encodeIfPresent(status, forKey: .status)
        try container.encodeIfPresent(summary, forKey: .summary)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encodeIfPresent(location, forKey: .location)
        try container.encodeIfPresent(hangoutLink, forKey: .hangoutLink)
        try container.encodeIfPresent(start, forKey: .start)
        try container.encodeIfPresent(end, forKey: .end)
        try container.encodeIfPresent(recurrence, forKey: .recurrence)
        try container.encodeIfPresent(recurringEventId, forKey: .recurringEventId)
        try container.encodeIfPresent(originalStartTime, forKey: .originalStartTime)
        try container.encodeIfPresent(etag, forKey: .etag)
        try container.encodeIfPresent(updated, forKey: .updated)
        try container.encodeIfPresent(eventType, forKey: .eventType)
        try container.encodeIfPresent(colorId, forKey: .colorId)
        try container.encodeIfPresent(transparency, forKey: .transparency)
        try container.encodeIfPresent(visibility, forKey: .visibility)
        try container.encodeIfPresent(organizer, forKey: .organizer)
        try container.encodeIfPresent(guestsCanModify, forKey: .guestsCanModify)
        try container.encodeIfPresent(guestsCanInviteOthers, forKey: .guestsCanInviteOthers)
        try container.encodeIfPresent(guestsCanSeeOtherGuests, forKey: .guestsCanSeeOtherGuests)
        try container.encodeIfPresent(attendees, forKey: .attendees)
        try container.encodeIfPresent(conferenceData, forKey: .conferenceData)
        try container.encodeIfPresent(reminders, forKey: .reminders)
        try container.encodeIfPresent(focusTimeProperties, forKey: .focusTimeProperties)
        try container.encodeIfPresent(workingLocationProperties, forKey: .workingLocationProperties)
        try container.encodeIfPresent(outOfOfficeProperties, forKey: .outOfOfficeProperties)

        if let unknownFields, !unknownFields.isEmpty {
            let knownKeys = Set(CodingKeys.allCases.map(\.rawValue))
            var dynamicContainer = encoder.container(keyedBy: DynamicCodingKey.self)
            for (keyName, value) in unknownFields where !knownKeys.contains(keyName) {
                if let key = DynamicCodingKey(stringValue: keyName) {
                    try dynamicContainer.encode(value, forKey: key)
                }
            }
        }
    }

    public func toDomain(
        calendarID: UUID,
        localID: UUID = UUID(),
        resolvedMasterID: UUID? = nil,
        calendarTimeZone: String? = nil
    ) -> Event? {
        let parsedStart = start.flatMap {
            GoogleDateParser.parseEventDateTime($0, fallbackTimeZoneID: calendarTimeZone)
        }
        let parsedOriginal = originalStartTime.flatMap {
            GoogleDateParser.parseEventDateTime($0, fallbackTimeZoneID: calendarTimeZone)
        }
        let parsedEnd = end.flatMap { endValue in
            let adjustedEnd = (parsedStart?.isAllDay == true && endValue.date != nil && endValue.timeZone == nil)
                ? GoogleEventDateTime(date: endValue.date, dateTime: endValue.dateTime, timeZone: parsedStart?.timeZoneID)
                : endValue
            return GoogleDateParser.parseEventDateTime(
                adjustedEnd,
                fallbackTimeZoneID: parsedStart?.timeZoneID ?? calendarTimeZone
            )
        }

        // Cancelled occurrence items sometimes omit start/end; fall back to originalStartTime.
        guard let effectiveStart = parsedStart ?? parsedOriginal else {
            return nil
        }

        let startDate = effectiveStart.date
        let isAllDay = effectiveStart.isAllDay
        let timeZoneID = effectiveStart.timeZoneID
        let endDate: Date
        if let parsedEnd {
            endDate = parsedEnd.date
        } else if isAllDay {
            endDate = TimezoneMath.addingDays(1, to: startDate, in: timeZoneID)
        } else {
            endDate = startDate
        }

        let parsedRecurrence = GoogleDateParser.parseRecurrenceLines(
            recurrence ?? [],
            defaultTimeZoneID: timeZoneID
        )

        let mappedStatus = status.flatMap(EventStatus.init(rawValue:)) ?? .confirmed
        let mappedType = eventType.flatMap(EventType.init(rawValue:)) ?? .default
        let mappedTransparency = transparency.flatMap(EventTransparency.init(rawValue:)) ?? .opaque
        let mappedVisibility = visibility.flatMap(EventVisibility.init(rawValue:)) ?? .default

        let meetingURL = conferenceData?.primaryVideoURL
            ?? hangoutLink.flatMap(URL.init(string:))
            ?? MeetingLinkExtractor.extractURL(location: location, notes: description)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let conferenceJSON = conferenceData.flatMap { try? encoder.encode($0) }
            .flatMap { String(data: $0, encoding: .utf8) }
        let remindersJSON = reminders.flatMap { try? encoder.encode($0) }
            .flatMap { String(data: $0, encoding: .utf8) }

        let updatedAt = updated.flatMap(GoogleDateParser.parseDateTime) ?? Date()

        var event = Event(
            id: localID,
            calendarID: calendarID,
            remoteID: id,
            iCalUID: iCalUID,
            title: summary ?? "",
            notes: description,
            location: location,
            meetingURL: meetingURL,
            startDate: startDate,
            endDate: endDate,
            timeZoneID: timeZoneID,
            isAllDay: isAllDay,
            rrule: parsedRecurrence.rrule,
            recurrenceEndDate: nil,
            exdates: parsedRecurrence.exdates,
            recurringMasterID: resolvedMasterID,
            status: mappedStatus,
            eventType: mappedType,
            eTag: etag,
            updatedAt: updatedAt,
            isDirty: false,
            recurrenceID: parsedOriginal?.date,
            organizerEmail: organizer?.email,
            organizerName: organizer?.displayName,
            isOrganizer: organizer?.isSelf ?? true,
            guestsCanModify: guestsCanModify ?? false,
            guestsCanInviteOthers: guestsCanInviteOthers ?? true,
            guestsCanSeeOtherGuests: guestsCanSeeOtherGuests ?? true,
            transparency: mappedTransparency,
            visibility: mappedVisibility,
            colorID: colorId?.trimmedNilIfEmpty,
            conferenceJSON: conferenceJSON,
            remindersJSON: remindersJSON
        )

        if event.rrule != nil {
            event.recurrenceEndDate = RecurrenceEngine.computeRecurrenceEnd(master: event)
        } else {
            event.recurrenceEndDate = event.endDate
        }
        return event
    }

    public func toAttendees(eventID: UUID) -> [EventAttendee] {
        guard let attendees else { return [] }
        return attendees.compactMap { item in
            guard let email = item.email, !email.isEmpty else { return nil }
            let status = item.responseStatus.flatMap(AttendeeResponseStatus.init(rawValue:)) ?? .needsAction
            return EventAttendee(
                eventID: eventID,
                email: email,
                displayName: item.displayName,
                responseStatus: status,
                isOptional: item.optional ?? false,
                isOrganizer: item.organizer ?? false,
                isSelf: item.isSelf ?? false,
                comment: item.comment
            )
        }
    }

    public static func fromDomain(
        _ event: Event,
        attendees: [EventAttendee]? = nil,
        requestGoogleMeet: Bool = false,
        recurrenceOverride: [String]? = nil
    ) -> GoogleEventDTO {
        let startDTO: GoogleEventDateTime
        let endDTO: GoogleEventDateTime
        if event.isAllDay {
            startDTO = GoogleEventDateTime(
                date: GoogleDateParser.formatAllDayDate(event.startDate, timeZoneID: event.timeZoneID)
            )
            endDTO = GoogleEventDateTime(
                date: GoogleDateParser.formatAllDayDate(event.endDate, timeZoneID: event.timeZoneID)
            )
        } else {
            startDTO = GoogleEventDateTime(
                dateTime: GoogleDateParser.formatDateTime(event.startDate, timeZoneID: event.timeZoneID),
                timeZone: event.timeZoneID
            )
            endDTO = GoogleEventDateTime(
                dateTime: GoogleDateParser.formatDateTime(event.endDate, timeZoneID: event.timeZoneID),
                timeZone: event.timeZoneID
            )
        }

        let recurrenceLines: [String]?
        if let recurrenceOverride {
            recurrenceLines = recurrenceOverride
        } else if let rrule = event.rrule, !rrule.isEmpty {
            let normalized = rrule.hasPrefix("RRULE:") ? rrule : "RRULE:\(rrule)"
            var lines = [normalized]
            if let exdateLine = GoogleDateParser.formatEXDateLine(
                dates: event.exdates,
                isAllDay: event.isAllDay,
                timeZoneID: event.timeZoneID
            ) {
                lines.append(exdateLine)
            }
            recurrenceLines = lines
        } else {
            recurrenceLines = nil
        }

        let decoder = JSONDecoder()
        let conferenceData: GoogleConferenceData?
        if requestGoogleMeet {
            conferenceData = GoogleConferenceData.makeGoogleMeetCreateRequest()
        } else if let json = event.conferenceJSON, let data = json.data(using: .utf8) {
            conferenceData = try? decoder.decode(GoogleConferenceData.self, from: data)
        } else {
            conferenceData = nil
        }

        let reminders: GoogleEventReminders?
        if let json = event.remindersJSON, let data = json.data(using: .utf8) {
            if let googleReminders = try? decoder.decode(GoogleEventReminders.self, from: data) {
                reminders = googleReminders
            } else if let icsReminders = try? decoder.decode([ICSReminder].self, from: data) {
                let overrides = icsReminders.map {
                    GoogleEventReminderOverride(method: $0.method, minutes: max(0, $0.minutes))
                }
                reminders = GoogleEventReminders(
                    useDefault: false,
                    overrides: overrides.isEmpty ? nil : overrides
                )
            } else {
                reminders = nil
            }
        } else {
            reminders = nil
        }

        let mappedAttendees: [GoogleEventAttendee]? = attendees.flatMap { list in
            guard !list.isEmpty else { return nil }
            return list.map { attendee in
                GoogleEventAttendee(
                    email: attendee.email,
                    displayName: attendee.displayName,
                    responseStatus: attendee.responseStatus.rawValue,
                    optional: attendee.isOptional ? true : nil,
                    organizer: attendee.isOrganizer ? true : nil,
                    isSelf: attendee.isSelf ? true : nil,
                    comment: attendee.comment
                )
            }
        }

        return GoogleEventDTO(
            iCalUID: event.iCalUID,
            status: event.status == .cancelled ? EventStatus.cancelled.rawValue : nil,
            summary: event.title,
            description: event.notes,
            location: event.location,
            start: startDTO,
            end: endDTO,
            recurrence: recurrenceLines,
            eventType: event.eventType == .default ? nil : event.eventType.rawValue,
            colorId: event.colorID,
            transparency: event.transparency.rawValue,
            visibility: event.visibility.rawValue,
            guestsCanModify: event.guestsCanModify,
            guestsCanInviteOthers: event.guestsCanInviteOthers,
            guestsCanSeeOtherGuests: event.guestsCanSeeOtherGuests,
            attendees: mappedAttendees,
            conferenceData: conferenceData,
            reminders: reminders
        )
    }
}

// MARK: - API Error DTO

public struct GoogleAPIErrorResponse: Codable, Sendable, Equatable {
    public let error: GoogleAPIErrorBody

    public init(error: GoogleAPIErrorBody) {
        self.error = error
    }
}

public struct GoogleAPIErrorBody: Codable, Sendable, Equatable {
    public let code: Int?
    public let message: String?
    public let errors: [GoogleAPIErrorDetail]?

    public init(code: Int? = nil, message: String? = nil, errors: [GoogleAPIErrorDetail]? = nil) {
        self.code = code
        self.message = message
        self.errors = errors
    }

    public var primaryReason: String? {
        errors?.compactMap(\.reason).first
    }
}

public struct GoogleAPIErrorDetail: Codable, Sendable, Equatable {
    public let domain: String?
    public let reason: String?
    public let message: String?

    public init(domain: String? = nil, reason: String? = nil, message: String? = nil) {
        self.domain = domain
        self.reason = reason
        self.message = message
    }
}

// MARK: - Date & Recurrence Parsing Helpers

public enum GoogleDateParser {
    static func cachedGregorianFormatter(timeZone: TimeZone, dateFormat: String) -> DateFormatter {
        let key = "takt.df.\(timeZone.identifier).\(dateFormat)"
        let dict = Thread.current.threadDictionary
        if let cached = dict[key] as? DateFormatter {
            return cached
        }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.isLenient = false
        formatter.dateFormat = dateFormat
        dict[key] = formatter
        return formatter
    }

    private static func cachedISO8601Formatter(
        fractionalSeconds: Bool,
        timeZone: TimeZone? = nil
    ) -> ISO8601DateFormatter {
        let tzKey = timeZone?.identifier ?? "parse"
        let key = "takt.iso.\(fractionalSeconds ? "f" : "s").\(tzKey)"
        let dict = Thread.current.threadDictionary
        if let cached = dict[key] as? ISO8601DateFormatter {
            return cached
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = fractionalSeconds
            ? [.withInternetDateTime, .withFractionalSeconds]
            : [.withInternetDateTime]
        if let timeZone {
            formatter.timeZone = timeZone
        }
        dict[key] = formatter
        return formatter
    }

    private static func normalizeRFC3339(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasSuffix("z") {
            value.removeLast()
            value.append("Z")
        }
        if let tIndex = value.firstIndex(of: "t"), tIndex == value.index(value.startIndex, offsetBy: 10, limitedBy: value.endIndex) {
            value.replaceSubrange(tIndex...tIndex, with: "T")
        }
        // Truncate sub-millisecond fractional digits (e.g., microseconds/nanoseconds) to 3 digits for ISO8601DateFormatter.
        if let dotIndex = value.firstIndex(of: ".") {
            let fracStart = value.index(after: dotIndex)
            var fracEnd = fracStart
            while fracEnd < value.endIndex && value[fracEnd].isASCII && value[fracEnd].isNumber {
                fracEnd = value.index(after: fracEnd)
            }
            let fracCount = value.distance(from: fracStart, to: fracEnd)
            if fracCount > 3 {
                let keepEnd = value.index(fracStart, offsetBy: 3)
                value.removeSubrange(keepEnd..<fracEnd)
            }
        }
        return value
    }

    public static func parseDateTime(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let fractional = cachedISO8601Formatter(fractionalSeconds: true)
        if let date = fractional.date(from: trimmed) {
            return date
        }
        let standard = cachedISO8601Formatter(fractionalSeconds: false)
        if let date = standard.date(from: trimmed) {
            return date
        }
        let normalized = normalizeRFC3339(trimmed)
        if normalized != trimmed {
            if let date = fractional.date(from: normalized) {
                return date
            }
            return standard.date(from: normalized)
        }
        return nil
    }

    public static func parseAllDayDate(_ raw: String, timeZoneID: String? = nil) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let tz = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        let formatter = cachedGregorianFormatter(timeZone: tz, dateFormat: "yyyy-MM-dd")
        return formatter.date(from: trimmed)
    }

    public static func parseEventDateTime(
        _ value: GoogleEventDateTime,
        fallbackTimeZoneID: String? = nil
    ) -> (date: Date, isAllDay: Bool, timeZoneID: String)? {
        if let dateString = value.date {
            // Parse RFC 5545 / Google all-day YYYY-MM-DD as local midnight so it never shifts by a day.
            let tzID = value.timeZone ?? TimeZone.current.identifier
            guard let date = parseAllDayDate(dateString, timeZoneID: tzID) else { return nil }
            return (date, true, tzID)
        }
        if let dateTimeString = value.dateTime {
            guard let date = parseDateTime(dateTimeString) else { return nil }
            let tzID = value.timeZone ?? fallbackTimeZoneID ?? "UTC"
            return (date, false, tzID)
        }
        return nil
    }

    public static func formatDateTime(_ date: Date, timeZoneID: String? = nil) -> String {
        let tz = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .gmt
        let formatter = cachedISO8601Formatter(fractionalSeconds: false, timeZone: tz)
        return formatter.string(from: date)
    }

    public static func formatAllDayDate(_ date: Date, timeZoneID: String? = nil) -> String {
        let tz = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        let formatter = cachedGregorianFormatter(timeZone: tz, dateFormat: "yyyy-MM-dd")
        return formatter.string(from: date)
    }

    public static func formatInstanceID(
        masterRemoteID: String,
        originalStart: Date,
        isAllDay: Bool,
        timeZoneID: String = TimeZone.current.identifier
    ) -> String {
        let tz = isAllDay ? (TimeZone(identifier: timeZoneID) ?? .current) : .gmt
        let format = isAllDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss'Z'"
        let formatter = cachedGregorianFormatter(timeZone: tz, dateFormat: format)
        return "\(masterRemoteID)_\(formatter.string(from: originalStart))"
    }

    public static func parseRecurrenceLines(
        _ lines: [String],
        defaultTimeZoneID: String = TimeZone.current.identifier
    ) -> (rrule: String?, exdates: [Date]) {
        var rrule: String?
        var exdates: [Date] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let upper = line.uppercased()
            if upper.hasPrefix("RRULE:") {
                rrule = String(line.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
            } else if upper.hasPrefix("EXDATE") {
                exdates.append(contentsOf: parseEXDateLine(line, defaultTimeZoneID: defaultTimeZoneID))
            }
        }
        return (rrule, exdates)
    }

    public static func formatEXDateLine(
        dates: [Date],
        isAllDay: Bool,
        timeZoneID: String
    ) -> String? {
        guard !dates.isEmpty else { return nil }
        if isAllDay {
            let tz = TimeZone(identifier: timeZoneID) ?? .current
            let formatter = cachedGregorianFormatter(timeZone: tz, dateFormat: "yyyyMMdd")
            let values = dates.map { formatter.string(from: $0) }.joined(separator: ",")
            return "EXDATE;VALUE=DATE:\(values)"
        } else {
            let formatter = cachedGregorianFormatter(timeZone: .gmt, dateFormat: "yyyyMMdd'T'HHmmss'Z'")
            let values = dates.map { formatter.string(from: $0) }.joined(separator: ",")
            return "EXDATE:\(values)"
        }
    }

    private static func parseEXDateLine(_ line: String, defaultTimeZoneID: String) -> [Date] {
        guard let colonIndex = line.firstIndex(of: ":") else { return [] }
        let header = String(line[..<colonIndex])
        let valuesPart = String(line[line.index(after: colonIndex)...])
        let params = header.split(separator: ";").dropFirst()

        var isDateOnly = false
        var tzID = defaultTimeZoneID
        for param in params {
            let kv = param.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].uppercased()
            let val = String(kv[1])
            if key == "VALUE" && val.uppercased() == "DATE" {
                isDateOnly = true
            } else if key == "TZID" {
                tzID = val
            }
        }

        return valuesPart.split(separator: ",").compactMap { token in
            let raw = String(token).trimmingCharacters(in: .whitespaces)
            if isDateOnly || (!raw.contains("T") && raw.count == 8) {
                let tz = TimeZone(identifier: tzID) ?? .current
                return cachedGregorianFormatter(timeZone: tz, dateFormat: "yyyyMMdd").date(from: raw)
            } else if raw.hasSuffix("Z") {
                return cachedGregorianFormatter(timeZone: .gmt, dateFormat: "yyyyMMdd'T'HHmmss'Z'").date(from: raw)
            } else {
                let tz = TimeZone(identifier: tzID) ?? .gmt
                return cachedGregorianFormatter(timeZone: tz, dateFormat: "yyyyMMdd'T'HHmmss").date(from: raw)
            }
        }
    }
}
