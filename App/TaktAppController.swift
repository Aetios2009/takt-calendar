import AppKit
import CalendarCore
import CalendarStorage
import CalendarSync
import CalendarUI
import Foundation
import Observation
import Security
import UniformTypeIdentifiers

/// Central Milestone 1 app controller wiring `EventStore`, `KeychainStore`,
/// `GoogleOAuthClient`, `NetworkPathMonitor`, `SyncCoordinator`,
/// `NotificationScheduler`, and `TaktMenuBarController` into `CalendarAppState`.
@Observable
@MainActor
final class TaktAppController: CalendarUIActionDelegate {
    let state: CalendarAppState
    let eventStore: EventStore
    let keychainStore: any KeychainStoreProtocol
    let oauthClient: GoogleOAuthClient
    let networkMonitor: NetworkPathMonitor
    let logBuffer: RedactedLogBuffer
    let coordinator: SyncCoordinator
    let notificationScheduler: NotificationScheduler
    let menuBarController: TaktMenuBarController

    var welcomeAuthState: WelcomeAuthState = .idle
    var attendeesByEventID: [UUID: [EventAttendee]] = [:]
    var isSyncingFeedback = false
    var statusBannerMessage: String?

    var openMainWindowHandler: (() -> Void)?
    var openSettingsHandler: (() -> Void)?

    private var cachedBYOConfig: GoogleOAuthClientConfig?
    private let injectedClientConfig: GoogleOAuthClientConfig?
    private var hasStarted = false
    private var lastObservedRange: DateInterval?
    private var lastObservedCalendarIDs: Set<UUID>?

    @ObservationIgnored private var logStreamTask: Task<Void, Never>?
    @ObservationIgnored private var networkStreamTask: Task<Void, Never>?
    @ObservationIgnored private var coordinatorStreamTask: Task<Void, Never>?
    @ObservationIgnored private var occurrenceObservationTask: Task<Void, Never>?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var reminderTask: Task<Void, Never>?

    init() {
        let preferences = TaktPreferences.load()
        let initialState = CalendarAppState(
            preferences: preferences,
            systemColorSchemeIsDark: Self.isSystemDarkAppearance()
        )
        self.state = initialState

        let databaseManager: DatabaseManager
        do {
            let dbURL = try DatabaseManager.defaultDatabaseURL()
            databaseManager = try DatabaseManager(path: dbURL.path)
        } catch {
            // Fallback only if Application Support is unavailable
            // swiftlint:disable:next force_try
            databaseManager = try! DatabaseManager(inMemory: true)
        }

        let store = EventStore(databaseManager: databaseManager)
        let keychain = KeychainStore()
        let logs = RedactedLogBuffer(capacity: 500)
        let oauth = GoogleOAuthClient(logSink: logs)
        let netMonitor = NetworkPathMonitor()
        let injectedConfig = Self.loadInjectedClientConfig()

        self.eventStore = store
        self.keychainStore = keychain
        self.logBuffer = logs
        self.oauthClient = oauth
        self.networkMonitor = netMonitor
        self.injectedClientConfig = injectedConfig
        self.cachedBYOConfig = Self.loadBYOConfigFromKeychain()
        self.coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth,
            networkMonitor: netMonitor,
            logBuffer: logs,
            defaultClientConfig: injectedConfig,
            reconnectSettleDelay: .seconds(2)
        )

        self.notificationScheduler = NotificationScheduler()
        self.menuBarController = TaktMenuBarController(state: initialState)
        self.state.isOnline = netMonitor.currentState.isSatisfied

