import Foundation
import CalendarCore
import GRDB

struct AccountRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "accounts"

    var id: String
    var provider: String
    var displayName: String
    var emailOrHandle: String?
    var avatarURL: String?
    var oauthClientID: String?
    var isEnabled: Bool
    var createdAt: Double

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case displayName = "display_name"
        case emailOrHandle = "email_or_handle"
        case avatarURL = "avatar_url"
        case oauthClientID = "oauth_client_id"
        case isEnabled = "is_enabled"
        case createdAt = "created_at"
    }

    init(from model: Account) {
        self.id = model.id.uuidString
        self.provider = model.provider.rawValue
        self.displayName = model.displayName
        self.emailOrHandle = model.emailOrHandle
        self.avatarURL = model.avatarURL?.absoluteString
        self.oauthClientID = model.oauthClientID
        self.isEnabled = model.isEnabled
        self.createdAt = model.createdAt.timeIntervalSince1970.isFinite ? model.createdAt.timeIntervalSince1970 : 0
    }

    func toDomain() -> Account? {
        guard let uuid = UUID(uuidString: id),
              let provider = CalendarProvider(rawValue: provider) else {
            return nil
        }
        return Account(
            id: uuid,
            provider: provider,
            displayName: displayName,
            emailOrHandle: emailOrHandle,
            isEnabled: isEnabled,
            createdAt: Date(timeIntervalSince1970: createdAt.isFinite ? createdAt : 0),
            avatarURL: avatarURL.flatMap(URL.init(string:)),
            oauthClientID: oauthClientID
        )
    }
}

struct CalendarRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "calendars"

    var id: String
    var accountID: String
    var remoteID: String
    var title: String
    var colorID: String?
    var colorHex: String
    var accessRole: String
    var isVisible: Bool
    var isReadOnly: Bool
    var isPrimary: Bool
    var syncToken: String?

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case remoteID = "remote_id"
        case title
        case colorID = "color_id"
        case colorHex = "color_hex"
        case accessRole = "access_role"
        case isVisible = "is_visible"
        case isReadOnly = "is_read_only"
        case isPrimary = "is_primary"
        case syncToken = "sync_token"
    }

    init(from model: CalendarSource) {
        self.id = model.id.uuidString
        self.accountID = model.accountID.uuidString
        self.remoteID = model.remoteID
        self.title = model.title
        self.colorID = model.colorID
        self.colorHex = model.colorHex
        self.accessRole = model.accessRole.rawValue
        self.isVisible = model.isVisible
        self.isReadOnly = model.isReadOnly
        self.isPrimary = model.isPrimary
        self.syncToken = model.syncToken
    }

    func toDomain() -> CalendarSource? {
        guard let uuid = UUID(uuidString: id),
              let accountUUID = UUID(uuidString: accountID) else {
            return nil
        }
        return CalendarSource(
            id: uuid,
            accountID: accountUUID,
            remoteID: remoteID,
            title: title,
            colorHex: colorHex,
            isVisible: isVisible,
            isReadOnly: isReadOnly,
            isPrimary: isPrimary,
            syncToken: syncToken,
            colorID: colorID,
            accessRole: CalendarAccessRole(rawValue: accessRole) ?? .owner
        )
    }
}

