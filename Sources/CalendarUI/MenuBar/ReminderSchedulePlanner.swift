import CalendarCore
import Foundation

/// A single local reminder notification computed from an `EventOccurrence`.
public struct PlannedReminder: Identifiable, Hashable, Sendable {
    public let id: String
    public let eventID: UUID
    public let occurrenceStart: Date
    public let occurrenceEnd: Date
    public let offsetMinutes: Int
    public let fireDate: Date
    public let title: String
    public let body: String
    public let calendarID: UUID

    public init(
        id: String,
        eventID: UUID,
        occurrenceStart: Date,
        occurrenceEnd: Date,
        offsetMinutes: Int,
        fireDate: Date,
        title: String,
        body: String,
        calendarID: UUID
    ) {
        self.id = id
        self.eventID = eventID
        self.occurrenceStart = occurrenceStart
        self.occurrenceEnd = occurrenceEnd
        self.offsetMinutes = offsetMinutes
        self.fireDate = fireDate
        self.title = title
        self.body = body
        self.calendarID = calendarID
    }
}

/// Reconciliation delta between existing pending notification IDs and the latest planned schedule.
public struct ReminderScheduleDiff: Equatable, Sendable {
    public let toRemove: [String]
    public let toUpsert: [PlannedReminder]

    public init(toRemove: [String], toUpsert: [PlannedReminder]) {
        self.toRemove = toRemove
        self.toUpsert = toUpsert
    }
}

/// Pure, unit-testable planner for Milestone 1 local macOS notification banners
/// (`MENU_BAR_AND_NOTIFICATIONS.md` §3.1).
///
/// Enforces:
/// - Deterministic notification identifiers for deduplication across syncs & edits.
/// - Excludes cancelled, declined, all-day, and working-location events.
/// - Respects macOS's `64` pending local notification cap by keeping the soonest alerts.
public enum ReminderSchedulePlanner {
    public static let identifierPrefix = "takt.reminder."
    public static let maxPendingNotifications = 64
    public static let defaultOffsetMinutes = 10

    private struct RawRemindersPayload: Decodable {
        let useDefault: Bool?
        let overrides: [RawReminderOverride]?
    }

    private struct RawReminderOverride: Decodable {
        let method: String?
        let minutes: Int?
    }

    /// Computes a deterministic notification identifier for an occurrence and offset.
    public static func notificationIdentifier(
        eventID: UUID,
        occurrenceStart: Date,
        offsetMinutes: Int
    ) -> String {
        let epochSeconds = Int64(occurrenceStart.timeIntervalSince1970.rounded())
        return "\(identifierPrefix)\(eventID.uuidString).\(epochSeconds).\(offsetMinutes)"
    }

    /// Parses event-level reminder offsets (in minutes) from `Event.remindersJSON`.
    /// Returns an empty array when reminders are explicitly disabled (`useDefault: false` with no popup overrides).
    public static func reminderOffsetsMinutes(
        from remindersJSON: String?,
        defaultOffsetMinutes: Int = defaultOffsetMinutes
    ) -> [Int] {
        guard let raw = remindersJSON?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let data = raw.data(using: .utf8) else {
            return defaultOffsetMinutes >= 0 ? [defaultOffsetMinutes] : []
        }

        // Format 1: `[ICSReminder]` JSON array (`[{"method":"popup","minutes":15}]`) written by ICSParser / TaktAppController.
        if let array = try? JSONDecoder().decode([RawReminderOverride].self, from: data) {
            return popupOffsets(from: array)
        }

        // Format 2: Google-style `{useDefault, overrides}` JSON object.
        guard let payload = try? JSONDecoder().decode(RawRemindersPayload.self, from: data) else {
            return defaultOffsetMinutes >= 0 ? [defaultOffsetMinutes] : []
        }

        var offsets: Set<Int> = []
        let useDefault = payload.useDefault ?? true

        if let overrides = payload.overrides {
            offsets.formUnion(popupOffsets(from: overrides))
        }

        if useDefault, defaultOffsetMinutes >= 0, payload.overrides?.isEmpty ?? true {
            offsets.insert(defaultOffsetMinutes)
        }

        return offsets.sorted()
    }

    private static func popupOffsets(from entries: [RawReminderOverride]) -> [Int] {
        var offsets: Set<Int> = []
        for entry in entries {
            let method = entry.method?.lowercased() ?? "popup"
            // Only local popup/display notifications map to macOS banners.
            guard method == "popup" || method == "display" else { continue }
            guard let minutes = entry.minutes, minutes >= 0 else { continue }
            offsets.insert(minutes)
        }
        return offsets.sorted()
    }

