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
            try container.encode(value)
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

// MARK: - Calendar List DTOs

public struct GoogleCalendarListResponse: Codable, Sendable, Equatable {
    public let items: [GoogleCalendarListEntry]?
    public let nextPageToken: String?
    public let nextSyncToken: String?

    public init(
        items: [GoogleCalendarListEntry]? = nil,
        nextPageToken: String? = nil,
        nextSyncToken: String? = nil
    ) {
        self.items = items
        self.nextPageToken = nextPageToken
        self.nextSyncToken = nextSyncToken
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
        let title = summaryOverride ?? summary ?? id
        let colorHex = backgroundColor ?? existingCalendar?.colorHex ?? "#0A84FF"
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
            colorID: colorId,
            accessRole: role
        )
    }
}

// MARK: - Event DTOs

public struct GoogleEventsListResponse: Codable, Sendable, Equatable {
    public let items: [GoogleEventDTO]?
    public let nextPageToken: String?
    public let nextSyncToken: String?

    public init(
        items: [GoogleEventDTO]? = nil,
        nextPageToken: String? = nil,
        nextSyncToken: String? = nil
    ) {
        self.items = items
        self.nextPageToken = nextPageToken
        self.nextSyncToken = nextSyncToken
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
        guard let raw = entryPoints?.first(where: { $0.entryPointType == "video" })?.uri else {
            return nil
        }
        return URL(string: raw)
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

    public init(useDefault: Bool? = nil, overrides: [GoogleEventReminderOverride]? = nil) {
        self.useDefault = useDefault
        self.overrides = overrides
    }
}

public struct GoogleEventDTO: Codable, Sendable, Equatable {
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
        outOfOfficeProperties: JSONValue? = nil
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
        let parsedEnd = end.flatMap {
            GoogleDateParser.parseEventDateTime($0, fallbackTimeZoneID: parsedStart?.timeZoneID ?? calendarTimeZone)
        }

        // Cancelled occurrence items sometimes omit start/end; fall back to originalStartTime.
        guard let effectiveStart = parsedStart ?? parsedOriginal else {
            return nil
        }

        let startDate = effectiveStart.date
        let isAllDay = effectiveStart.isAllDay
        let endDate = parsedEnd?.date ?? (isAllDay ? startDate.addingTimeInterval(86_400) : startDate)
        let timeZoneID = effectiveStart.timeZoneID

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
            colorID: colorId,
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
            reminders = try? decoder.decode(GoogleEventReminders.self, from: data)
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
    public static func parseDateTime(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    public static func parseAllDayDate(_ raw: String, timeZoneID: String? = nil) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: raw)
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
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .gmt
        return formatter.string(from: date)
    }

    public static func formatAllDayDate(_ date: Date, timeZoneID: String? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    public static func formatInstanceID(
        masterRemoteID: String,
        originalStart: Date,
        isAllDay: Bool,
        timeZoneID: String = TimeZone.current.identifier
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = isAllDay ? (TimeZone(identifier: timeZoneID) ?? .current) : .gmt
        formatter.dateFormat = isAllDay ? "yyyyMMdd" : "yyyyMMdd'T'HHmmss'Z'"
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
                rrule = String(line.dropFirst(6))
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
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if isAllDay {
            formatter.timeZone = TimeZone(identifier: timeZoneID) ?? .current
            formatter.dateFormat = "yyyyMMdd"
            let values = dates.map { formatter.string(from: $0) }.joined(separator: ",")
            return "EXDATE;VALUE=DATE:\(values)"
        } else {
            formatter.timeZone = .gmt
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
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

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return valuesPart.split(separator: ",").compactMap { token in
            let raw = String(token).trimmingCharacters(in: .whitespaces)
            if isDateOnly || (!raw.contains("T") && raw.count == 8) {
                formatter.timeZone = TimeZone(identifier: tzID) ?? .current
                formatter.dateFormat = "yyyyMMdd"
                return formatter.date(from: raw)
            } else if raw.hasSuffix("Z") {
                formatter.timeZone = .gmt
                formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
                return formatter.date(from: raw)
            } else {
                formatter.timeZone = TimeZone(identifier: tzID) ?? .gmt
                formatter.dateFormat = "yyyyMMdd'T'HHmmss"
                return formatter.date(from: raw)
            }
        }
    }
}
