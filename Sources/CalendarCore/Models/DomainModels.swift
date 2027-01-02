import Foundation

public enum CalendarProvider: String, Codable, Sendable, CaseIterable {
    case eventkit
    case google
    case caldav
    case notion
    case local
}

public enum EventType: String, Codable, Sendable, CaseIterable {
    case `default`
    case focusTime
    case workingLocation
    case outOfOffice
}

public enum MutationOperation: String, Codable, Sendable, CaseIterable {
    case create
    case update
    case delete
}

public enum CalendarAccessRole: String, Codable, Sendable, CaseIterable {
    case owner
    case writer
    case reader
    case freeBusyReader

    public var isReadOnly: Bool {
        self == .reader || self == .freeBusyReader
    }
}

public enum EventTransparency: String, Codable, Sendable, CaseIterable {
    case opaque
    case transparent
}

public enum EventVisibility: String, Codable, Sendable, CaseIterable {
    case `default`
    case `public`
    case `private`
}

public enum AttendeeResponseStatus: String, Codable, Sendable, CaseIterable {
    case needsAction
    case accepted
    case declined
    case tentative
}

public struct Account: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var provider: CalendarProvider
    public var displayName: String
    public var emailOrHandle: String?
    public var avatarURL: URL?
    public var oauthClientID: String?
    public var isEnabled: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        provider: CalendarProvider,
        displayName: String,
        emailOrHandle: String? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date(),
        avatarURL: URL? = nil,
        oauthClientID: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.displayName = displayName
        self.emailOrHandle = emailOrHandle
        self.avatarURL = avatarURL
        self.oauthClientID = oauthClientID
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
}

public struct CalendarSource: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let accountID: UUID
    public var remoteID: String
    public var title: String
    public var colorID: String?
    public var colorHex: String
    public var accessRole: CalendarAccessRole
    public var isVisible: Bool
    public var isReadOnly: Bool
    public var isPrimary: Bool
    public var syncToken: String?

    public init(
        id: UUID = UUID(),
        accountID: UUID,
        remoteID: String,
        title: String,
        colorHex: String = "#0A84FF",
        isVisible: Bool = true,
        isReadOnly: Bool = false,
        isPrimary: Bool = false,
        syncToken: String? = nil,
        colorID: String? = nil,
        accessRole: CalendarAccessRole = .owner
    ) {
        self.id = id
        self.accountID = accountID
        self.remoteID = remoteID
        self.title = title
        self.colorID = colorID
        self.colorHex = colorHex
        self.accessRole = accessRole
        self.isVisible = isVisible
        self.isReadOnly = isReadOnly
        self.isPrimary = isPrimary
        self.syncToken = syncToken
    }
}

public struct Event: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let calendarID: UUID
    public var remoteID: String?
    public var iCalUID: String?
    public var title: String
    public var notes: String?
    public var location: String?
    public var meetingURL: URL?
    public var startDate: Date
    public var endDate: Date
    public var timeZoneID: String
    public var isAllDay: Bool
    public var rrule: String?
    public var recurrenceEndDate: Date?
    public var exdates: [Date]
    public var recurringMasterID: UUID?
    public var recurrenceID: Date?
    public var status: EventStatus
    public var eventType: EventType
    public var organizerEmail: String?
    public var organizerName: String?
    public var isOrganizer: Bool
    public var guestsCanModify: Bool
    public var guestsCanInviteOthers: Bool
    public var guestsCanSeeOtherGuests: Bool
    public var transparency: EventTransparency
    public var visibility: EventVisibility
    public var colorID: String?
    public var conferenceJSON: String?
    public var remindersJSON: String?
    public var eTag: String?
    public var updatedAt: Date
    public var isDirty: Bool

    public init(
        id: UUID = UUID(),
        calendarID: UUID,
        remoteID: String? = nil,
        iCalUID: String? = nil,
        title: String,
        notes: String? = nil,
        location: String? = nil,
        meetingURL: URL? = nil,
        startDate: Date,
        endDate: Date,
        timeZoneID: String = TimeZone.current.identifier,
        isAllDay: Bool = false,
        rrule: String? = nil,
        recurrenceEndDate: Date? = nil,
        exdates: [Date] = [],
        recurringMasterID: UUID? = nil,
        status: EventStatus = .confirmed,
        eventType: EventType = .default,
        eTag: String? = nil,
        updatedAt: Date = Date(),
        isDirty: Bool = false,
        recurrenceID: Date? = nil,
        organizerEmail: String? = nil,
        organizerName: String? = nil,
        isOrganizer: Bool = true,
        guestsCanModify: Bool = false,
        guestsCanInviteOthers: Bool = true,
        guestsCanSeeOtherGuests: Bool = true,
        transparency: EventTransparency = .opaque,
        visibility: EventVisibility = .default,
        colorID: String? = nil,
        conferenceJSON: String? = nil,
        remindersJSON: String? = nil
    ) {
        self.id = id
        self.calendarID = calendarID
        self.remoteID = remoteID
        self.iCalUID = iCalUID
        self.title = title
        self.notes = notes
        self.location = location
        self.meetingURL = meetingURL
        self.startDate = startDate
        self.endDate = endDate
        self.timeZoneID = timeZoneID
        self.isAllDay = isAllDay
        self.rrule = rrule
        self.recurrenceEndDate = recurrenceEndDate
        self.exdates = exdates
        self.recurringMasterID = recurringMasterID
        self.recurrenceID = recurrenceID
        self.status = status
        self.eventType = eventType
        self.organizerEmail = organizerEmail
        self.organizerName = organizerName
        self.isOrganizer = isOrganizer
        self.guestsCanModify = guestsCanModify
        self.guestsCanInviteOthers = guestsCanInviteOthers
        self.guestsCanSeeOtherGuests = guestsCanSeeOtherGuests
        self.transparency = transparency
        self.visibility = visibility
        self.colorID = colorID
        self.conferenceJSON = conferenceJSON
        self.remindersJSON = remindersJSON
        self.eTag = eTag
        self.updatedAt = updatedAt
        self.isDirty = isDirty
    }
}

