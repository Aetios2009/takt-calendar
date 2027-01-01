import Foundation
import CalendarCore
import GRDB

struct AccountRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "accounts"

    var id: String
    var provider: String
    var displayName: String
    var emailOrHandle: String?
    var isEnabled: Bool
    var createdAt: Double

    enum CodingKeys: String, CodingKey {
        case id
        case provider
        case displayName = "display_name"
        case emailOrHandle = "email_or_handle"
        case isEnabled = "is_enabled"
        case createdAt = "created_at"
    }

    init(from model: Account) {
        self.id = model.id.uuidString
        self.provider = model.provider.rawValue
        self.displayName = model.displayName
        self.emailOrHandle = model.emailOrHandle
        self.isEnabled = model.isEnabled
        self.createdAt = model.createdAt.timeIntervalSince1970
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
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }
}

struct CalendarRecord: Codable, FetchableRecord, PersistableRecord, Sendable {
    static let databaseTableName = "calendars"

    var id: String
    var accountID: String
    var remoteID: String
    var title: String
    var colorHex: String
    var isVisible: Bool
    var isReadOnly: Bool
    var isPrimary: Bool
    var syncToken: String?

    enum CodingKeys: String, CodingKey {
        case id
        case accountID = "account_id"
        case remoteID = "remote_id"
        case title
        case colorHex = "color_hex"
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
        self.colorHex = model.colorHex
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
            syncToken: syncToken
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
    var status: String
    var eventType: String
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
        case status
        case eventType = "event_type"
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
        self.startTimestamp = model.startDate.timeIntervalSince1970
        self.endTimestamp = model.endDate.timeIntervalSince1970
        self.timezoneID = model.timeZoneID
        self.isAllDay = model.isAllDay
        self.rrule = model.rrule
        if let end = model.recurrenceEndDate {
            self.recurrenceEndTimestamp = end.timeIntervalSince1970
        } else if model.rrule != nil {
            self.recurrenceEndTimestamp = RecurrenceEngine.computeRecurrenceEnd(master: model)?.timeIntervalSince1970
        } else {
            self.recurrenceEndTimestamp = nil
        }
        if model.exdates.isEmpty {
            self.exdatesJSON = nil
        } else if let data = try? JSONEncoder().encode(model.exdates.map(\.timeIntervalSince1970)) {
            self.exdatesJSON = String(data: data, encoding: .utf8)
        } else {
            self.exdatesJSON = nil
        }
        self.recurringMasterID = model.recurringMasterID?.uuidString
        self.status = model.status.rawValue
        self.eventType = model.eventType.rawValue
        self.etag = model.eTag
        self.updatedAt = model.updatedAt.timeIntervalSince1970
        self.isDirty = model.isDirty
    }

    func toDomain() -> Event? {
        guard let uuid = UUID(uuidString: id),
              let calUUID = UUID(uuidString: calendarID) else {
            return nil
        }
        let exdates: [Date]
        if let exdatesJSON,
           let data = exdatesJSON.data(using: .utf8),
           let timestamps = try? JSONDecoder().decode([Double].self, from: data) {
            exdates = timestamps.map { Date(timeIntervalSince1970: $0) }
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
            recurrenceEndDate: recurrenceEndTimestamp.map { Date(timeIntervalSince1970: $0) },
            exdates: exdates,
            recurringMasterID: recurringMasterID.flatMap(UUID.init(uuidString:)),
            status: EventStatus(rawValue: status) ?? .confirmed,
            eventType: EventType(rawValue: eventType) ?? .default,
            eTag: etag,
            updatedAt: Date(timeIntervalSince1970: updatedAt),
            isDirty: isDirty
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
        self.createdAt = model.createdAt.timeIntervalSince1970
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
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }
}
