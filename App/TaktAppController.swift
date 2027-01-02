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
    var attendeesByEventID: [UUID: [EventAttendee]] {
        get { state.attendeesByEventID }
        set { state.attendeesByEventID = newValue }
    }
    var isSyncingFeedback = false
    var statusBannerMessage: String?
    var lastErrorSummary: String?
    var isUsingInMemoryFallback = false

    var openMainWindowHandler: (() -> Void)?
    var openSettingsHandler: (() -> Void)?

    private var cachedBYOConfig: GoogleOAuthClientConfig?
    private var cachedAccountOAuthConfig: GoogleOAuthClientConfig?
    private let injectedClientConfig: GoogleOAuthClientConfig?
    private var hasStarted = false
    private var databaseFallbackError: String?
    private var lastObservedRange: DateInterval?
    private var lastObservedCalendarIDs: Set<UUID>?
    private var lastObservedAnchorDay: Date?
    @ObservationIgnored private var metadataReloadGeneration: UInt64 = 0
    @ObservationIgnored private var isPresentingModal = false
    @ObservationIgnored private var isTerminating = false
    @ObservationIgnored private var isResettingLocalCache = false
    @ObservationIgnored private var signingOutAccountIDs: Set<UUID> = []

    @ObservationIgnored private var networkStreamTask: Task<Void, Never>?
    @ObservationIgnored private var coordinatorStreamTask: Task<Void, Never>?
    @ObservationIgnored private var occurrenceObservationTask: Task<Void, Never>?
    @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?
    @ObservationIgnored private var reminderTask: Task<Void, Never>?
    @ObservationIgnored private var systemObservers: [SystemObserverToken] = []

    private final class SystemObserverToken: @unchecked Sendable {
        private let center: NotificationCenter
        private let token: any NSObjectProtocol

        init(center: NotificationCenter, token: any NSObjectProtocol) {
            self.center = center
            self.token = token
        }

        deinit {
            center.removeObserver(token)
        }
    }

    init() {
        let preferences = TaktPreferences.load()
        let initialState = CalendarAppState(
            preferences: preferences,
            systemColorSchemeIsDark: Self.isSystemDarkAppearance()
        )
        self.state = initialState

        let databaseManager: DatabaseManager
        let dbFallbackError: String?
        do {
            let dbURL = try DatabaseManager.defaultDatabaseURL()
            databaseManager = try DatabaseManager(path: dbURL.path)
            dbFallbackError = nil
        } catch {
            // Fallback to keep app launchable while alerting the user visibly.
            dbFallbackError = error.localizedDescription
            do {
                databaseManager = try DatabaseManager(inMemory: true)
            } catch let inMemoryError {
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("takt-fallback-\(UUID().uuidString).sqlite")
                do {
                    databaseManager = try DatabaseManager(path: tempURL.path)
                } catch let tempError {
                    Self.presentFatalDatabaseLaunchAlert(
                        primaryError: error,
                        inMemoryError: inMemoryError,
                        tempError: tempError
                    )
                    exit(EXIT_FAILURE)
                }
            }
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
        self.databaseFallbackError = dbFallbackError
        if dbFallbackError != nil {
            self.isUsingInMemoryFallback = true
            let msg = "Unable to open calendar database. Changes won't persist after quitting."
            self.lastErrorSummary = msg
            self.statusBannerMessage = msg
            logs.log(
                RedactedLogEntry(
                    level: .error,
                    category: .storage,
                    message: "Failed to open SQLite database; running in temporary in-memory mode"
                )
            )
        }

        configureCollaborators()
    }

    deinit {
        networkStreamTask?.cancel()
        coordinatorStreamTask?.cancel()
        occurrenceObservationTask?.cancel()
        reminderTask?.cancel()
        appearanceObservation?.invalidate()
        // SystemObserverToken removes itself on deallocation.
    }

    /// Cancels background tasks, invalidates observers, and tears down the menu bar companion.
    /// Idempotent and safe to call multiple times (e.g. from `quitApp()` and `applicationWillTerminate`).
    func stop() {
        isTerminating = true
        metadataReloadGeneration &+= 1
        networkStreamTask?.cancel()
        networkStreamTask = nil
        coordinatorStreamTask?.cancel()
        coordinatorStreamTask = nil
        occurrenceObservationTask?.cancel()
        occurrenceObservationTask = nil
        reminderTask?.cancel()
        reminderTask = nil
        appearanceObservation?.invalidate()
        appearanceObservation = nil
        systemObservers.removeAll()
        menuBarController.stop()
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
        observeSystemClockChanges()
        startEventStreams()
        presentDatabaseFallbackAlertIfNeeded()

        Task {
            await coordinator.startMonitoringNetwork()
            await reloadMetadataAndRefreshOccurrences()
            if !state.accounts.isEmpty {
                _ = await notificationScheduler.requestAuthorization()
                await reconcileReminders()
                _ = await coordinator.syncAllAccounts()
            }
            await coordinator.startPeriodicSync()
        }
    }

    func handleWindowVisibilityChanged(hasVisibleWindows: Bool) {
        menuBarController.applyDockPolicy(hasVisibleWindows: hasVisibleWindows)
    }

    /// Ensures the reactive occurrence stream matches the latest `visibleDateRange` and `visibleCalendarIDs`.
    func syncOccurrenceWindowIfNeeded() {
        let range = state.visibleDateRange
        let ids = state.visibleCalendarIDs
        guard occurrenceObservationTask == nil
            || range != lastObservedRange
            || ids != lastObservedCalendarIDs else { return }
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
        guard let app = NSApp else { return }
        appearanceObservation = app.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self, !self.isTerminating else { return }
                self.state.systemColorSchemeIsDark = Self.isSystemDarkAppearance()
            }
        }
    }

    private func observeSystemClockChanges() {
        let tzObserver = NotificationCenter.default.addObserver(
            forName: .NSSystemTimeZoneDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleSystemTimeZoneDidChange()
            }
        }

        let dayObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDayOrWakeChange()
            }
        }

        let wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handleDayOrWakeChange()
            }
        }

        systemObservers = [
            SystemObserverToken(center: NotificationCenter.default, token: tzObserver),
            SystemObserverToken(center: NotificationCenter.default, token: dayObserver),
            SystemObserverToken(center: NSWorkspace.shared.notificationCenter, token: wakeObserver)
        ]
    }

    private func handleSystemTimeZoneDidChange() {
        lastObservedAnchorDay = nil
        state.recomputeVisibleDateRange()
        restartOccurrenceObservation()
        menuBarController.refresh()
        Task {
            // Recreate pending UNCalendarNotificationTrigger requests in the new system timezone.
            await notificationScheduler.removeAllTaktReminders()
            await reconcileReminders()
        }
    }

    private func handleDayOrWakeChange() {
        let rolledOverDay = lastObservedAnchorDay.map { !Calendar.current.isDate(Date(), inSameDayAs: $0) } ?? true
        if rolledOverDay {
            lastObservedAnchorDay = nil
            restartOccurrenceObservation()
        }
        menuBarController.refresh()
        Task {
            await reconcileReminders()
            await coordinator.handleSystemWake()
        }
    }

    private static func presentFatalDatabaseLaunchAlert(
        primaryError: Error,
        inMemoryError: Error,
        tempError: Error
    ) {
        if let app = NSApp, Thread.isMainThread {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Takt could not initialize storage"
            alert.informativeText = """
                Takt could not open its local database, an in-memory database, or a temporary fallback database. \
                Check available disk space and permissions, then relaunch Takt.

                Primary error: \(primaryError.localizedDescription)
                In-memory error: \(inMemoryError.localizedDescription)
                Temporary error: \(tempError.localizedDescription)
                """
            alert.addButton(withTitle: "Quit Takt")
            alert.runModal()
            app.terminate(nil)
        }
    }

    private func presentDatabaseFallbackAlertIfNeeded() {
        guard !isPresentingModal, !isTerminating, let details = databaseFallbackError else { return }
        databaseFallbackError = nil
        isPresentingModal = true
        defer { isPresentingModal = false }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Could not open Takt's local calendar database"
        alert.informativeText = """
            Takt is running in temporary in-memory mode, so any changes made in this session \
            will not be saved when you quit. Check disk space and Application Support permissions, \
            then relaunch Takt.

            Details: \(details)
            """
        alert.addButton(withTitle: "Continue Temporarily")
        alert.addButton(withTitle: "Quit Takt")
        if alert.runModal() == .alertSecondButtonReturn {
            quitApp()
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
        lastObservedAnchorDay = Date()

        let queryWindow = effectiveQueryWindow()
        let calendarFilter: Set<UUID>? = visibleIDs.isEmpty ? Set<UUID>() : visibleIDs

        occurrenceObservationTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.eventStore.observeOccurrences(
                in: queryWindow,
                calendarIDs: calendarFilter,
                debounce: .milliseconds(50)
            )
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
        guard !isTerminating, !isResettingLocalCache else { return }
        state.occurrences = items
        menuBarController.refresh()
        scheduleAttendeeAndReminderRefresh(for: items)
    }

    private func scheduleAttendeeAndReminderRefresh(for items: [EventOccurrence]) {
        reminderTask?.cancel()
        let uniqueEventIDs = Array(Set(items.map(\.masterEvent.id)))
        reminderTask = Task { [weak self] in
            guard let self else { return }
            let map = (try? await self.eventStore.fetchAttendees(forEventIDs: uniqueEventIDs)) ?? [:]
            guard !Task.isCancelled, !self.isTerminating, !self.isResettingLocalCache else { return }
            self.attendeesByEventID = map
            await self.reconcileReminders(occurrences: items, attendeesByEventID: map)
        }
    }

    private func reconcileReminders(
        occurrences: [EventOccurrence]? = nil,
        attendeesByEventID: [UUID: [EventAttendee]]? = nil
    ) async {
        guard !isTerminating, !isResettingLocalCache else { return }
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
        metadataReloadGeneration &+= 1
        let generation = metadataReloadGeneration

        do {
            let accounts = try await eventStore.fetchAccounts()
            guard generation == metadataReloadGeneration else { return }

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
            guard generation == metadataReloadGeneration else { return }

            state.accounts = accounts
            state.calendars = calendars
            if state.isolatedCalendarID == nil {
                state.visibleCalendarIDs = Set(calendars.filter(\.isVisible).map(\.id))
            } else if let isolated = state.isolatedCalendarID, !calendars.contains(where: { $0.id == isolated }) {
                state.isolatedCalendarID = nil
                state.visibleCalendarIDs = Set(calendars.filter(\.isVisible).map(\.id))
            }

            await refreshSyncSummaries(expectedGeneration: generation)
            guard generation == metadataReloadGeneration else { return }

            let needsRestart = occurrenceObservationTask == nil
                || lastObservedRange != state.visibleDateRange
                || lastObservedCalendarIDs != state.visibleCalendarIDs
                || lastObservedAnchorDay.map { !Calendar.current.isDate(Date(), inSameDayAs: $0) } ?? true
            if needsRestart {
                restartOccurrenceObservation()
            }
            menuBarController.refresh()
        } catch {
            guard generation == metadataReloadGeneration else { return }
            reportError("Failed to reload accounts and calendars", category: .storage)
        }
    }

    private func refreshSyncSummaries(expectedGeneration: UInt64? = nil) async {
        let states = await coordinator.snapshotStates()
        if let expectedGeneration, expectedGeneration != metadataReloadGeneration { return }

        var summaries: [UUID: AccountSyncSummary] = [:]
        var totalPending = 0

        for item in states {
            let pending = (try? await eventStore.countPendingMutations(accountID: item.accountID)) ?? item.pendingMutationCount
            if let expectedGeneration, expectedGeneration != metadataReloadGeneration { return }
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
            if let expectedGeneration, expectedGeneration != metadataReloadGeneration { return }
            totalPending += pending
            summaries[account.id] = AccountSyncSummary(accountID: account.id, pendingMutationCount: pending)
        }

        let rawConflicts = await coordinator.snapshotConflicts()
        if let expectedGeneration, expectedGeneration != metadataReloadGeneration { return }

        state.accountSyncSummaries = summaries
        state.pendingMutationCount = totalPending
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

    private func reportError(_ message: String, category: RedactedLogCategory) {
        lastErrorSummary = message
        statusBannerMessage = message
        logBuffer.log(RedactedLogEntry(level: .error, category: category, message: message))
    }

    private func clearErrorIfNeeded() {
        if let err = lastErrorSummary, statusBannerMessage == err {
            statusBannerMessage = nil
        }
        lastErrorSummary = nil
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
        if let cachedAccountOAuthConfig {
            return cachedAccountOAuthConfig
        }
        for account in state.accounts where account.provider == .google {
            if let tokens = try? keychainStore.loadTokens(for: account.id),
               let config = tokens.clientConfig {
                cachedAccountOAuthConfig = config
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
        guard !isPresentingModal, !isTerminating else { return }
        isPresentingModal = true
        defer { isPresentingModal = false }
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
        cachedAccountOAuthConfig = nil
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
        guard !isTerminating else { return }
        openMainWindow()
        Task { [weak self] in
            guard let self, !self.isTerminating else { return }
            guard let event = try? await self.eventStore.fetchEvent(id: eventID),
                  (try? await self.eventStore.fetchCalendar(id: event.calendarID)) != nil else {
                await self.notificationScheduler.removeReminders(forEventIDs: [eventID])
                self.logBuffer.log(
                    RedactedLogEntry(
                        level: .warning,
                        category: .storage,
                        message: "Ignored notification click for missing or deleted event"
                    )
                )
                return
            }
            if let occurrenceDate,
               occurrenceDate.timeIntervalSince1970.isFinite,
               occurrenceDate.timeIntervalSince1970 >= -2_208_988_800,
               occurrenceDate.timeIntervalSince1970 <= 7_258_118_400 {
                self.state.selectedDate = occurrenceDate
                self.state.recomputeVisibleDateRange()
                self.restartOccurrenceObservation()
            }
            self.state.presentEvent(id: eventID)
        }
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

    private func resolvedRemindersJSON(for draft: EventDraft, existingJSON: String?) -> String? {
        if let existingJSON {
            let existingPrimary = ReminderSchedulePlanner.primaryPopupReminderMinutes(
                from: existingJSON,
                defaultOffsetMinutes: nil
            )
            if draft.reminderMinutes == existingPrimary {
                return existingJSON
            }
            return ReminderSchedulePlanner.encodeRemindersJSON(
                popupMinutes: draft.reminderMinutes,
                preservingNonPopupFrom: existingJSON
            )
        }
        return ReminderSchedulePlanner.encodeRemindersJSON(popupMinutes: draft.reminderMinutes)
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
                guard let calendar = try await eventStore.fetchCalendar(id: draft.calendarID) else {
                    reportError("The target calendar is no longer available", category: .mutation)
                    return
                }
                guard !calendar.isReadOnly else {
                    reportError("Cannot save changes to a read-only calendar", category: .mutation)
                    return
                }
                let existing: Event?
                if let existingID = draft.existingEventID {
                    guard let fetched = try await eventStore.fetchEvent(id: existingID) else {
                        if state.selectedEventID == existingID {
                            state.selectedEventID = nil
                            state.dismissEditor()
                        }
                        reportError("This event was deleted or is no longer available", category: .mutation)
                        await reloadMetadataAndRefreshOccurrences()
                        return
                    }
                    existing = fetched
                } else {
                    existing = nil
                }

                let eventID = existing?.id ?? UUID()
                let isRecurring = existing?.rrule != nil || existing?.recurringMasterID != nil || draft.rrule != nil
                let effectiveScope = isRecurring ? mapScope(recurrenceScope) : .all
                let normalizedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let normalizedRange = EventEditorLogic.normalizedDateRange(for: draft)

                let updatedEvent = Event(
                    id: eventID,
                    calendarID: calendar.id,
                    remoteID: existing?.remoteID,
                    iCalUID: existing?.iCalUID,
                    title: normalizedTitle.isEmpty ? "(No title)" : normalizedTitle,
                    notes: draft.notes.isEmpty ? nil : draft.notes,
                    location: draft.location.isEmpty ? nil : draft.location,
                    meetingURL: draft.meetingURL ?? MeetingLinkExtractor.extractURL(location: draft.location, notes: draft.notes),
                    startDate: normalizedRange.start,
                    endDate: normalizedRange.end,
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
                    remindersJSON: resolvedRemindersJSON(for: draft, existingJSON: existing?.remindersJSON)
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
                    occurrenceOriginalStart: draft.originalOccurrenceStart ?? existing?.recurrenceID ?? normalizedRange.start,
                    requestGoogleMeet: draft.requestGoogleMeet
                )

                clearErrorIfNeeded()
                state.selectedEventID = eventID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to save event", category: .mutation)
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
                    await notificationScheduler.removeReminders(forEventIDs: [eventID])
                    if state.selectedEventID == eventID {
                        state.selectedEventID = nil
                        state.dismissEditor()
                    }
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
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to delete event", category: .mutation)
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
                let targetStart: Date
                let targetEnd: Date
                if source.isAllDay {
                    let cal = TimezoneMath.calendar(for: source.timeZoneID)
                    let baseStart = cal.startOfDay(for: startDate ?? source.startDate)
                    let srcStart = cal.startOfDay(for: source.startDate)
                    let srcEnd = cal.startOfDay(for: source.endDate)
                    let daySpan = max(1, cal.dateComponents([.day], from: srcStart, to: srcEnd).day ?? 1)
                    targetStart = baseStart
                    if let endDate {
                        let explicitEnd = cal.startOfDay(for: endDate)
                        targetEnd = explicitEnd > baseStart
                            ? explicitEnd
                            : (cal.date(byAdding: .day, value: 1, to: baseStart) ?? baseStart.addingTimeInterval(86_400))
                    } else {
                        targetEnd = cal.date(byAdding: .day, value: daySpan, to: baseStart)
                            ?? baseStart.addingTimeInterval(Double(daySpan) * 86_400)
                    }
                } else {
                    targetStart = startDate ?? source.startDate.addingTimeInterval(3_600)
                    let duration = max(1_800, source.endDate.timeIntervalSince(source.startDate))
                    targetEnd = endDate ?? targetStart.addingTimeInterval(duration)
                }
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
                clearErrorIfNeeded()
                state.selectedEventID = newID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to duplicate event", category: .mutation)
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
                let selectedStart = state.selectedOccurrence?.masterEvent.id == eventID
                    ? state.selectedOccurrence?.occurrenceStart
                    : nil
                let originalStart = selectedStart ?? event.recurrenceID ?? event.startDate
                if event.isAllDay {
                    let cal = TimezoneMath.calendar(for: event.timeZoneID)
                    let startDay = cal.startOfDay(for: startDate)
                    let endDay = cal.startOfDay(for: endDate)
                    event.startDate = startDay
                    event.endDate = endDay > startDay
                        ? endDay
                        : (cal.date(byAdding: .day, value: 1, to: startDay) ?? startDay.addingTimeInterval(86_400))
                } else {
                    event.startDate = startDate
                    event.endDate = max(endDate, startDate.addingTimeInterval(900))
                }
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
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to reschedule event", category: .mutation)
            }
        }
    }

    func updateEventRSVP(eventID: UUID, status: AttendeeResponseStatus) {
        Task {
            do {
                guard let event = try await eventStore.fetchEvent(id: eventID),
                      let calendar = try await eventStore.fetchCalendar(id: event.calendarID) else {
                    await notificationScheduler.removeReminders(forEventIDs: [eventID])
                    if state.selectedEventID == eventID {
                        state.selectedEventID = nil
                        state.dismissEditor()
                    }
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

                let isInstance = event.recurrenceID != nil || event.recurringMasterID != nil
                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: attendees,
                    operation: .update,
                    recurrenceScope: isInstance ? .this : .all,
                    sendUpdates: mapSendUpdates(state.preferences.defaultSendUpdates),
                    occurrenceOriginalStart: event.recurrenceID ?? event.startDate
                )
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to update RSVP", category: .mutation)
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
                guard !targetCalendar.isReadOnly else {
                    reportError("Cannot move event to a read-only calendar", category: .mutation)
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
                    recurrenceEndDate: event.recurrenceEndDate,
                    exdates: event.exdates,
                    status: event.status,
                    eventType: event.eventType,
                    organizerEmail: event.organizerEmail,
                    organizerName: event.organizerName,
                    isOrganizer: event.isOrganizer,
                    guestsCanModify: event.guestsCanModify,
                    guestsCanInviteOthers: event.guestsCanInviteOthers,
                    guestsCanSeeOtherGuests: event.guestsCanSeeOtherGuests,
                    transparency: event.transparency,
                    visibility: event.visibility,
                    colorID: event.colorID,
                    conferenceJSON: event.conferenceJSON,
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
                    await notificationScheduler.removeReminders(forEventIDs: [event.id])
                }
                clearErrorIfNeeded()
                state.selectedEventID = newID
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to move event to calendar", category: .mutation)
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
                let isInstance = event.recurrenceID != nil || event.recurringMasterID != nil
                try await persistEventChange(
                    event: event,
                    calendar: calendar,
                    attendees: nil,
                    operation: .update,
                    recurrenceScope: isInstance ? .this : .all,
                    sendUpdates: .none,
                    occurrenceOriginalStart: event.recurrenceID ?? event.startDate
                )
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to update event color", category: .mutation)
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
            do {
                let calendar = try await eventStore.fetchCalendar(id: calendarID)
                try await eventStore.deleteCalendar(id: calendarID)

                if let selectedID = state.selectedEventID,
                   state.occurrences.contains(where: { $0.masterEvent.id == selectedID && $0.masterEvent.calendarID == calendarID }) {
                    state.selectedEventID = nil
                    state.editorPresentation = .hidden
                }
                if state.activeDraft?.calendarID == calendarID {
                    state.activeDraft = nil
                }

                // Clean up the Local account container automatically when its last calendar is deleted.
                if let calendar,
                   let account = try await eventStore.fetchAccount(id: calendar.accountID),
                   account.provider == .local {
                    let remaining = try await eventStore.fetchCalendars(accountID: account.id)
                    if remaining.isEmpty {
                        try await eventStore.deleteAccountAndData(accountID: account.id)
                    }
                }

                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to delete calendar", category: .storage)
            }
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
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to create local calendar", category: .storage)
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
        guard signingOutAccountIDs.insert(accountID).inserted else { return }
        Task {
            defer { signingOutAccountIDs.remove(accountID) }
            do {
                let accountCalendars = state.calendars.filter { $0.accountID == accountID }
                let accountCalendarIDs = Set(accountCalendars.map(\.id))
                var removedEventIDs = Set<UUID>()
                for cal in accountCalendars {
                    let events = (try? await eventStore.fetchEvents(calendarID: cal.id)) ?? []
                    removedEventIDs.formUnion(events.map(\.id))
                }
                metadataReloadGeneration &+= 1
                reminderTask?.cancel()
                reminderTask = nil
                occurrenceObservationTask?.cancel()
                occurrenceObservationTask = nil

                try await coordinator.signOutAccount(id: accountID)
                await notificationScheduler.removeReminders(forEventIDs: removedEventIDs)

                for eventID in removedEventIDs {
                    state.attendeesByEventID.removeValue(forKey: eventID)
                }
                if let isolated = state.isolatedCalendarID, accountCalendarIDs.contains(isolated) {
                    state.isolatedCalendarID = nil
                }
                state.selectedEventID = nil
                state.activeDraft = nil
                state.dismissEditor()
                welcomeAuthState = .idle
                lastObservedRange = nil
                lastObservedCalendarIDs = nil
                lastObservedAnchorDay = nil
                clearErrorIfNeeded()

                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to sign out account", category: .oauth)
            }
        }
    }

    // MARK: - .ics Import & Export

    func importICS() {
        guard !isPresentingModal, !isTerminating else { return }
        isPresentingModal = true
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
        let response = panel.runModal()
        let selectedURL = panel.url
        isPresentingModal = false
        guard response == .OK, let url = selectedURL else { return }

        Task {
            do {
                let data = try Data(contentsOf: url)
                let localAccount = try await ensureLocalAccount()
                let parsed = ICSParser.parse(data: data, calendarID: UUID())
                let fallbackTitle = url.deletingPathExtension().lastPathComponent
                let trimmedName = parsed.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let calendarTitle: String
                if let trimmedName, !trimmedName.isEmpty {
                    calendarTitle = trimmedName
                } else {
                    calendarTitle = fallbackTitle.isEmpty ? "Imported" : fallbackTitle
                }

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

                let existingEvents = try await eventStore.fetchEvents(calendarID: targetCalendar.id)
                var existingByKey: [String: UUID] = [:]
                for item in existingEvents {
                    if let key = Self.icsDedupKey(calendarID: targetCalendar.id, event: item) {
                        existingByKey[key] = item.id
                    }
                }

                var eventsToUpsert: [Event] = []
                var attendeesByFinalID: [UUID: [EventAttendee]] = [:]
                var seenKeysInFile: Set<String> = []
                for parsedEvent in parsed.parsedEvents {
                    let sourceEvent = parsedEvent.event
                    var finalID = sourceEvent.id
                    if let key = Self.icsDedupKey(calendarID: targetCalendar.id, event: sourceEvent) {
                        if !seenKeysInFile.insert(key).inserted {
                            continue
                        }
                        if let existingID = existingByKey[key] {
                            finalID = existingID
                        }
                    }
                    let event = Self.copyEvent(sourceEvent, id: finalID, calendarID: targetCalendar.id)
                    eventsToUpsert.append(event)
                    if !parsedEvent.attendees.isEmpty {
                        attendeesByFinalID[event.id] = parsedEvent.attendees.map {
                            EventAttendee(
                                eventID: event.id,
                                email: $0.email,
                                displayName: $0.displayName,
                                responseStatus: $0.responseStatus,
                                isOptional: $0.isOptional,
                                isOrganizer: $0.isOrganizer,
                                isSelf: $0.isSelf,
                                comment: $0.comment
                            )
                        }
                    }
                }

                if !eventsToUpsert.isEmpty {
                    try await eventStore.upsertEvents(eventsToUpsert)
                    for (eventID, attendees) in attendeesByFinalID {
                        try await eventStore.replaceAttendees(attendees, forEventID: eventID)
                    }
                }
                let events = eventsToUpsert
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
                reportError("Failed to import .ics file", category: .storage)
            }
        }
    }

    func exportCalendarICS(calendarID: UUID) {
        Task {
            guard let calendar = try? await eventStore.fetchCalendar(id: calendarID) else { return }
            let events = (try? await eventStore.fetchEvents(calendarID: calendarID)) ?? []
            let attendeesMap = (try? await eventStore.fetchAttendees(forEventIDs: events.map(\.id))) ?? [:]
            let payload = ICSExporter.exportCalendar(calendar, events: events, attendeesByEventID: attendeesMap)
            let fileName = "\(Self.sanitizedICSFilename(from: calendar.title, fallback: "calendar")).ics"
            presentICSSavePanel(suggestedName: fileName, content: payload)
        }
    }

    func exportEventICS(eventID: UUID) {
        Task {
            guard let event = try? await eventStore.fetchEvent(id: eventID) else { return }
            let attendees = (try? await eventStore.fetchAttendees(forEventID: eventID)) ?? []
            let calendarName = state.calendar(forID: event.calendarID)?.title
            let payload = ICSExporter.exportEvent(event, attendees: attendees, calendarName: calendarName)
            let fileName = "\(Self.sanitizedICSFilename(from: event.title, fallback: "event")).ics"
            presentICSSavePanel(suggestedName: fileName, content: payload)
        }
    }

    private func presentICSSavePanel(suggestedName: String, content: String) {
        guard !isPresentingModal, !isTerminating else { return }
        isPresentingModal = true
        defer { isPresentingModal = false }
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
        guard !isPresentingModal, !isTerminating else { return }
        isPresentingModal = true
        defer { isPresentingModal = false }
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
        guard !isResettingLocalCache, !isTerminating else { return }
        isResettingLocalCache = true
        Task {
            defer { isResettingLocalCache = false }
            do {
                metadataReloadGeneration &+= 1
                reminderTask?.cancel()
                reminderTask = nil
                occurrenceObservationTask?.cancel()
                occurrenceObservationTask = nil
                try await coordinator.resetCloudCache()
                await notificationScheduler.removeAllTaktReminders()
                state.attendeesByEventID = [:]
                state.isolatedCalendarID = nil
                state.selectedEventID = nil
                state.activeDraft = nil
                state.dismissEditor()
                welcomeAuthState = .idle
                lastObservedRange = nil
                lastObservedCalendarIDs = nil
                lastObservedAnchorDay = nil
                clearErrorIfNeeded()
                await reloadMetadataAndRefreshOccurrences()
                _ = await coordinator.syncAllAccounts()
                await reloadMetadataAndRefreshOccurrences()
            } catch {
                reportError("Failed to reset local cache", category: .storage)
            }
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
        guard !isTerminating else { return }
        NSApp?.setActivationPolicy(.regular)
        NSApp?.activate(ignoringOtherApps: true)
        if let openMainWindowHandler {
            openMainWindowHandler()
        } else if let window = findMainWindow() {
            window.makeKeyAndOrderFront(nil)
        }
        menuBarController.applyDockPolicy(hasVisibleWindows: true)
    }

    func openSettings(tab: SettingsTab) {
        guard !isTerminating else { return }
        state.activeSettingsTab = tab
        NSApp?.setActivationPolicy(.regular)
        NSApp?.activate(ignoringOtherApps: true)
        if let openSettingsHandler {
            openSettingsHandler()
        } else {
            NSApp?.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    func quitApp() {
        stop()
        NSApp?.terminate(nil)
    }

    private func hasAnyVisibleMainWindow() -> Bool {
        guard let app = NSApp else { return false }
        return app.windows.contains { window in
            window.isVisible
                && !(window is NSPanel)
                && window.className.contains("StatusBar") == false
                && window.identifier?.rawValue != "com_apple_SwiftUI_Settings_window"
        }
    }

    private func findMainWindow() -> NSWindow? {
        guard let app = NSApp else { return nil }
        return app.windows.first { window in
            window.canBecomeMain
                && window.title == "Takt"
                && window.identifier?.rawValue != "ugly-mvp"
        }
    }

    private static func sanitizedICSFilename(from raw: String, fallback: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? fallback : cleaned
    }

    private static func copyEvent(_ source: Event, id: UUID, calendarID: UUID) -> Event {
        Event(
            id: id,
            calendarID: calendarID,
            remoteID: source.remoteID,
            iCalUID: source.iCalUID,
            title: source.title,
            notes: source.notes,
            location: source.location,
            meetingURL: source.meetingURL,
            startDate: source.startDate,
            endDate: source.endDate,
            timeZoneID: source.timeZoneID,
            isAllDay: source.isAllDay,
            rrule: source.rrule,
            recurrenceEndDate: source.recurrenceEndDate,
            exdates: source.exdates,
            recurringMasterID: source.recurringMasterID,
            status: source.status,
            eventType: source.eventType,
            eTag: source.eTag,
            updatedAt: source.updatedAt,
            isDirty: source.isDirty,
            recurrenceID: source.recurrenceID,
            organizerEmail: source.organizerEmail,
            organizerName: source.organizerName,
            isOrganizer: source.isOrganizer,
            guestsCanModify: source.guestsCanModify,
            guestsCanInviteOthers: source.guestsCanInviteOthers,
            guestsCanSeeOtherGuests: source.guestsCanSeeOtherGuests,
            transparency: source.transparency,
            visibility: source.visibility,
            colorID: source.colorID,
            conferenceJSON: source.conferenceJSON,
            remindersJSON: source.remindersJSON
        )
    }

    private static func icsDedupKey(calendarID: UUID, event: Event) -> String? {
        guard let uid = event.iCalUID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !uid.isEmpty else {
            return nil
        }
        let recID = event.recurrenceID.map { String(Int64($0.timeIntervalSince1970.rounded())) } ?? "master"
        return "\(calendarID.uuidString)|\(uid)|\(recID)"
    }

    private static func isSystemDarkAppearance() -> Bool {
        let appearance = NSApp?.effectiveAppearance ?? NSAppearance.currentDrawing()
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }
}
