import CalendarCore
import CalendarUI
import Foundation
import UserNotifications

/// Milestone 1 `UNUserNotificationCenter` wrapper for standard `.active` local reminder banners.
///
/// Strictly respects macOS Focus / Do Not Disturb (`interruptionLevel = .active`), uses
/// `UNNotificationSound.default`, deduplicates and caps pending requests (`<= 64`) via
/// `CalendarUI.ReminderSchedulePlanner`, and provides a click-to-open-event hook.
///
/// Actionable notification buttons (`Join Meeting` / `Snooze`) and opt-in `.timeSensitive`
/// alerts belong to Milestone 2 (`MENU_BAR_AND_NOTIFICATIONS.md` §3.2).
@MainActor
public final class NotificationScheduler: NSObject, UNUserNotificationCenterDelegate {
    private nonisolated static let eventIDUserInfoKey = "takt.eventID"
    private nonisolated static let occurrenceStartUserInfoKey = "takt.occurrenceStart"
    private nonisolated static let minValidEpoch: TimeInterval = -2_208_988_800 // 1900-01-01T00:00:00Z
    private nonisolated static let maxValidEpoch: TimeInterval = 7_258_118_400 // 2200-01-01T00:00:00Z

    private let centerProvider: () -> UNUserNotificationCenter?
    private var reconcileGeneration: UInt64 = 0
    public var onOpenEvent: ((UUID, Date?) -> Void)?

    public init(
        center: UNUserNotificationCenter? = nil,
        onOpenEvent: ((UUID, Date?) -> Void)? = nil
    ) {
        if let center {
            self.centerProvider = { center }
        } else {
            // Guard against `UNUserNotificationCenter.current()` throwing when run unbundled via `swift run`.
            self.centerProvider = {
                guard Bundle.main.bundleURL.pathExtension.lowercased() == "app",
                      Bundle.main.bundleIdentifier != nil else {
                    return nil
                }
                return UNUserNotificationCenter.current()
            }
        }
        self.onOpenEvent = onOpenEvent
        super.init()
    }

    /// Assigns this scheduler as the notification center delegate for foreground display & click routing.
    public func installDelegate() {
        centerProvider()?.delegate = self
    }

    /// Requests standard alert + sound notification authorization only when `.notDetermined`.
    /// Returns `true` if already authorized, and `false` if denied/unavailable without re-prompting.
    public func requestAuthorization() async -> Bool {
        guard let center = centerProvider() else { return false }
        let status = await authorizationStatus(from: center)
        switch status {
        case .authorized, .provisional:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound])
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    /// Reconciles pending local reminders against the latest `EventOccurrence` snapshot.
    public func reconcileReminders(
        occurrences: [EventOccurrence],
        now: Date = Date(),
        defaultOffsetMinutes: Int = ReminderSchedulePlanner.defaultOffsetMinutes,
        declinedEventIDs: Set<UUID> = [],
        attendeesByEventID: [UUID: [EventAttendee]] = [:],
        visibleCalendarIDs: Set<UUID>? = nil,
        uses24HourTime: Bool = false
    ) async {
        reconcileGeneration &+= 1
        let generation = reconcileGeneration

        guard let center = centerProvider() else { return }
        let status = await authorizationStatus(from: center)
        guard generation == reconcileGeneration, !Task.isCancelled else { return }
        guard status == .authorized || status == .provisional else {
            return
        }

        let desired = ReminderSchedulePlanner.plan(
            occurrences: occurrences,
            now: now,
            defaultOffsetMinutes: defaultOffsetMinutes,
            declinedEventIDs: declinedEventIDs,
            attendeesByEventID: attendeesByEventID,
            visibleCalendarIDs: visibleCalendarIDs,
            uses24HourTime: uses24HourTime
        )

        let existingIDs = Set(await pendingRequestIdentifiers(from: center))
        guard generation == reconcileGeneration, !Task.isCancelled else { return }

        let diff = ReminderSchedulePlanner.reconcile(
            existingPendingIDs: existingIDs,
            desired: desired
        )

        if !diff.toRemove.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: diff.toRemove)
        }

        for reminder in diff.toUpsert {
            guard generation == reconcileGeneration, !Task.isCancelled else { return }
            guard let request = makeNotificationRequest(for: reminder) else { continue }
            do {
                try await center.add(request)
            } catch {
                // Keep scheduling remaining reminders if one request fails validation.
                continue
            }
        }
    }

    /// Removes all pending Takt reminder notifications (e.g., on reset/factory wipe).
    public func removeAllTaktReminders() async {
        guard let center = centerProvider() else { return }
        let ids = await pendingRequestIdentifiers(from: center)
            .filter { $0.hasPrefix(ReminderSchedulePlanner.identifierPrefix) }
        if !ids.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: ids)
        }
    }

    /// Removes pending reminders belonging to specific events (e.g., on account disconnect).
    public func removeReminders(forEventIDs eventIDs: Set<UUID>) async {
        guard !eventIDs.isEmpty, let center = centerProvider() else { return }
        let prefixes = eventIDs.map { "\(ReminderSchedulePlanner.identifierPrefix)\($0.uuidString)." }
        let matching = await pendingRequestIdentifiers(from: center).filter { id in
            prefixes.contains { id.hasPrefix($0) }
        }
        if !matching.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: matching)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let eventIDString = (userInfo[Self.eventIDUserInfoKey] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTimestamp = userInfo[Self.occurrenceStartUserInfoKey] as? TimeInterval

        if let eventIDString, let eventID = UUID(uuidString: eventIDString) {
            let occurrenceDate: Date?
            if let timestamp = rawTimestamp,
               timestamp.isFinite,
               timestamp >= Self.minValidEpoch,
               timestamp <= Self.maxValidEpoch {
                occurrenceDate = Date(timeIntervalSince1970: timestamp)
            } else {
                occurrenceDate = nil
            }
            Task { @MainActor [weak self] in
                self?.onOpenEvent?(eventID, occurrenceDate)
            }
        }
        completionHandler()
    }

    // MARK: - Helpers

    private func makeNotificationRequest(for reminder: PlannedReminder) -> UNNotificationRequest? {
        let fireEpoch = reminder.fireDate.timeIntervalSince1970
        guard fireEpoch.isFinite,
              fireEpoch >= Self.minValidEpoch,
              fireEpoch <= Self.maxValidEpoch else {
            return nil
        }

        var calendar = Calendar.current
        calendar.timeZone = .current
        var components = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: reminder.fireDate
        )
        guard components.year != nil,
              components.month != nil,
              components.day != nil,
              components.hour != nil,
              components.minute != nil,
              components.second != nil else {
            return nil
        }
        components.timeZone = calendar.timeZone

        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        content.interruptionLevel = .active
        var info: [AnyHashable: Any] = [
            Self.eventIDUserInfoKey: reminder.eventID.uuidString
        ]
        let occEpoch = reminder.occurrenceStart.timeIntervalSince1970
        if occEpoch.isFinite, occEpoch >= Self.minValidEpoch, occEpoch <= Self.maxValidEpoch {
            info[Self.occurrenceStartUserInfoKey] = occEpoch
        }
        content.userInfo = info

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        return UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger)
    }

    private func authorizationStatus(from center: UNUserNotificationCenter) async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private func pendingRequestIdentifiers(from center: UNUserNotificationCenter) async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests.map(\.identifier))
            }
        }
    }
}