struct EventRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "events"

    var id: String
    var calendarID: String
    var remoteID: String?
    var iCalUID: String?
    var title: String
    var notes: String?
    var location: String?
    var meetingURL: String?
    var startTimestamp: Double
    var endTimestamp: Double
    var timezoneID: String
    var isAllDay: Bool
    var rrule: String?
    var recurrenceEndTimestamp: Double?
    var exdatesJSON: String?
    var recurringMasterID: String?
    var recurrenceID: Double?
    var status: String
    var eventType: String
    var organizerEmail: String?
    var organizerName: String?
    var isOrganizer: Bool
    var guestsCanModify: Bool
    var guestsCanInviteOthers: Bool
    var guestsCanSeeOtherGuests: Bool
    var transparency: String
    var visibility: String
    var colorID: String?
    var conferenceJSON: String?
    var remindersJSON: String?
    var etag: String?
    var updatedAt: Double
    var isDirty: Bool

    enum CodingKeys: String, CodingKey {
        case id
        case calendarID = "calendar_id"
        case remoteID = "remote_id"
        case iCalUID = "ical_uid"
        case title
        case notes
        case location
        case meetingURL = "meeting_url"
        case startTimestamp = "start_timestamp"
        case endTimestamp = "end_timestamp"
        case timezoneID = "timezone_id"
        case isAllDay = "is_all_day"
        case rrule
        case recurrenceEndTimestamp = "recurrence_end_timestamp"
        case exdatesJSON = "exdates_json"
        case recurringMasterID = "recurring_master_id"
        case recurrenceID = "recurrence_id"
        case status
        case eventType = "event_type"
        case organizerEmail = "organizer_email"
        case organizerName = "organizer_name"
        case isOrganizer = "is_organizer"
        case guestsCanModify = "guests_can_modify"
        case guestsCanInviteOthers = "guests_can_invite_others"
        case guestsCanSeeOtherGuests = "guests_can_see_other_guests"
        case transparency
        case visibility
        case colorID = "color_id"
        case conferenceJSON = "conference_json"
        case remindersJSON = "reminders_json"
        case etag
        case updatedAt = "updated_at"
        case isDirty = "is_dirty"
    }

    init(from model: Event) {
        self.id = model.id.uuidString
        self.calendarID = model.calendarID.uuidString
        self.remoteID = model.remoteID
        self.iCalUID = model.iCalUID
        self.title = model.title
        self.notes = model.notes
        self.location = model.location
        self.meetingURL = model.meetingURL?.absoluteString
        self.startTimestamp = model.startDate.timeIntervalSince1970.isFinite ? model.startDate.timeIntervalSince1970 : 0
        self.endTimestamp = model.endDate.timeIntervalSince1970.isFinite ? model.endDate.timeIntervalSince1970 : self.startTimestamp
        self.timezoneID = model.timeZoneID
        self.isAllDay = model.isAllDay
        self.rrule = model.rrule
        if let end = model.recurrenceEndDate, end.timeIntervalSince1970.isFinite {
            self.recurrenceEndTimestamp = end.timeIntervalSince1970
        } else if model.rrule != nil,
                  let computed = RecurrenceEngine.computeRecurrenceEnd(master: model),
                  computed.timeIntervalSince1970.isFinite {
            self.recurrenceEndTimestamp = computed.timeIntervalSince1970
        } else {
            self.recurrenceEndTimestamp = nil
        }
        let finiteExdates = model.exdates.map(\.timeIntervalSince1970).filter(\.isFinite)
        if finiteExdates.isEmpty {
            self.exdatesJSON = nil
        } else if let data = try? JSONEncoder().encode(finiteExdates) {
            self.exdatesJSON = String(data: data, encoding: .utf8)
        } else {
            self.exdatesJSON = nil
        }
        self.recurringMasterID = model.recurringMasterID?.uuidString
        if let recID = model.recurrenceID, recID.timeIntervalSince1970.isFinite {
            self.recurrenceID = recID.timeIntervalSince1970
        } else {
            self.recurrenceID = nil
        }
        self.status = model.status.rawValue
        self.eventType = model.eventType.rawValue
        self.organizerEmail = model.organizerEmail
        self.organizerName = model.organizerName
        self.isOrganizer = model.isOrganizer
        self.guestsCanModify = model.guestsCanModify
        self.guestsCanInviteOthers = model.guestsCanInviteOthers
        self.guestsCanSeeOtherGuests = model.guestsCanSeeOtherGuests
        self.transparency = model.transparency.rawValue
        self.visibility = model.visibility.rawValue
        self.colorID = model.colorID
        self.conferenceJSON = model.conferenceJSON
        self.remindersJSON = model.remindersJSON
        self.etag = model.eTag
        self.updatedAt = model.updatedAt.timeIntervalSince1970.isFinite ? model.updatedAt.timeIntervalSince1970 : 0
        self.isDirty = model.isDirty
    }

    func toDomain() -> Event? {
        guard let uuid = UUID(uuidString: id),
              let calUUID = UUID(uuidString: calendarID),
              startTimestamp.isFinite,
              endTimestamp.isFinite else {
            return nil
        }
        let exdates: [Date]
        if let exdatesJSON,
           let data = exdatesJSON.data(using: .utf8),
           let timestamps = try? JSONDecoder().decode([Double].self, from: data) {
            exdates = timestamps.filter(\.isFinite).map { Date(timeIntervalSince1970: $0) }
        } else {
            exdates = []
        }

        return Event(
            id: uuid,
            calendarID: calUUID,
            remoteID: remoteID,
            iCalUID: iCalUID,
            title: title,
            notes: notes,
            location: location,
            meetingURL: meetingURL.flatMap(URL.init(string:)),
            startDate: Date(timeIntervalSince1970: startTimestamp),
            endDate: Date(timeIntervalSince1970: endTimestamp),
            timeZoneID: timezoneID,
            isAllDay: isAllDay,
            rrule: rrule,
            recurrenceEndDate: recurrenceEndTimestamp.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil },
            exdates: exdates,
            recurringMasterID: recurringMasterID.flatMap(UUID.init(uuidString:)),
            status: EventStatus(rawValue: status) ?? .confirmed,
            eventType: EventType(rawValue: eventType) ?? .default,
            eTag: etag,
            updatedAt: Date(timeIntervalSince1970: updatedAt.isFinite ? updatedAt : 0),
            isDirty: isDirty,
            recurrenceID: recurrenceID.flatMap { $0.isFinite ? Date(timeIntervalSince1970: $0) : nil },
            organizerEmail: organizerEmail,
            organizerName: organizerName,
            isOrganizer: isOrganizer,
            guestsCanModify: guestsCanModify,
            guestsCanInviteOthers: guestsCanInviteOthers,
            guestsCanSeeOtherGuests: guestsCanSeeOtherGuests,
            transparency: EventTransparency(rawValue: transparency) ?? .opaque,
            visibility: EventVisibility(rawValue: visibility) ?? .default,
            colorID: colorID,
            conferenceJSON: conferenceJSON,
            remindersJSON: remindersJSON
        )
    }
}