        configureCollaborators()
    }

    deinit {
        logStreamTask?.cancel()
        networkStreamTask?.cancel()
        coordinatorStreamTask?.cancel()
        occurrenceObservationTask?.cancel()
        reminderTask?.cancel()
        appearanceObservation?.invalidate()
    }

    private func configureCollaborators() {
        menuBarController.actionDelegate = self
        notificationScheduler.onOpenEvent = { [weak self] eventID, occurrenceDate in
            guard let self else { return }
            self.focusEvent(eventID: eventID, occurrenceDate: occurrenceDate)
        }
    }

    /// Starts background observers, notification delegate, menu bar companion, and initial DB load.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true

        notificationScheduler.installDelegate()
        menuBarController.start()
        observeSystemAppearance()
        startEventStreams()

        Task {
            await coordinator.startMonitoringNetwork()
            await reloadMetadataAndRefreshOccurrences()
            if !state.accounts.isEmpty {
                _ = await notificationScheduler.requestAuthorization()
                await reconcileReminders()
                _ = await coordinator.syncAllAccounts()
            }
        }
    }

    func handleWindowVisibilityChanged(hasVisibleWindows: Bool) {
        menuBarController.applyDockPolicy(hasVisibleWindows: hasVisibleWindows)
    }

    /// Ensures the reactive occurrence stream matches the latest `visibleDateRange` and `visibleCalendarIDs`.
    func syncOccurrenceWindowIfNeeded() {
        let range = state.visibleDateRange
        let ids = state.visibleCalendarIDs
        guard range != lastObservedRange || ids != lastObservedCalendarIDs else { return }
        restartOccurrenceObservation()
    }

    /// Computes the union of the active visible range and an upcoming 14-day window so the
    /// Menu Bar countdown and local reminders remain live while browsing past/future months.
    private func effectiveQueryWindow() -> DateInterval {
        let now = Date()
        let cal = Calendar.current
        let upcomingStart = cal.date(byAdding: .hour, value: -2, to: now) ?? now.addingTimeInterval(-7_200)
        let upcomingEnd = cal.date(byAdding: .day, value: 14, to: now) ?? now.addingTimeInterval(14 * 86_400)
        let start = min(state.visibleDateRange.start, upcomingStart)
        let end = max(state.visibleDateRange.end, upcomingEnd)
        return DateInterval(start: start, end: end)
    }

    // MARK: - Observers

    private func observeSystemAppearance() {
        appearanceObservation = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.state.systemColorSchemeIsDark = Self.isSystemDarkAppearance()
            }
        }
    }

    private func startEventStreams() {
        networkStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.networkMonitor.stateUpdates()
            for await pathState in stream {
                if Task.isCancelled { break }
                self.state.isOnline = pathState.isSatisfied
                self.updateOverallSyncStatus()
            }
        }

        coordinatorStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.coordinator.stateChanges()
            for await _ in stream {
                if Task.isCancelled { break }
                await self.reloadMetadataAndRefreshOccurrences()
            }
        }
    }

    private func restartOccurrenceObservation() {
        occurrenceObservationTask?.cancel()
        let visibleRange = state.visibleDateRange
        let visibleIDs = state.visibleCalendarIDs
        lastObservedRange = visibleRange
        lastObservedCalendarIDs = visibleIDs

        let queryWindow = effectiveQueryWindow()
        let calendarFilter: Set<UUID>? = visibleIDs.isEmpty ? Set<UUID>() : visibleIDs

        occurrenceObservationTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.eventStore.observeOccurrences(in: queryWindow, calendarIDs: calendarFilter)
            do {
                for try await items in stream {
                    if Task.isCancelled { break }
                    self.applyLoadedOccurrences(items)
                }
            } catch {
                self.logBuffer.log(
                    RedactedLogEntry(
                        level: .error,
                        category: .storage,
                        message: "Occurrence observation failed"
                    )
                )
            }
        }
    }

    private func applyLoadedOccurrences(_ items: [EventOccurrence]) {
        state.occurrences = items
        menuBarController.refresh()
        scheduleAttendeeAndReminderRefresh(for: items)
    }

    private func scheduleAttendeeAndReminderRefresh(for items: [EventOccurrence]) {
        reminderTask?.cancel()
        let uniqueEventIDs = Array(Set(items.map(\.masterEvent.id)))
        reminderTask = Task { [weak self] in
            guard let self else { return }
            var map: [UUID: [EventAttendee]] = [:]
            for eventID in uniqueEventIDs {
                if Task.isCancelled { return }
                if let attendees = try? await self.eventStore.fetchAttendees(forEventID: eventID),
                   !attendees.isEmpty {
                    map[eventID] = attendees
                }
            }
            if Task.isCancelled { return }
            self.attendeesByEventID = map
            await self.reconcileReminders(occurrences: items, attendeesByEventID: map)
        }
    }

    private func reconcileReminders(
        occurrences: [EventOccurrence]? = nil,
        attendeesByEventID: [UUID: [EventAttendee]]? = nil
    ) async {
        let items = occurrences ?? state.occurrences
        let attendees = attendeesByEventID ?? self.attendeesByEventID
        let declinedIDs = Set(
            items.compactMap { occ -> UUID? in
                let list = attendees[occ.masterEvent.id] ?? []
                if list.contains(where: { $0.isSelf && $0.responseStatus == .declined }) {
                    return occ.masterEvent.id
                }
                return nil
            }
        )
        await notificationScheduler.reconcileReminders(
            occurrences: items,
            now: Date(),
            defaultOffsetMinutes: state.preferences.defaultReminderMinutes,
            declinedEventIDs: declinedIDs,
            attendeesByEventID: attendees,
            visibleCalendarIDs: state.visibleCalendarIDs,
            uses24HourTime: state.effectiveUses24HourTime
        )
    }

    // MARK: - Reloading Metadata

    func reloadMetadataAndRefreshOccurrences() async {
        do {
            let accounts = try await eventStore.fetchAccounts()
            let calendars = try await eventStore.fetchCalendars().sorted { lhs, rhs in
                if lhs.accountID != rhs.accountID {
                    let lhsProvider = accounts.first { $0.id == lhs.accountID }?.provider
                    let rhsProvider = accounts.first { $0.id == rhs.accountID }?.provider
                    if lhsProvider != rhsProvider {
                        return lhsProvider == .google
                    }
                    return lhs.accountID.uuidString < rhs.accountID.uuidString
                }
                if lhs.isPrimary != rhs.isPrimary {
                    return lhs.isPrimary && !rhs.isPrimary
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }

            state.accounts = accounts
            state.calendars = calendars
            if state.isolatedCalendarID == nil {
                state.visibleCalendarIDs = Set(calendars.filter(\.isVisible).map(\.id))
            } else if let isolated = state.isolatedCalendarID, !calendars.contains(where: { $0.id == isolated }) {
                state.isolatedCalendarID = nil
                state.visibleCalendarIDs = Set(calendars.filter(\.isVisible).map(\.id))
            }

            await refreshSyncSummaries()
            restartOccurrenceObservation()
            menuBarController.refresh()
        } catch {
            logBuffer.log(
                RedactedLogEntry(
                    level: .error,
                    category: .storage,
                    message: "Failed to reload accounts and calendars"
                )
            )
        }
    }

    private func refreshSyncSummaries() async {
        let states = await coordinator.snapshotStates()
        var summaries: [UUID: AccountSyncSummary] = [:]
        var totalPending = 0

        for item in states {
            let pending = (try? await eventStore.countPendingMutations(accountID: item.accountID)) ?? item.pendingMutationCount
            totalPending += pending
            summaries[item.accountID] = AccountSyncSummary(
                accountID: item.accountID,
                isSyncing: item.isSyncing,
                needsReauth: item.needsReauth,
                lastSuccessfulSync: item.lastSuccessfulSync,
                backoffSeconds: item.backoffSeconds,
                lastErrorSummary: item.lastErrorSummary,
                pendingMutationCount: pending
            )
        }

        for account in state.accounts where summaries[account.id] == nil {
            let pending = (try? await eventStore.countPendingMutations(accountID: account.id)) ?? 0
            totalPending += pending
            summaries[account.id] = AccountSyncSummary(accountID: account.id, pendingMutationCount: pending)
        }

        state.accountSyncSummaries = summaries
        state.pendingMutationCount = totalPending

        let rawConflicts = await coordinator.snapshotConflicts()
        state.conflicts = rawConflicts.map {
            SyncConflictSummary(
                id: $0.id,
                accountID: $0.accountID,
                calendarID: $0.calendarID,
                eventID: $0.eventID,
                eventTitle: $0.eventTitle,
                detectedAt: $0.detectedAt
            )
        }

        updateOverallSyncStatus()
    }

    private func updateOverallSyncStatus() {
        if !state.isOnline {
            state.syncStatus = .offline
        } else if state.accountSyncSummaries.values.contains(where: \.needsReauth) {
            state.syncStatus = .needsReauth
        } else if state.accountSyncSummaries.values.contains(where: \.isSyncing) {
            state.syncStatus = .syncing
        } else if let err = state.accountSyncSummaries.values.compactMap(\.lastErrorSummary).first {
            state.syncStatus = .error(err)
        } else {
            state.syncStatus = .idle
        }
    }

    // MARK: - OAuth Config Resolution (Built-In -> Keychain BYO -> Local Dev File)

    func resolveClientConfig() -> GoogleOAuthClientConfig? {
        if let injectedClientConfig {
            return injectedClientConfig
        }
        if let cachedBYOConfig {
            return cachedBYOConfig
        }
        for account in state.accounts where account.provider == .google {
            if let tokens = try? keychainStore.loadTokens(for: account.id),
               let config = tokens.clientConfig {
                return config
            }
        }
        let devURL = GoogleOAuthClientConfig.defaultLocalSecretsURL()
        if FileManager.default.fileExists(atPath: devURL.path),
           let devConfig = try? GoogleOAuthClient.loadClientConfig(from: devURL) {
            return devConfig
        }
        return nil
    }

    func importBYOClientJSON(from url: URL) {
        do {
            let config = try GoogleOAuthClient.loadClientConfig(from: url)
            cachedBYOConfig = config
            Self.saveBYOConfigToKeychain(config)
            welcomeAuthState = .idle
            logBuffer.log(
                RedactedLogEntry(
                    category: .oauth,
                    message: "Imported BYO OAuth client config",
                    metadata: ["client": config.redactedSummary]
                )
            )
        } catch {
            welcomeAuthState = .error("Invalid client_secret.json file.")
            logBuffer.log(
                RedactedLogEntry(
                    level: .error,
                    category: .oauth,
                    message: "Failed to parse imported BYO client config"
                )
            )
        }
    }

    func saveBYOClientCredentials(clientID: String, clientSecret: String) {
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        let config = GoogleOAuthClientConfig(clientID: trimmedID, clientSecret: trimmedSecret)
        cachedBYOConfig = config
        Self.saveBYOConfigToKeychain(config)
        welcomeAuthState = .idle
        logBuffer.log(
            RedactedLogEntry(
                category: .oauth,
                message: "Saved custom OAuth client credentials to Keychain",
                metadata: ["client": config.redactedSummary]
            )
        )
    }

    func selectBYOOAuthFileWithPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import Google Desktop OAuth client_secret.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importBYOClientJSON(from: url)
    }

    private static func loadInjectedClientConfig() -> GoogleOAuthClientConfig? {
        guard let rawID = Bundle.main.object(forInfoDictionaryKey: "TAKTGoogleOAuthClientID") as? String,
              let rawSecret = Bundle.main.object(forInfoDictionaryKey: "TAKTGoogleOAuthClientSecret") as? String else {
            return nil
        }
        let clientID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty, !clientSecret.isEmpty, !clientID.hasPrefix("$("), !clientSecret.hasPrefix("$(") else {
            return nil
        }
        return GoogleOAuthClientConfig(clientID: clientID, clientSecret: clientSecret)
    }

    var oauthClientSourceLabel: String {
        if injectedClientConfig != nil {
            return "Status: Built-in Takt OAuth client"
        }
        if cachedBYOConfig != nil {
            return "Status: Custom OAuth client configured"
        }
        let devURL = GoogleOAuthClientConfig.defaultLocalSecretsURL()
        if FileManager.default.fileExists(atPath: devURL.path),
           (try? GoogleOAuthClient.loadClientConfig(from: devURL)) != nil {
            return "Status: Local client_secret.json configured"
        }
        return "Status: No OAuth client configured"
    }

    func clearBYOClientConfig() {
        cachedBYOConfig = nil
        Self.deleteBYOConfigFromKeychain()
        welcomeAuthState = .idle
        logBuffer.log(
            RedactedLogEntry(
                category: .oauth,
                message: "Cleared custom BYO OAuth client config from Keychain"
            )
        )
    }

    private static let byoKeychainService = "com.aetios2009.takt.oauth.byo"
    private static let byoKeychainAccount = "default"

    private static func deleteBYOConfigFromKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: byoKeychainService,
            kSecAttrAccount as String: byoKeychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func saveBYOConfigToKeychain(_ config: GoogleOAuthClientConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: byoKeychainService,
            kSecAttrAccount as String: byoKeychainAccount
        ]
        let status = SecItemAdd(query.merging([kSecValueData as String: data]) { $1 } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
    }

    private static func loadBYOConfigFromKeychain() -> GoogleOAuthClientConfig? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: byoKeychainService,
            kSecAttrAccount as String: byoKeychainAccount,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(GoogleOAuthClientConfig.self, from: data)
    }

    // MARK: - Event Helpers

    private func focusEvent(eventID: UUID, occurrenceDate: Date?) {
        openMainWindow()
        if let occurrenceDate {
            state.selectedDate = occurrenceDate
            state.recomputeVisibleDateRange()
            restartOccurrenceObservation()
        }
        state.presentEvent(id: eventID)
    }

    private func mapScope(_ scope: RecurrenceEditScopeOption) -> RecurrenceEditScope {
        switch scope {
        case .this: return .this
        case .thisAndFollowing: return .thisAndFollowing
        case .all: return .all
        }
    }

    private func mapSendUpdates(_ pref: SendUpdatesPreference) -> GoogleSendUpdates {
        switch pref {
        case .none: return .none
        case .all: return .all
        case .externalOnly: return .externalOnly
        }
    }

    private func remindersJSON(for minutes: Int?) -> String? {
        guard let minutes else { return nil }
        let items = [ICSReminder(method: "popup", minutes: minutes)]
        guard let data = try? JSONEncoder().encode(items) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func ensureLocalAccount() async throws -> Account {
        if let existing = state.accounts.first(where: { $0.provider == .local }) {
            return existing
        }
        let accounts = try await eventStore.fetchAccounts()
        if let existing = accounts.first(where: { $0.provider == .local }) {
            return existing
        }
        let local = Account(provider: .local, displayName: "Local")
        try await eventStore.saveAccount(local)
        return local
    }

    private func persistEventChange(
        event: Event,
        calendar: CalendarSource,
        attendees: [EventAttendee]?,
        operation: MutationOperation,
        recurrenceScope: RecurrenceEditScope,
        sendUpdates: GoogleSendUpdates,
        occurrenceOriginalStart: Date? = nil,
        requestGoogleMeet: Bool = false
    ) async throws {
        let account: Account?
        if let cached = state.accounts.first(where: { $0.id == calendar.accountID }) {
            account = cached
        } else {
            account = (try? await eventStore.fetchAccounts())?.first { $0.id == calendar.accountID }
        }
        if account?.provider == .local {
            switch operation {
            case .create, .update:
                var clean = event
                clean.isDirty = false
                clean.updatedAt = Date()
                try await eventStore.upsertEvents([clean])
                if let attendees {
                    try await eventStore.replaceAttendees(attendees, forEventID: clean.id)
                }
            case .delete:
                try await eventStore.deleteEvent(id: event.id)
            }
            return
        }

        let payload = PendingMutationPayload(
            calendarID: calendar.id,
            remoteID: event.remoteID,
            expectedETag: event.eTag,
            sendUpdates: sendUpdates,
            recurrenceScope: recurrenceScope,
            splitStartDate: recurrenceScope == .thisAndFollowing ? event.startDate : nil,
            occurrenceOriginalStart: occurrenceOriginalStart ?? event.recurrenceID ?? event.startDate,
            eventSnapshot: event,
            attendees: attendees,
            requestGoogleMeet: requestGoogleMeet
        )
        try await coordinator.enqueueEventMutation(
            accountID: calendar.accountID,
            event: event,
            operation: operation,
            payload: payload,
            flushImmediately: true
        )
    }

    // MARK: - CalendarUIActionDelegate: Event Actions

    func saveEvent(
        draft: EventDraft,
        recurrenceScope: RecurrenceEditScopeOption,
        sendUpdates: SendUpdatesPreference
    ) {
        Task {
            do {
                guard let calendar = try await eventStore.fetchCalendar(id: draft.calendarID) else { return }
                let existing: Event?
                if let existingID = draft.existingEventID {
                    existing = try await eventStore.fetchEvent(id: existingID)
                } else {
                    existing = nil
                }

                let eventID = existing?.id ?? UUID()
                let isRecurring = existing?.rrule != nil || existing?.recurringMasterID != nil || draft.rrule != nil
                let effectiveScope = isRecurring ? mapScope(recurrenceScope) : .all
                let normalizedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let finalEnd = draft.endDate > draft.startDate ? draft.endDate : draft.startDate.addingTimeInterval(1_800)

                let updatedEvent = Event(
                    id: eventID,
                    calendarID: calendar.id,
                    remoteID: existing?.remoteID,
                    iCalUID: existing?.iCalUID,
                    title: normalizedTitle.isEmpty ? "(No title)" : normalizedTitle,
                    notes: draft.notes.isEmpty ? nil : draft.notes,
                    location: draft.location.isEmpty ? nil : draft.location,
                    meetingURL: draft.meetingURL ?? MeetingLinkExtractor.extractURL(location: draft.location, notes: draft.notes),
                    startDate: draft.startDate,
                    endDate: finalEnd,
                    timeZoneID: draft.timeZoneID,
                    isAllDay: draft.isAllDay,
                    rrule: draft.rrule?.isEmpty == true ? nil : draft.rrule,
                    recurrenceEndDate: existing?.recurrenceEndDate,
                    exdates: existing?.exdates ?? [],
                    recurringMasterID: existing?.recurringMasterID,
                    status: existing?.status ?? .confirmed,
                    eventType: existing?.eventType ?? .default,
                    eTag: existing?.eTag,
                    updatedAt: Date(),
                    isDirty: true,
                    recurrenceID: existing?.recurrenceID,
                    organizerEmail: existing?.organizerEmail,
                    organizerName: existing?.organizerName,
                    isOrganizer: existing?.isOrganizer ?? true,
                    guestsCanModify: existing?.guestsCanModify ?? false,
                    guestsCanInviteOthers: existing?.guestsCanInviteOthers ?? true,
                    guestsCanSeeOtherGuests: existing?.guestsCanSeeOtherGuests ?? true,
                    transparency: draft.transparency,
                    visibility: draft.visibility,
                    colorID: draft.colorID,
                    conferenceJSON: existing?.conferenceJSON,
                    remindersJSON: remindersJSON(for: draft.reminderMinutes) ?? existing?.remindersJSON
                )

                let normalizedAttendees = draft.attendees.map {
                    EventAttendee(
                        eventID: eventID,
                        email: $0.email,
                        displayName: $0.displayName,
                        responseStatus: $0.responseStatus,
                        isOptional: $0.isOptional,
                        isOrganizer: $0.isOrganizer,
                        isSelf: $0.isSelf
                    )
                }

                try await persistEventChange(
                    event: updatedEvent,
                    calendar: calendar,
                    attendees: normalizedAttendees,
                    operation: existing == nil ? .create : .update,
                    recurrenceScope: effectiveScope,
                    sendUpdates: mapSendUpdates(sendUpdates),
                    occurrenceOriginalStart: existing?.recurrenceID ?? draft.startDate,
                    requestGoogleMeet: draft.requestGoogleMeet
                )

                state.selectedEventID = eventID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to save event")
                )
            }
        }
    }

    func deleteEvent(
        eventID: UUID,
        recurrenceScope: RecurrenceEditScopeOption,
        sendUpdates: SendUpdatesPreference
    ) {
        Task {
            do {
                guard let event = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: event.calendarID) else {
                    return
                }
                let isRecurring = event.rrule != nil || event.recurringMasterID != nil
                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: nil,
                    operation: .delete,
                    recurrenceScope: isRecurring ? mapScope(recurrenceScope) : .all,
                    sendUpdates: mapSendUpdates(sendUpdates),
                    occurrenceOriginalStart: event.recurrenceID ?? event.startDate
                )
                await notificationScheduler.removeReminders(forEventIDs: [eventID])
                if state.selectedEventID == eventID {
                    state.selectedEventID = nil
                    state.dismissEditor()
                }
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to delete event")
                )
            }
        }
    }

    func duplicateEvent(eventID: UUID, startDate: Date?, endDate: Date?) {
        Task {
            do {
                guard let source = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: source.calendarID) else {
                    return
                }
                let targetStart = startDate ?? source.startDate.addingTimeInterval(3_600)
                let duration = max(1_800, source.endDate.timeIntervalSince(source.startDate))
                let targetEnd = endDate ?? targetStart.addingTimeInterval(duration)
                let newID = UUID()
                let copy = Event(
                    id: newID,
                    calendarID: calendar.id,
                    title: source.title,
                    notes: source.notes,
                    location: source.location,
                    meetingURL: source.meetingURL,
                    startDate: targetStart,
                    endDate: targetEnd,
                    timeZoneID: source.timeZoneID,
                    isAllDay: source.isAllDay,
                    transparency: source.transparency,
                    visibility: source.visibility,
                    colorID: source.colorID,
                    remindersJSON: source.remindersJSON
                )
                try await persistEventChange(
                    event: copy,
                    calendar: calendar,
                    attendees: nil,
                    operation: .create,
                    recurrenceScope: .all,
                    sendUpdates: .none
                )
                state.selectedEventID = newID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to duplicate event")
                )
            }
        }
    }

    func moveEvent(
        eventID: UUID,
        startDate: Date,
        endDate: Date,
        recurrenceScope: RecurrenceEditScopeOption
    ) {
        rescheduleEvent(eventID: eventID, startDate: startDate, endDate: endDate, recurrenceScope: recurrenceScope)
    }

    func resizeEvent(
        eventID: UUID,
        startDate: Date,
        endDate: Date,
        recurrenceScope: RecurrenceEditScopeOption
    ) {
        rescheduleEvent(eventID: eventID, startDate: startDate, endDate: endDate, recurrenceScope: recurrenceScope)
    }

    private func rescheduleEvent(
        eventID: UUID,
        startDate: Date,
        endDate: Date,
        recurrenceScope: RecurrenceEditScopeOption
    ) {
        Task {
            do {
                guard var event = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: event.calendarID) else {
                    return
                }
                let originalStart = event.recurrenceID ?? event.startDate
                event.startDate = startDate
                event.endDate = max(endDate, startDate.addingTimeInterval(900))
                event.updatedAt = Date()
                event.isDirty = true

                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: nil,
                    operation: .update,
                    recurrenceScope: mapScope(recurrenceScope),
                    sendUpdates: mapSendUpdates(state.preferences.defaultSendUpdates),
                    occurrenceOriginalStart: originalStart
                )
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to reschedule event")
                )
            }
        }
    }

    func updateEventRSVP(eventID: UUID, status: AttendeeResponseStatus) {
        Task {
            do {
                guard let event = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: event.calendarID) else {
                    return
                }
                var attendees = try await eventStore.fetchAttendees(forEventID: eventID)
                if let selfIndex = attendees.firstIndex(where: \.isSelf) {
                    attendees[selfIndex].responseStatus = status
                } else if let account = state.accounts.first(where: { $0.id == calendar.accountID }),
                          let email = account.emailOrHandle {
                    attendees.append(
                        EventAttendee(
                            eventID: eventID,
                            email: email,
                            displayName: account.displayName,
                            responseStatus: status,
                            isSelf: true
                        )
                    )
                }

                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: attendees,
                    operation: .update,
                    recurrenceScope: .all,
                    sendUpdates: mapSendUpdates(state.preferences.defaultSendUpdates)
                )
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to update RSVP")
                )
            }
        }
    }

    func moveEventToCalendar(eventID: UUID, targetCalendarID: UUID) {
        Task {
            do {
                guard let event = try await eventStore.fetchEvent(id: eventID),
                      let sourceCalendar = try await eventStore.fetchCalendar(id: event.calendarID),
                      let targetCalendar = try await eventStore.fetchCalendar(id: targetCalendarID),
                      sourceCalendar.id != targetCalendar.id else {
                    return
                }
                let attendees = try await eventStore.fetchAttendees(forEventID: eventID)
                let newID = UUID()
                let moved = Event(
                    id: newID,
                    calendarID: targetCalendar.id,
                    title: event.title,
                    notes: event.notes,
                    location: event.location,
                    meetingURL: event.meetingURL,
                    startDate: event.startDate,
                    endDate: event.endDate,
                    timeZoneID: event.timeZoneID,
                    isAllDay: event.isAllDay,
                    rrule: event.rrule,
                    transparency: event.transparency,
                    visibility: event.visibility,
                    colorID: event.colorID,
                    remindersJSON: event.remindersJSON
                )
                let mappedAttendees = attendees.map {
                    EventAttendee(
                        eventID: newID,
                        email: $0.email,
                        displayName: $0.displayName,
                        responseStatus: $0.responseStatus,
                        isOptional: $0.isOptional,
                        isOrganizer: $0.isOrganizer,
                        isSelf: $0.isSelf
                    )
                }
                try await persistEventChange(
                    event: moved,
                    calendar: targetCalendar,
                    attendees: mappedAttendees,
                    operation: .create,
                    recurrenceScope: .all,
                    sendUpdates: .none
                )
                if !sourceCalendar.isReadOnly {
                    try await persistEventChange(
                        event: event,
                        calendar: sourceCalendar,
                        attendees: nil,
                        operation: .delete,
                        recurrenceScope: .all,
                        sendUpdates: .none
                    )
                }
                state.selectedEventID = newID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to move event to calendar")
                )
            }
        }
    }

    func setEventColor(eventID: UUID, colorID: String?) {
        Task {
            do {
                guard var event = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: event.calendarID) else {
                    return
                }
                event.colorID = colorID
                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: nil,
                    operation: .update,
                    recurrenceScope: .all,
                    sendUpdates: .none
                )
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .mutation, message: "Failed to set event color")
                )
            }
        }
    }

    func openMeetingURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    // MARK: - CalendarUIActionDelegate: Calendar & Account Actions

    func setCalendarVisibility(calendarID: UUID, isVisible: Bool) {
        state.setCalendarVisibility(id: calendarID, isVisible: isVisible)
        Task {
            try? await eventStore.updateCalendarVisibility(calendarID: calendarID, isVisible: isVisible)
            restartOccurrenceObservation()
            menuBarController.refresh()
        }
    }

    func renameLocalCalendar(calendarID: UUID, title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task {
            guard var calendar = try? await eventStore.fetchCalendar(id: calendarID) else { return }
            calendar.title = trimmed
            try? await eventStore.saveCalendar(calendar)
            await reloadMetadataAndRefreshOccurrences()
        }
    }

    func deleteLocalCalendar(calendarID: UUID) {
        Task {
            try? await eventStore.deleteCalendar(id: calendarID)
            await reloadMetadataAndRefreshOccurrences()
        }
    }

    func createLocalCalendar(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmed.isEmpty ? "Personal" : trimmed
        Task {
            do {
                let account = try await ensureLocalAccount()
                let calendar = CalendarSource(
                    accountID: account.id,
                    remoteID: "local-\(UUID().uuidString.lowercased())",
                    title: effectiveTitle,
                    colorHex: "#4F8FF7",
                    isVisible: true,
                    isReadOnly: false,
                    isPrimary: true,
                    accessRole: .owner
                )
                try await eventStore.saveCalendar(calendar)
                if !state.preferences.hasCompletedOnboarding {
                    var prefs = state.preferences
                    prefs.hasCompletedOnboarding = true
                    updatePreferences(prefs)
                }
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .storage, message: "Failed to create local calendar")
                )
            }
        }
    }

    func connectGoogleAccount() {
        guard let config = resolveClientConfig() else {
            welcomeAuthState = .error("Import a Google Desktop OAuth client_secret.json in Advanced settings first.")
            openSettings(tab: .accounts)
            return
        }
        guard welcomeAuthState != .authorizing else { return }
        welcomeAuthState = .authorizing

        Task {
            do {
                let (tokens, userInfo) = try await oauthClient.signIn(config: config, timeoutSeconds: 180)
                let existing = state.accounts.first {
                    $0.provider == .google && $0.emailOrHandle?.lowercased() == userInfo.email.lowercased()
                }
                let accountID = existing?.id ?? UUID()
                let account = Account(
                    id: accountID,
                    provider: .google,
                    displayName: userInfo.name ?? userInfo.email,
                    emailOrHandle: userInfo.email,
                    isEnabled: true,
                    createdAt: existing?.createdAt ?? Date(),
                    avatarURL: userInfo.picture,
                    oauthClientID: config.redactedSummary
                )

                var storedTokens = tokens
                storedTokens.clientConfig = config
                try keychainStore.saveTokens(storedTokens, for: accountID)
                try await eventStore.saveAccount(account)

                let actor = await coordinator.syncActor(for: accountID)
                await actor.resetReauthState()

                welcomeAuthState = .idle
                if !state.preferences.hasCompletedOnboarding {
                    var prefs = state.preferences
                    prefs.hasCompletedOnboarding = true
                    updatePreferences(prefs)
                }
                await reloadMetadataAndRefreshOccurrences()
                _ = await notificationScheduler.requestAuthorization()
                _ = await coordinator.syncAccount(id: accountID)
                await reloadMetadataAndRefreshOccurrences()
            } catch GoogleOAuthError.cancelled {
                welcomeAuthState = .cancelled
                logBuffer.log(RedactedLogEntry(level: .info, category: .oauth, message: "Google sign-in cancelled"))
            } catch GoogleOAuthError.accessDenied {
                welcomeAuthState = .error("Google sign-in access was denied.")
                logBuffer.log(RedactedLogEntry(level: .warning, category: .oauth, message: "Google sign-in access denied"))
            } catch let error as GoogleOAuthError {
                welcomeAuthState = .error(error.localizedDescription)
                logBuffer.log(
                    RedactedLogEntry(
                        level: .error,
                        category: .oauth,
                        message: "Google sign-in failed"
                    )
                )
            } catch {
                welcomeAuthState = .error(error.localizedDescription)
                logBuffer.log(
                    RedactedLogEntry(
                        level: .error,
                        category: .oauth,
                        message: "Google sign-in failed with unexpected error"
                    )
                )
            }
        }
    }

    func cancelGoogleSignIn() {
        Task {
            await oauthClient.cancelSignIn()
            welcomeAuthState = .cancelled
        }
    }

    func reconnectAccount(accountID: UUID) {
        connectGoogleAccount()
    }

    func signOutAccount(accountID: UUID) {
        Task {
            do {
                let accountCalendars = state.calendars.filter { $0.accountID == accountID }
                var removedEventIDs = Set<UUID>()
                for cal in accountCalendars {
                    let events = (try? await eventStore.fetchEvents(calendarID: cal.id)) ?? []
                    removedEventIDs.formUnion(events.map(\.id))
                }
                try await coordinator.signOutAccount(id: accountID)
                await notificationScheduler.removeReminders(forEventIDs: removedEventIDs)
                state.selectedEventID = nil
                state.dismissEditor()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .oauth, message: "Sign-out failed")
                )
            }
        }
    }

    // MARK: - .ics Import & Export

    func importICS() {
        let panel = NSOpenPanel()
        var types: [UTType] = []
        if let icsType = UTType(filenameExtension: "ics") {
            types.append(icsType)
        }
        types.append(.calendarEvent)
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import .ics Calendar File"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        Task {
            do {
                let data = try Data(contentsOf: url)
                let localAccount = try await ensureLocalAccount()
                let preview = ICSParser.parse(data: data, calendarID: UUID())
                let fallbackTitle = url.deletingPathExtension().lastPathComponent
                let calendarTitle = (preview.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                    ? preview.calendarName!.trimmingCharacters(in: .whitespacesAndNewlines)
                    : (fallbackTitle.isEmpty ? "Imported" : fallbackTitle)

                let existingCalendars = try await eventStore.fetchCalendars(accountID: localAccount.id)
                let targetCalendar: CalendarSource
                if let match = existingCalendars.first(where: { $0.title.caseInsensitiveCompare(calendarTitle) == .orderedSame }) {
                    targetCalendar = match
                } else {
                    targetCalendar = CalendarSource(
                        accountID: localAccount.id,
                        remoteID: "ics-\(UUID().uuidString.lowercased())",
                        title: calendarTitle,
                        colorHex: "#5B9B7A",
                        isVisible: true,
                        isReadOnly: false,
                        isPrimary: existingCalendars.isEmpty,
                        accessRole: .owner
                    )
                    try await eventStore.saveCalendar(targetCalendar)
                }

                let parsed = ICSParser.parse(data: data, calendarID: targetCalendar.id)
                let events = parsed.parsedEvents.map(\.event)
                if !events.isEmpty {
                    try await eventStore.upsertEvents(events)
                    for parsedEvent in parsed.parsedEvents where !parsedEvent.attendees.isEmpty {
                        try await eventStore.replaceAttendees(parsedEvent.attendees, forEventID: parsedEvent.event.id)
                    }
                }
                if !state.preferences.hasCompletedOnboarding {
                    var prefs = state.preferences
                    prefs.hasCompletedOnboarding = true
                    updatePreferences(prefs)
                }
                await reloadMetadataAndRefreshOccurrences()
                statusBannerMessage = "Imported \(events.count) event\(events.count == 1 ? "" : "s") into \(targetCalendar.title)"
                logBuffer.log(
                    RedactedLogEntry(
                        category: .storage,
                        message: "Imported .ics file",
                        metadata: ["events": "\(events.count)", "warnings": "\(parsed.warnings.count)"]
                    )
                )
            } catch {
                logBuffer.log(
                    RedactedLogEntry(level: .error, category: .storage, message: "Failed to import .ics file")
                )
            }
        }
    }

    func exportCalendarICS(calendarID: UUID) {
        Task {
            guard let calendar = try? await eventStore.fetchCalendar(id: calendarID) else { return }
            let events = (try? await eventStore.fetchEvents(calendarID: calendarID)) ?? []
            var attendeesMap: [UUID: [EventAttendee]] = [:]
            for event in events {
                let attendees = (try? await eventStore.fetchAttendees(forEventID: event.id)) ?? []
                if !attendees.isEmpty {
                    attendeesMap[event.id] = attendees
                }
            }
            let payload = ICSExporter.exportCalendar(calendar, events: events, attendeesByEventID: attendeesMap)
            presentICSSavePanel(suggestedName: "\(calendar.title).ics", content: payload)
        }
    }

    func exportEventICS(eventID: UUID) {
        Task {
            guard let event = try? await eventStore.fetchEvent(id: eventID) else { return }
            let attendees = (try? await eventStore.fetchAttendees(forEventID: eventID)) ?? []
            let calendarName = state.calendar(forID: event.calendarID)?.title
            let payload = ICSExporter.exportEvent(event, attendees: attendees, calendarName: calendarName)
            let sanitized = event.title
                .replacingOccurrences(of: "/", with: "-")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let fileName = sanitized.isEmpty ? "event.ics" : "\(sanitized).ics"
            presentICSSavePanel(suggestedName: fileName, content: payload)
        }
    }

    private func presentICSSavePanel(suggestedName: String, content: String) {
        let panel = NSSavePanel()
        var types: [UTType] = []
        if let icsType = UTType(filenameExtension: "ics") {
            types.append(icsType)
        }
        types.append(.calendarEvent)
        panel.allowedContentTypes = types
        panel.nameFieldStringValue = suggestedName
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            logBuffer.log(
                RedactedLogEntry(level: .error, category: .storage, message: "Failed to write .ics export")
            )
        }
    }

    // MARK: - CalendarUIActionDelegate: Sync & Diagnostics

    func syncAllNow() {
        Task {
            _ = await coordinator.syncAllAccounts()
            await reloadMetadataAndRefreshOccurrences()
        }
    }

    func reapplyConflict(conflictID: UUID) {
        Task {
            let conflicts = await coordinator.snapshotConflicts()
            guard let match = conflicts.first(where: { $0.id == conflictID }) else { return }
            try? await coordinator.reapplyConflict(match)
            await reloadMetadataAndRefreshOccurrences()
        }
    }

    func dismissConflict(conflictID: UUID) {
        Task {
            await coordinator.dismissConflict(id: conflictID)
            await refreshSyncSummaries()
        }
    }

    func exportRedactedDebugLogs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "takt-redacted-logs.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try logBuffer.exportText().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            logBuffer.log(
                RedactedLogEntry(level: .error, category: .storage, message: "Failed to export redacted logs")
            )
        }
    }

    func resetLocalCache() {
        Task {
            try? await coordinator.resetCloudCache()
            await notificationScheduler.removeAllTaktReminders()
            state.selectedEventID = nil
            state.dismissEditor()
            await reloadMetadataAndRefreshOccurrences()
            _ = await coordinator.syncAllAccounts()
            await reloadMetadataAndRefreshOccurrences()
        }
    }

    // MARK: - CalendarUIActionDelegate: Preferences & App Lifecycle

    func updatePreferences(_ preferences: TaktPreferences) {
        let previous = state.preferences
        state.preferences = preferences
        preferences.save()

        if previous.weekStartsOn != preferences.weekStartsOn {
            state.recomputeVisibleDateRange()
            restartOccurrenceObservation()
        }

        menuBarController.refresh()
        menuBarController.applyDockPolicy(hasVisibleWindows: hasAnyVisibleMainWindow())

        Task {
            await reconcileReminders()
        }
    }

    func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let openMainWindowHandler {
            openMainWindowHandler()
        } else if let window = findMainWindow() {
            window.makeKeyAndOrderFront(nil)
        }
        menuBarController.applyDockPolicy(hasVisibleWindows: true)
    }

    func openSettings(tab: SettingsTab) {
        state.activeSettingsTab = tab
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if let openSettingsHandler {
            openSettingsHandler()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    func quitApp() {
        menuBarController.stop()
        NSApp.terminate(nil)
    }

    private func hasAnyVisibleMainWindow() -> Bool {
        NSApp.windows.contains { window in
            window.isVisible
                && !(window is NSPanel)
                && window.className.contains("StatusBar") == false
                && window.identifier?.rawValue != "com_apple_SwiftUI_Settings_window"
        }
    }

    private func findMainWindow() -> NSWindow? {
        NSApp.windows.first { window in
            window.canBecomeMain
                && window.title == "Takt"
                && window.identifier?.rawValue != "ugly-mvp"
        }
    }

    private static func isSystemDarkAppearance() -> Bool {
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }
}
