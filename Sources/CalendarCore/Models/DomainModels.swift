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

public struct Account: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var provider: CalendarProvider
    public var displayName: String
    public var emailOrHandle: String?
    public var isEnabled: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        provider: CalendarProvider,
        displayName: String,
        emailOrHandle: String? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.provider = provider
        self.displayName = displayName
        self.emailOrHandle = emailOrHandle
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
}

public struct CalendarSource: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let accountID: UUID
    public var remoteID: String
    public var title: String
    public var colorHex: String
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
        syncToken: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.remoteID = remoteID
        self.title = title
        self.colorHex = colorHex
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
    public var status: EventStatus
    public var eventType: EventType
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
        isDirty: Bool = false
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
        self.status = status
        self.eventType = eventType
        self.eTag = eTag
        self.updatedAt = updatedAt
        self.isDirty = isDirty
    }
}

public struct EventOccurrence: Identifiable, Hashable, Sendable {
    public var id: String {
        "\(masterEvent.id.uuidString)-\(Int64(occurrenceStart.timeIntervalSince1970))"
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