struct EventAttendeeRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "event_attendees"

    var eventID: String
    var email: String
    var displayName: String?
    var responseStatus: String
    var isOptional: Bool
    var isOrganizer: Bool
    var isSelf: Bool
    var comment: String?

    enum CodingKeys: String, CodingKey {
        case eventID = "event_id"
        case email
        case displayName = "display_name"
        case responseStatus = "response_status"
        case isOptional = "is_optional"
        case isOrganizer = "is_organizer"
        case isSelf = "is_self"
        case comment
    }

    init(from model: EventAttendee) {
        self.eventID = model.eventID.uuidString
        self.email = model.email
        self.displayName = model.displayName
        self.responseStatus = model.responseStatus.rawValue
        self.isOptional = model.isOptional
        self.isOrganizer = model.isOrganizer
        self.isSelf = model.isSelf
        self.comment = model.comment
    }

    func toDomain() -> EventAttendee? {
        guard let eventUUID = UUID(uuidString: eventID) else {
            return nil
        }
        return EventAttendee(
            eventID: eventUUID,
            email: email,
            displayName: displayName,
            responseStatus: AttendeeResponseStatus(rawValue: responseStatus) ?? .needsAction,
            isOptional: isOptional,
            isOrganizer: isOrganizer,
            isSelf: isSelf,
            comment: comment
        )
    }
}

struct RecentAttendeeRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "recent_attendees"

    var email: String
    var displayName: String?
    var lastSeenAt: Double
    var useCount: Int

    enum CodingKeys: String, CodingKey {
        case email
        case displayName = "display_name"
        case lastSeenAt = "last_seen_at"
        case useCount = "use_count"
    }

    init(from model: RecentAttendee) {
        self.email = model.email
        self.displayName = model.displayName
        self.lastSeenAt = model.lastSeenAt.timeIntervalSince1970.isFinite ? model.lastSeenAt.timeIntervalSince1970 : 0
        self.useCount = model.useCount
    }

    func toDomain() -> RecentAttendee {
        RecentAttendee(
            email: email,
            displayName: displayName,
            lastSeenAt: Date(timeIntervalSince1970: lastSeenAt.isFinite ? lastSeenAt : 0),
            useCount: useCount
        )
    }
}

struct PendingMutationRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "pending_mutations"

    var id: Int64?
    var accountID: String
    var entityType: String
    var entityID: String
    var operation: String
    var payloadJSON: String
    var retryCount: Int
    var createdAt: Double

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case entityType = "entity_type"
        case entityID = "entity_id"
        case operation
        case payloadJSON = "payload_json"
        case retryCount = "retry_count"
        case createdAt = "created_at"
    }

    init(from model: PendingMutation) {
        self.id = model.id
        self.accountID = model.accountID.uuidString
        self.entityType = model.entityType
        self.entityID = model.entityID.uuidString
        self.operation = model.operation.rawValue
        self.payloadJSON = model.payloadJSON
        self.retryCount = model.retryCount
        self.createdAt = model.createdAt.timeIntervalSince1970.isFinite ? model.createdAt.timeIntervalSince1970 : 0
    }

    func toDomain() -> PendingMutation? {
        guard let accountUUID = UUID(uuidString: accountID),
              let entityUUID = UUID(uuidString: entityID),
              let op = MutationOperation(rawValue: operation) else {
            return nil
        }
        return PendingMutation(
            id: id,
            accountID: accountUUID,
            entityType: entityType,
            entityID: entityUUID,
            operation: op,
            payloadJSON: payloadJSON,
            retryCount: retryCount,
            createdAt: Date(timeIntervalSince1970: createdAt.isFinite ? createdAt : 0)
        )
    }
}