public struct EventAttendee: Identifiable, Hashable, Codable, Sendable {
    public var id: String { "\(eventID.uuidString):\(email.lowercased())" }

    public let eventID: UUID
    public var email: String
    public var displayName: String?
    public var responseStatus: AttendeeResponseStatus
    public var isOptional: Bool
    public var isOrganizer: Bool
    public var isSelf: Bool
    public var comment: String?

    public init(
        eventID: UUID,
        email: String,
        displayName: String? = nil,
        responseStatus: AttendeeResponseStatus = .needsAction,
        isOptional: Bool = false,
        isOrganizer: Bool = false,
        isSelf: Bool = false,
        comment: String? = nil
    ) {
        self.eventID = eventID
        self.email = email
        self.displayName = displayName
        self.responseStatus = responseStatus
        self.isOptional = isOptional
        self.isOrganizer = isOrganizer
        self.isSelf = isSelf
        self.comment = comment
    }
}

public struct RecentAttendee: Identifiable, Hashable, Codable, Sendable {
    public var id: String { email.lowercased() }

    public let email: String
    public var displayName: String?
    public var lastSeenAt: Date
    public var useCount: Int

    public init(
        email: String,
        displayName: String? = nil,
        lastSeenAt: Date = Date(),
        useCount: Int = 1
    ) {
        self.email = email
        self.displayName = displayName
        self.lastSeenAt = lastSeenAt
        self.useCount = useCount
    }
}

public struct EventOccurrence: Identifiable, Hashable, Sendable {
    public var id: String {
        let epoch = occurrenceStart.timeIntervalSince1970
        let safeSeconds: Int64
        if epoch.isFinite {
            let clamped = max(Double(Int64.min / 2), min(Double(Int64.max / 2), epoch))
            safeSeconds = Int64(clamped)
        } else {
            safeSeconds = 0
        }
        return "\(masterEvent.id.uuidString)-\(safeSeconds)"
    }

    public let masterEvent: Event
    public let occurrenceStart: Date
    public let occurrenceEnd: Date
    public let isDetachedOverride: Bool

    public init(
        masterEvent: Event,
        occurrenceStart: Date,
        occurrenceEnd: Date,
        isDetachedOverride: Bool = false
    ) {
        self.masterEvent = masterEvent
        self.occurrenceStart = occurrenceStart
        self.occurrenceEnd = occurrenceEnd
        self.isDetachedOverride = isDetachedOverride
    }
}

public struct NotionLink: Hashable, Codable, Sendable {
    public let eventID: UUID
    public var notionPageID: String
    public var notionURL: URL
    public var pageTitle: String?
    public var cachedAt: Date

    public init(
        eventID: UUID,
        notionPageID: String,
        notionURL: URL,
        pageTitle: String? = nil,
        cachedAt: Date = Date()
    ) {
        self.eventID = eventID
        self.notionPageID = notionPageID
        self.notionURL = notionURL
        self.pageTitle = pageTitle
        self.cachedAt = cachedAt
    }
}

public struct PendingMutation: Identifiable, Hashable, Codable, Sendable {
    public let id: Int64?
    public let accountID: UUID
    public var entityType: String
    public let entityID: UUID
    public var operation: MutationOperation
    public var payloadJSON: String
    public var retryCount: Int
    public var createdAt: Date

    public init(
        id: Int64? = nil,
        accountID: UUID,
        entityType: String = "event",
        entityID: UUID,
        operation: MutationOperation,
        payloadJSON: String,
        retryCount: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.entityType = entityType
        self.entityID = entityID
        self.operation = operation
        self.payloadJSON = payloadJSON
        self.retryCount = retryCount
        self.createdAt = createdAt
    }
}
