import AppKit
import CalendarCore
import CalendarStorage
import CalendarSync
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class UglyMVPViewModel: ObservableObject {
    @Published var accounts: [Account] = []
    @Published var calendars: [CalendarSource] = []
    @Published var events: [Event] = []
    @Published var accountStates: [UUID: AccountSyncState] = [:]
    @Published var conflicts: [SyncConflict] = []
    @Published var logEntries: [RedactedLogEntry] = []
    @Published var networkState: NetworkPathState = .online

    @Published var clientConfig: GoogleOAuthClientConfig?
    @Published var hasDefaultLocalSecret: Bool = false
    @Published var isSigningIn: Bool = false
    @Published var statusMessage: String = "Ready"
    @Published var showLogDrawer: Bool = true

    // Editor form state
    @Published var selectedEventID: UUID?
    @Published var draftCalendarID: UUID?
    @Published var draftTitle: String = ""
    @Published var draftLocation: String = ""
    @Published var draftNotes: String = ""
    @Published var draftRRule: String = ""
    @Published var draftStartDate: Date = Date().addingTimeInterval(3600)
    @Published var draftEndDate: Date = Date().addingTimeInterval(5400)
    @Published var draftIsAllDay: Bool = false
    @Published var sendUpdatesNone: Bool = true
    @Published var recurrenceScope: RecurrenceEditScope = .all

    let eventStore: EventStore
    let keychainStore: any KeychainStoreProtocol
    let oauthClient: GoogleOAuthClient
    let networkMonitor: NetworkPathMonitor
    let logBuffer: RedactedLogBuffer
    let coordinator: SyncCoordinator

    nonisolated(unsafe) private var logStreamTask: Task<Void, Never>?
    nonisolated(unsafe) private var networkStreamTask: Task<Void, Never>?

    init() {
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

        self.eventStore = store
        self.keychainStore = keychain
        self.oauthClient = oauth
        self.networkMonitor = netMonitor
        self.logBuffer = logs
        self.coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth,
            networkMonitor: netMonitor,
            logBuffer: logs
        )

        self.networkState = netMonitor.currentState
        checkDefaultLocalSecret()
        startObservers()

        Task {
            await coordinator.startMonitoringNetwork()
            await reloadFromDatabase()
        }
    }

    deinit {
        logStreamTask?.cancel()
        networkStreamTask?.cancel()
    }

    var totalPendingMutations: Int {
        accountStates.values.reduce(0) { $0 + $1.pendingMutationCount }
    }

    var isEditingExistingEvent: Bool {
        selectedEventID != nil
    }

    var selectedEvent: Event? {
        guard let selectedEventID else { return nil }
        return events.first(where: { $0.id == selectedEventID })
    }

    var isEditingRecurringEvent: Bool {
        guard let event = selectedEvent else { return false }
        return event.rrule != nil || event.recurringMasterID != nil
    }

    // MARK: - Observers

    private func startObservers() {
        logStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.logBuffer.updates()
            for await entries in stream {
                if Task.isCancelled { break }
                self.logEntries = entries
            }
        }
        networkStreamTask = Task { [weak self] in
            guard let self else { return }
            let stream = self.networkMonitor.stateUpdates()
            for await state in stream {
                if Task.isCancelled { break }
                self.networkState = state
                await self.refreshCoordinatorSnapshots()
            }
        }
    }

    // MARK: - Client Config (BYO client_secret.json)

    func checkDefaultLocalSecret() {
        let url = GoogleOAuthClientConfig.defaultLocalSecretsURL()
        hasDefaultLocalSecret = FileManager.default.fileExists(atPath: url.path)
    }

    func loadDefaultLocalSecret() {
        let url = GoogleOAuthClientConfig.defaultLocalSecretsURL()
        do {
            let config = try GoogleOAuthClient.loadClientConfig(from: url)
            clientConfig = config
            statusMessage = "Loaded local BYO config (\(config.redactedSummary))"
            logBuffer.log(
                RedactedLogEntry(
                    category: .oauth,
                    message: "Loaded BYO client config from default local path",
                    metadata: ["client": config.redactedSummary]
                )
            )
        } catch {
            statusMessage = "Failed to load local client_secret.json: \(error.localizedDescription)"
            logBuffer.log(
                RedactedLogEntry(
                    level: .error,
                    category: .oauth,
                    message: "Failed to parse default local client_secret.json"
                )
            )
        }
    }

    func importClientSecretJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import Google Desktop OAuth client_secret.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let config = try GoogleOAuthClient.loadClientConfig(from: url)
            clientConfig = config
            statusMessage = "Imported BYO config (\(config.redactedSummary))"
            logBuffer.log(
                RedactedLogEntry(
                    category: .oauth,
                    message: "Imported BYO client config via file picker",
                    metadata: ["client": config.redactedSummary]
                )
            )
        } catch {
            statusMessage = "Import failed: \(error.localizedDescription)"
            logBuffer.log(
                RedactedLogEntry(
                    level: .error,
                    category: .oauth,
                    message: "Failed to parse imported client_secret.json"
                )
            )
        }
    }

    // MARK: - Auth Flows

    func signInWithGoogle() {
        guard let config = resolveClientConfigForSignIn() else {
            statusMessage = "Import client_secret.json first."
            return
        }
        guard !isSigningIn else { return }
        isSigningIn = true
        statusMessage = "Opening browser for Google sign-in…"

        Task {
            defer { isSigningIn = false }
            do {
                let (tokens, userInfo) = try await oauthClient.signIn(config: config, timeoutSeconds: 180)
                let existing = accounts.first {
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

                statusMessage = "Signed in: \(account.displayName)"
                await reloadFromDatabase()
                _ = await coordinator.syncAccount(id: accountID)
                await reloadFromDatabase()
            } catch GoogleOAuthError.cancelled {
                statusMessage = "Sign-in cancelled."
            } catch GoogleOAuthError.accessDenied {
                statusMessage = "Sign-in denied by user."
            } catch {
                statusMessage = "Sign-in failed: \(error.localizedDescription)"
            }
        }
    }

    func cancelSignIn() {
        Task {
            await oauthClient.cancelSignIn()
            isSigningIn = false
            statusMessage = "Sign-in cancelled."
        }
    }

    func signOut(account: Account) {
        statusMessage = "Signing out \(account.displayName)…"
        Task {
            do {
                try await coordinator.signOutAccount(id: account.id)
                statusMessage = "Signed out \(account.displayName)"
                if let draftCalendarID, calendars.first(where: { $0.id == draftCalendarID })?.accountID == account.id {
                    clearEditor()
                }
                await reloadFromDatabase()
            } catch {
                statusMessage = "Sign-out failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Sync & Cache Actions

    func syncAll() {
        statusMessage = "Syncing all accounts…"
        Task {
            let results = await coordinator.syncAllAccounts()
            await reloadFromDatabase()
            let totalUpserted = results.values.reduce(0) { $0 + $1.eventsUpserted }
            let totalDeleted = results.values.reduce(0) { $0 + $1.eventsDeleted }
            let totalConflicts = results.values.reduce(0) { $0 + $1.conflictsDetected.count }
            statusMessage = "Sync done: +\(totalUpserted) / -\(totalDeleted), conflicts=\(totalConflicts)"
        }
    }

    func syncAccount(id: UUID) {
        statusMessage = "Syncing account…"
        Task {
            let result = await coordinator.syncAccount(id: id)
            await reloadFromDatabase()
            statusMessage = "Account sync: +\(result.eventsUpserted) / -\(result.eventsDeleted), " +
                "flushed=\(result.mutationsFlushed), conflicts=\(result.conflictsDetected.count)"
        }
    }

    func resetCloudCache() {
        statusMessage = "Resetting cloud cache…"
        Task {
            do {
                try await coordinator.resetCloudCache()
                clearEditor()
                await reloadFromDatabase()
                statusMessage = "Cloud cache cleared. Run Sync Now to rebuild."
            } catch {
                statusMessage = "Reset failed: \(error.localizedDescription)"
            }
        }
    }

    func toggleCalendarVisibility(_ calendar: CalendarSource, isVisible: Bool) {
        Task {
            do {
                try await eventStore.updateCalendarVisibility(calendarID: calendar.id, isVisible: isVisible)
                await reloadFromDatabase()
            } catch {
                statusMessage = "Failed to toggle calendar: \(error.localizedDescription)"
            }
        }
    }

    func clearSyncToken(for calendar: CalendarSource) {
        Task {
            do {
                try await eventStore.updateCalendarSyncToken(calendarID: calendar.id, syncToken: nil)
                logBuffer.log(
                    RedactedLogEntry(
                        level: .warning,
                        category: .sync,
                        message: "Manually cleared syncToken for full resync test",
                        metadata: ["cal": RedactedLogEntry.calendarTag(calendar.id)]
                    )
                )
                await reloadFromDatabase()
                statusMessage = "Cleared syncToken for \(calendar.title)"
            } catch {
                statusMessage = "Failed to clear syncToken: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Event CRUD

    func loadEventIntoEditor(_ event: Event) {
        selectedEventID = event.id
        draftCalendarID = event.calendarID
        draftTitle = event.title
        draftLocation = event.location ?? ""
        draftNotes = event.notes ?? ""
        draftRRule = event.rrule ?? ""
        draftStartDate = event.startDate
        draftEndDate = event.endDate
        draftIsAllDay = event.isAllDay
        recurrenceScope = event.recurringMasterID != nil ? .this : .all
    }

    func clearEditor() {
        selectedEventID = nil
        draftTitle = ""
        draftLocation = ""
        draftNotes = ""
        draftRRule = ""
        draftStartDate = Date().addingTimeInterval(3600)
        draftEndDate = Date().addingTimeInterval(5400)
        draftIsAllDay = false
        recurrenceScope = .all
        if draftCalendarID == nil {
            draftCalendarID = calendars.first(where: { !$0.isReadOnly })?.id ?? calendars.first?.id
        }
    }

    func saveDraftEvent() {
        guard let calendarID = draftCalendarID ?? calendars.first(where: { !$0.isReadOnly })?.id,
              let calendar = calendars.first(where: { $0.id == calendarID }) else {
            statusMessage = "Select a calendar first."
            return
        }
        guard !calendar.isReadOnly else {
            statusMessage = "Selected calendar is read-only."
            return
        }

        let trimmedTitle = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveTitle = trimmedTitle.isEmpty ? "(No title)" : trimmedTitle
        let endDate = draftEndDate > draftStartDate ? draftEndDate : draftStartDate.addingTimeInterval(1800)
        let trimmedRRule = draftRRule.trimmingCharacters(in: .whitespacesAndNewlines)
        let rruleValue = trimmedRRule.isEmpty ? nil : trimmedRRule
        let sendUpdates: GoogleSendUpdates = sendUpdatesNone ? .none : .all

        let existing = selectedEvent
        let operation: MutationOperation = existing == nil ? .create : .update
        let event = Event(
            id: existing?.id ?? UUID(),
            calendarID: calendarID,
            remoteID: existing?.remoteID,
            iCalUID: existing?.iCalUID,
            title: effectiveTitle,
            notes: draftNotes.isEmpty ? nil : draftNotes,
            location: draftLocation.isEmpty ? nil : draftLocation,
            meetingURL: existing?.meetingURL,
            startDate: draftStartDate,
            endDate: endDate,
            timeZoneID: existing?.timeZoneID ?? TimeZone.current.identifier,
            isAllDay: draftIsAllDay,
            rrule: rruleValue,
            recurrenceEndDate: nil,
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
            transparency: existing?.transparency ?? .opaque,
            visibility: existing?.visibility ?? .default,
            colorID: existing?.colorID,
            conferenceJSON: existing?.conferenceJSON,
            remindersJSON: existing?.remindersJSON
        )

        Task {
            do {
                let effectiveScope: RecurrenceEditScope = (event.rrule != nil || event.recurringMasterID != nil)
                    ? recurrenceScope
                    : .all
                let payload = PendingMutationPayload(
                    calendarID: calendar.id,
                    remoteID: existing?.remoteID,
                    expectedETag: existing?.eTag,
                    sendUpdates: sendUpdates,
                    recurrenceScope: effectiveScope,
                    splitStartDate: effectiveScope == .thisAndFollowing ? draftStartDate : nil,
                    occurrenceOriginalStart: existing?.recurrenceID ?? existing?.startDate,
                    eventSnapshot: event
                )
                try await coordinator.enqueueEventMutation(
                    accountID: calendar.accountID,
                    event: event,
                    operation: operation,
                    payload: payload,
                    flushImmediately: true
                )
                statusMessage = "\(operation.rawValue.capitalized) saved (sendUpdates=\(sendUpdates.rawValue))"
                if existing == nil {
                    clearEditor()
                }
                await reloadFromDatabase()
            } catch {
                statusMessage = "Save failed: \(error.localizedDescription)"
            }
        }
    }

    func deleteSelectedEvent() {
        guard let event = selectedEvent,
              let calendar = calendars.first(where: { $0.id == event.calendarID }) else {
            return
        }
        let sendUpdates: GoogleSendUpdates = sendUpdatesNone ? .none : .all
        let effectiveScope: RecurrenceEditScope = (event.rrule != nil || event.recurringMasterID != nil)
            ? recurrenceScope
            : .all

        Task {
            do {
                let payload = PendingMutationPayload(
                    calendarID: calendar.id,
                    remoteID: event.remoteID,
                    expectedETag: event.eTag,
                    sendUpdates: sendUpdates,
                    recurrenceScope: effectiveScope,
                    splitStartDate: effectiveScope == .thisAndFollowing ? event.startDate : nil,
                    occurrenceOriginalStart: event.recurrenceID ?? event.startDate,
                    eventSnapshot: event
                )
                try await coordinator.enqueueEventMutation(
                    accountID: calendar.accountID,
                    event: event,
                    operation: .delete,
                    payload: payload,
                    flushImmediately: true
                )
                statusMessage = "Delete queued/sent (sendUpdates=\(sendUpdates.rawValue))"
                clearEditor()
                await reloadFromDatabase()
            } catch {
                statusMessage = "Delete failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Conflicts & Logs

    func reapplyConflict(_ conflict: SyncConflict) {
        Task {
            do {
                try await coordinator.reapplyConflict(conflict)
                statusMessage = "Re-applied local edit for \(conflict.eventTitle)"
                await reloadFromDatabase()
            } catch {
                statusMessage = "Re-apply failed: \(error.localizedDescription)"
            }
        }
    }

    func dismissConflict(_ conflict: SyncConflict) {
        Task {
            await coordinator.dismissConflict(id: conflict.id)
            await refreshCoordinatorSnapshots()
        }
    }

    func exportLogs() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "takt-redacted-logs.txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try logBuffer.exportText().write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Exported redacted logs."
        } catch {
            statusMessage = "Log export failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Data Loading

    func reloadFromDatabase() async {
        do {
            let loadedAccounts = try await eventStore.fetchAccounts()
            let loadedCalendars = try await eventStore.fetchCalendars()
            let loadedEvents = try await eventStore.fetchAllEvents(limit: 500)
            accounts = loadedAccounts
            calendars = loadedCalendars.sorted { lhs, rhs in
                if lhs.accountID != rhs.accountID {
                    return lhs.accountID.uuidString < rhs.accountID.uuidString
                }
                if lhs.isPrimary != rhs.isPrimary {
                    return lhs.isPrimary && !rhs.isPrimary
                }
                return lhs.title < rhs.title
            }
            events = loadedEvents
            if draftCalendarID == nil {
                draftCalendarID = calendars.first(where: { !$0.isReadOnly })?.id ?? calendars.first?.id
            }
            await refreshCoordinatorSnapshots()
        } catch {
            statusMessage = "DB load error: \(error.localizedDescription)"
        }
    }

    private func refreshCoordinatorSnapshots() async {
        let states = await coordinator.snapshotStates()
        var stateMap: [UUID: AccountSyncState] = [:]
        for state in states {
            stateMap[state.accountID] = state
        }
        for account in accounts where stateMap[account.id] == nil {
            let pendingCount = (try? await eventStore.countPendingMutations(accountID: account.id)) ?? 0
            stateMap[account.id] = AccountSyncState(accountID: account.id, pendingMutationCount: pendingCount)
        }
        accountStates = stateMap
        conflicts = await coordinator.snapshotConflicts()
        logEntries = logBuffer.entries()
    }

    private func resolveClientConfigForSignIn() -> GoogleOAuthClientConfig? {
        if let clientConfig { return clientConfig }
        for account in accounts where account.provider == .google {
            if let tokens = try? keychainStore.loadTokens(for: account.id),
               let config = tokens.clientConfig {
                clientConfig = config
                return config
            }
        }
        if hasDefaultLocalSecret {
            loadDefaultLocalSecret()
            return clientConfig
        }
        return nil
    }
}

struct UglyMVPView: View {
    @StateObject private var vm = UglyMVPViewModel()

    var body: some View {
        VStack(spacing: 0) {
            topControlsBar
            Divider()
            conflictBanners
            HSplitView {
                accountsAndCalendarsPane
                    .frame(minWidth: 280, idealWidth: 320, maxWidth: 420)
                eventsListPane
                    .frame(minWidth: 320, idealWidth: 420)
                eventEditorPane
                    .frame(minWidth: 280, idealWidth: 340)
            }
            Divider()
            logDrawerSection
        }
    }

    // MARK: - Top Controls

    private var topControlsBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Takt 0.5 Ugly MVP")
                    .font(.headline)

                Divider().frame(height: 18)

                Button("Import client_secret.json…") {
                    vm.importClientSecretJSON()
                }

                if vm.hasDefaultLocalSecret {
                    Button("Use Local Secret") {
                        vm.loadDefaultLocalSecret()
                    }
                }

                if let config = vm.clientConfig {
                    Text(config.redactedSummary)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }

                Divider().frame(height: 18)

                if vm.isSigningIn {
                    Button("Cancel Sign-In") {
                        vm.cancelSignIn()
                    }
                } else {
                    Button("Sign in with Google") {
                        vm.signInWithGoogle()
                    }
                }

                Button("Sync Now") {
                    vm.syncAll()
                }

                Button("Reset Cloud Cache") {
                    vm.resetCloudCache()
                }

                Spacer()

                Text(vm.networkState.isSatisfied ? "Online" : "Offline")
                    .font(.caption.monospaced())
                    .foregroundStyle(vm.networkState.isSatisfied ? .green : .red)

                Text("Queue: \(vm.totalPendingMutations)")
                    .font(.caption.monospaced())

                Button(vm.showLogDrawer ? "Hide Logs" : "Show Logs") {
                    vm.showLogDrawer.toggle()
                }
            }

            Text(vm.statusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }

    // MARK: - Conflicts

    @ViewBuilder
    private var conflictBanners: some View {
        if !vm.conflicts.isEmpty {
            VStack(spacing: 4) {
                ForEach(vm.conflicts) { conflict in
                    HStack {
                        Text("412 Conflict: '\(conflict.eventTitle)' updated remotely (server won).")
                            .font(.caption)
                        Spacer()
                        Button("Re-apply mine") {
                            vm.reapplyConflict(conflict)
                        }
                        Button("Dismiss") {
                            vm.dismissConflict(conflict)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.2))
                }
            }
            Divider()
        }
    }

    // MARK: - Accounts & Calendars

    private var accountsAndCalendarsPane: some View {
        List {
            Section("Accounts (\(vm.accounts.count))") {
                if vm.accounts.isEmpty {
                    Text("No accounts connected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(vm.accounts) { account in
                    let state = vm.accountStates[account.id]
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(account.displayName).font(.subheadline.bold())
                            Spacer()
                            if state?.needsReauth == true {
                                Text("REAUTH").font(.caption2.monospaced()).foregroundStyle(.red)
                            }
                            if state?.isSyncing == true {
                                Text("SYNCING").font(.caption2.monospaced()).foregroundStyle(.blue)
                            }
                        }
                        Text("\(account.provider.rawValue) · \(account.emailOrHandle ?? "-")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let state {
                            let lastSync = state.lastSuccessfulSync.map { $0.formatted(date: .omitted, time: .shortened) } ?? "never"
                            Text("last=\(lastSync) pending=\(state.pendingMutationCount) backoff=\(Int(state.backoffSeconds ?? 0))s")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            if let err = state.lastErrorSummary {
                                Text(err)
                                    .font(.caption2)
                                    .foregroundStyle(.red)
                            }
                        }
                        HStack {
                            Button("Sync") { vm.syncAccount(id: account.id) }
                                .controlSize(.small)
                            Button("Sign Out", role: .destructive) { vm.signOut(account: account) }
                                .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            Section("Calendars (\(vm.calendars.count))") {
                ForEach(vm.calendars) { cal in
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(
                            isOn: Binding(
                                get: { cal.isVisible },
                                set: { vm.toggleCalendarVisibility(cal, isVisible: $0) }
                            )
                        ) {
                            HStack {
                                Text(cal.title)
                                if cal.isPrimary {
                                    Text("[PRIMARY]").font(.caption2.monospaced())
                                }
                                if cal.isReadOnly {
                                    Text("[RO]").font(.caption2.monospaced()).foregroundStyle(.secondary)
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            Text("role=\(cal.accessRole.rawValue)")
                            Text("colorId=\(cal.colorID ?? "-")")
                            Text("syncTokLen=\(cal.syncToken?.count ?? 0)")
                            Spacer()
                            Button("Clear Token") {
                                vm.clearSyncToken(for: cal)
                            }
                            .controlSize(.mini)
                        }
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Events List

    private var eventsListPane: some View {
        List(vm.events, selection: Binding(
            get: { vm.selectedEventID },
            set: { id in
                if let id, let event = vm.events.first(where: { $0.id == id }) {
                    vm.loadEventIntoEditor(event)
                }
            }
        )) { event in
            let calTitle = vm.calendars.first(where: { $0.id == event.calendarID })?.title ?? "?"
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(event.title)
                        .font(.subheadline.weight(event.status == .cancelled ? .regular : .medium))
                        .strikethrough(event.status == .cancelled)
                    Spacer()
                    if event.isDirty {
                        Text("DIRTY").font(.caption2.monospaced()).foregroundStyle(.orange)
                    }
                    Text(event.status.rawValue)
                        .font(.caption2.monospaced())
                        .foregroundStyle(event.status == .cancelled ? .red : .secondary)
                }
                Text("\(formatDateRange(event)) · \(calTitle)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(
                    "master=\(event.recurringMasterID?.uuidString.prefix(8) ?? "-") " +
                        "recID=\(event.recurrenceID.map { String(Int($0.timeIntervalSince1970)) } ?? "-") " +
                        "rrule=\(event.rrule ?? "-") etag=\(event.eTag ?? "-")"
                )
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
            .tag(event.id)
        }
    }

    // MARK: - Event Editor

    private var eventEditorPane: some View {
        Form {
            Section(vm.isEditingExistingEvent ? "Edit Event" : "New Event") {
                Picker("Calendar", selection: $vm.draftCalendarID) {
                    ForEach(vm.calendars) { cal in
                        Text(cal.isReadOnly ? "\(cal.title) (RO)" : cal.title).tag(UUID?.some(cal.id))
                    }
                }
                .disabled(vm.isEditingExistingEvent)

                TextField("Title", text: $vm.draftTitle)
                TextField("Location", text: $vm.draftLocation)
                TextField("Notes", text: $vm.draftNotes)
                TextField("RRULE (optional)", text: $vm.draftRRule)
                Toggle("All Day", isOn: $vm.draftIsAllDay)
                DatePicker("Start", selection: $vm.draftStartDate)
                DatePicker("End", selection: $vm.draftEndDate)
                Toggle("sendUpdates=none (safe default)", isOn: $vm.sendUpdatesNone)

                if vm.isEditingRecurringEvent || !vm.draftRRule.isEmpty {
                    Picker("Recurring Scope", selection: $vm.recurrenceScope) {
                        ForEach(RecurrenceEditScope.allCases, id: \.self) { scope in
                            Text(scope.displayName).tag(scope)
                        }
                    }
                }

                HStack {
                    Button("New") {
                        vm.clearEditor()
                    }
                    Button("Save") {
                        vm.saveDraftEvent()
                    }
                    .keyboardShortcut(.return, modifiers: .command)

                    if vm.isEditingExistingEvent {
                        Button("Delete", role: .destructive) {
                            vm.deleteSelectedEvent()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Redacted Diagnostics Drawer

    @ViewBuilder
    private var logDrawerSection: some View {
        if vm.showLogDrawer {
            VStack(spacing: 4) {
                HStack {
                    Text("Redacted Diagnostic Log (\(vm.logEntries.count))")
                        .font(.caption.bold())
                    Spacer()
                    Button("Clear") {
                        vm.logBuffer.clear()
                    }
                    .controlSize(.small)
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(vm.logBuffer.exportText(), forType: .string)
                        vm.statusMessage = "Copied redacted logs to clipboard."
                    }
                    .controlSize(.small)
                    Button("Export…") {
                        vm.exportLogs()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(vm.logEntries.reversed()) { entry in
                            Text(entry.formattedLine)
                                .font(.caption2.monospaced())
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
                }
                .frame(height: 150)
            }
        }
    }

    private func formatDateRange(_ event: Event) -> String {
        if event.isAllDay {
            return "\(event.startDate.formatted(date: .abbreviated, time: .omitted)) (all-day)"
        }
        let start = event.startDate.formatted(date: .abbreviated, time: .shortened)
        let end = event.endDate.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}