    /// Builds the deduplicated, capped list of soonest future reminders.
    public static func plan(
        occurrences: [EventOccurrence],
        now: Date,
        defaultOffsetMinutes: Int = defaultOffsetMinutes,
        declinedEventIDs: Set<UUID> = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        visibleCalendarIDs: Set<UUID>? = nil,
        maxCount: Int = maxPendingNotifications,
        uses24HourTime: Bool = false,
        locale: Locale = Locale(identifier: "en_US_POSIX")
    ) -> [PlannedReminder] {
        let cap = max(0, min(maxCount, maxPendingNotifications))
        guard cap > 0 else { return [] }

        var seenIDs: Set<String> = []
        var planned: [PlannedReminder] = []

        for occurrence in occurrences {
            let event = occurrence.masterEvent
            guard event.status != .cancelled else { continue }
            guard !event.isAllDay else { continue }
            guard event.eventType != .workingLocation else { continue }
            guard occurrence.occurrenceEnd > now else { continue }

            if let visibleCalendarIDs, !visibleCalendarIDs.contains(event.calendarID) {
                continue
            }
            if isDeclined(
                eventID: event.id,
                declinedEventIDs: declinedEventIDs,
                attendeesByEventID: attendeesByEventID
            ) {
                continue
            }

            let offsets = reminderOffsetsMinutes(
                from: event.remindersJSON,
                defaultOffsetMinutes: defaultOffsetMinutes
            )
            let title = TaktMenuBarFormatter.sanitizedTitle(event.title)

            for offsetMinutes in offsets {
                let fireDate = occurrence.occurrenceStart.addingTimeInterval(-Double(offsetMinutes) * 60.0)
                guard fireDate > now else { continue }

                let identifier = notificationIdentifier(
                    eventID: event.id,
                    occurrenceStart: occurrence.occurrenceStart,
                    offsetMinutes: offsetMinutes
                )
                guard seenIDs.insert(identifier).inserted else { continue }

                let body = makeBody(
                    occurrence: occurrence,
                    offsetMinutes: offsetMinutes,
                    uses24HourTime: uses24HourTime,
                    locale: locale
                )

                planned.append(
                    PlannedReminder(
                        id: identifier,
                        eventID: event.id,
                        occurrenceStart: occurrence.occurrenceStart,
                        occurrenceEnd: occurrence.occurrenceEnd,
                        offsetMinutes: offsetMinutes,
                        fireDate: fireDate,
                        title: title,
                        body: body,
                        calendarID: event.calendarID
                    )
                )
            }
        }

        planned.sort { lhs, rhs in
            if lhs.fireDate != rhs.fireDate {
                return lhs.fireDate < rhs.fireDate
            }
            if lhs.occurrenceStart != rhs.occurrenceStart {
                return lhs.occurrenceStart < rhs.occurrenceStart
            }
            return lhs.id < rhs.id
        }

        return Array(planned.prefix(cap))
    }

    /// Computes removals and upserts to reconcile pending OS notifications after syncs or edits.
    /// Upserting all desired reminders ensures edited titles/bodies replace existing requests in place.
    public static func reconcile(
        existingPendingIDs: Set<String>,
        desired: [PlannedReminder]
    ) -> ReminderScheduleDiff {
        let desiredIDs = Set(desired.map(\.id))
        let toRemove = existingPendingIDs
            .filter { $0.hasPrefix(identifierPrefix) && !desiredIDs.contains($0) }
            .sorted()
        return ReminderScheduleDiff(toRemove: toRemove, toUpsert: desired)
    }

    private static func isDeclined(
        eventID: UUID,
        declinedEventIDs: Set<UUID>,
        attendeesByEventID: [UUID: [EventAttendee]]
    ) -> Bool {
        if declinedEventIDs.contains(eventID) {
            return true
        }
        if let attendees = attendeesByEventID[eventID],
           attendees.contains(where: { $0.isSelf && $0.responseStatus == .declined }) {
            return true
        }
        return false
    }

    private static func makeBody(
        occurrence: EventOccurrence,
        offsetMinutes: Int,
        uses24HourTime: Bool,
        locale: Locale
    ) -> String {
        let timeZone = TimeZone(identifier: occurrence.masterEvent.timeZoneID) ?? .current
        let formattedTime = TaktMenuBarFormatter.formatRowTime(
            occurrence: occurrence,
            uses24HourTime: uses24HourTime,
            timeZone: timeZone,
            locale: locale
        )
        if offsetMinutes == 0 {
            return "Starting now · \(formattedTime)"
        }
        return "Starts in \(offsetMinutes) min · \(formattedTime)"
    }
}
