import CalendarCore
import CalendarStorage
import Foundation

// MARK: - Redacted Log Ring Buffer

/// Thread-safe ring buffer for safe-by-construction diagnostic logs.
/// Never store OAuth tokens, client secrets, emails, or event titles in entries.
public final class RedactedLogBuffer: RedactedLogSink, @unchecked Sendable {
    private let capacity: Int
    private let lock = NSLock()
    private var storage: [RedactedLogEntry] = []
    private var continuations: [UUID: AsyncStream<[RedactedLogEntry]>.Continuation] = [:]
    private let onEntry: (@Sendable (RedactedLogEntry) -> Void)?

    public init(capacity: Int = 500, onEntry: (@Sendable (RedactedLogEntry) -> Void)? = nil) {
        self.capacity = max(1, capacity)
        self.onEntry = onEntry
    }

    public func log(_ entry: RedactedLogEntry) {
        let snapshot: [RedactedLogEntry]
        let listeners: [AsyncStream<[RedactedLogEntry]>.Continuation]
        lock.lock()
        storage.append(entry)
        if storage.count > capacity {
            storage.removeFirst(storage.count - capacity)
        }
        snapshot = storage
        listeners = Array(continuations.values)
        lock.unlock()

        onEntry?(entry)
        for continuation in listeners {
            continuation.yield(snapshot)
        }
    }

    public func entries() -> [RedactedLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    public func clear() {
        let listeners: [AsyncStream<[RedactedLogEntry]>.Continuation]
        lock.lock()
        storage.removeAll(keepingCapacity: true)
        listeners = Array(continuations.values)
        lock.unlock()

        for continuation in listeners {
            continuation.yield([])
        }
    }

    public func updates() -> AsyncStream<[RedactedLogEntry]> {
        let id = UUID()
        return AsyncStream { continuation in
            lock.lock()
            let initial = storage
            continuations[id] = continuation
            lock.unlock()

            continuation.yield(initial)
            continuation.onTermination = { [weak self] _ in
                self?.removeContinuation(id: id)
            }
        }
    }

    public func exportText() -> String {
        let snapshot = entries()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        #if arch(arm64)
        let arch = "arm64"
        #elseif arch(x86_64)
        let arch = "x86_64"
        #else
        let arch = "unknown"
        #endif

        var lines: [String] = [
            "# Takt Redacted Sync Diagnostics",
            "# Generated: \(formatter.string(from: Date()))",
            "# macOS: \(osVersion) (\(arch))",
            "# Entries: \(snapshot.count)",
            ""
        ]
        lines.append(contentsOf: snapshot.map(\.formattedLine))
        return lines.joined(separator: "\n")
    }

    private func removeContinuation(id: UUID) {
        lock.lock()
        continuations.removeValue(forKey: id)
        lock.unlock()
    }
}

// MARK: - Multi-Account Sync Coordinator

public actor SyncCoordinator {
    public static let backgroundBackoffSchedule: [TimeInterval] = [30, 60, 120, 300, 900]

    private let eventStore: EventStore
    private let keychainStore: any KeychainStoreProtocol
    private let oauthClient: any GoogleOAuthClientProtocol
    private let networkMonitor: (any NetworkPathMonitoring)?
    private let session: URLSession
    private let baseURL: URL
    public let logBuffer: RedactedLogBuffer
    private let defaultClientConfig: GoogleOAuthClientConfig?

    private var syncActors: [UUID: GoogleSyncActor] = [:]
    private var activeSyncTasks: [UUID: Task<SyncResult, Never>] = [:]
    private var retryTasks: [UUID: Task<Void, Never>] = [:]
    private var periodicSyncTask: Task<Void, Never>?
    private var accountStates: [UUID: AccountSyncState] = [:]
    private var accountEpochs: [UUID: Int] = [:]
    private var failureCounts: [UUID: Int] = [:]
    private var conflicts: [SyncConflict] = []
    private var networkState: NetworkPathState
    private var hasReceivedNetworkUpdate = false
    private var networkMonitorTask: Task<Void, Never>?
    private let reconnectSettleDelay: Duration
    private var changeContinuations: [UUID: AsyncStream<Void>.Continuation] = [:]

    public init(
        eventStore: EventStore,
        keychainStore: any KeychainStoreProtocol,
        oauthClient: any GoogleOAuthClientProtocol,
        networkMonitor: (any NetworkPathMonitoring)? = nil,
        session: URLSession = .shared,
        baseURL: URL = GoogleSyncActor.defaultBaseURL,
        logBuffer: RedactedLogBuffer = RedactedLogBuffer(),
        defaultClientConfig: GoogleOAuthClientConfig? = nil,
        reconnectSettleDelay: Duration = .zero
    ) {
        self.eventStore = eventStore
        self.keychainStore = keychainStore
        self.oauthClient = oauthClient
        self.networkMonitor = networkMonitor
        self.session = session
        self.baseURL = baseURL
        self.logBuffer = logBuffer
        self.defaultClientConfig = defaultClientConfig
        self.reconnectSettleDelay = reconnectSettleDelay
        self.networkState = networkMonitor?.currentState ?? .online
    }

    // MARK: - Deterministic Backoff Helper

    /// Computes exponential backoff with optional jitter.
    /// Background schedule: `30s -> 60s -> 120s -> 300s -> 900s` cap.
    public static func backoffDelay(
        attempt: Int,
        retryAfter: TimeInterval? = nil,
        jitterFactor: Double = 0.0
    ) -> TimeInterval {
        if let retryAfter, retryAfter.isFinite {
            return min(max(0, retryAfter), GoogleSyncActor.maxRetryAfterSeconds)
        }
        let clampedIndex = min(max(0, attempt), backgroundBackoffSchedule.count - 1)
        let base = backgroundBackoffSchedule[clampedIndex]
        let clampedJitter = jitterFactor.isFinite ? min(max(jitterFactor, 0.0), 1.0) : 0.0
        return base + (base * 0.2 * clampedJitter)
    }

    // MARK: - Network Monitoring

    public func startMonitoringNetwork() {
        guard networkMonitorTask == nil, let networkMonitor else { return }
        networkState = networkMonitor.currentState
        let stream = networkMonitor.stateUpdates()
        networkMonitorTask = Task { [weak self] in
            for await nextState in stream {
                guard !Task.isCancelled else { break }
                await self?.handleNetworkStateChange(nextState)
            }
        }
    }

    public func stopMonitoringNetwork() {
        networkMonitorTask?.cancel()
        networkMonitorTask = nil
    }

    /// Starts a low-frequency periodic background sync loop when network is satisfied.
    public func startPeriodicSync(interval: Duration = .seconds(300)) {
        guard periodicSyncTask == nil else { return }
        periodicSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { break }
                if await self.currentNetworkState().isSatisfied {
                    _ = await self.syncAllAccounts()
                }
            }
        }
    }

    public func stopPeriodicSync() {
        periodicSyncTask?.cancel()
        periodicSyncTask = nil
    }

    /// Call on system wake to cancel stale backoff timers and trigger a sync if online.
    public func handleSystemWake() async {
        guard networkState.isSatisfied else { return }
        for task in retryTasks.values {
            task.cancel()
        }
        retryTasks.removeAll()
        failureCounts.removeAll()
        for accountID in accountStates.keys {
            accountStates[accountID]?.backoffSeconds = nil
        }
        logBuffer.log(
            RedactedLogEntry(
                level: .info,
                category: .lifecycle,
                message: "System wake detected; triggering sync"
            )
        )
        notifyStateChanged()
        _ = await syncAllAccounts()
    }

    private func scheduleRetry(for accountID: UUID, delaySeconds: TimeInterval, epoch: Int) {
        retryTasks[accountID]?.cancel()
        retryTasks.removeValue(forKey: accountID)
        guard networkState.isSatisfied else { return }
        let clampedDelay = delaySeconds.isFinite
            ? min(max(0, delaySeconds), GoogleSyncActor.maxRetryAfterSeconds)
            : 0
        retryTasks[accountID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(clampedDelay))
            guard !Task.isCancelled, let self else { return }
            await self.runScheduledRetry(for: accountID, epoch: epoch)
        }
    }

    private func runScheduledRetry(for accountID: UUID, epoch: Int) async {
        retryTasks.removeValue(forKey: accountID)
        guard !Task.isCancelled,
              (accountEpochs[accountID] ?? 0) == epoch,
              networkState.isSatisfied else {
            return
        }
        _ = await syncAccount(id: accountID)
    }

    public func stateChanges() -> AsyncStream<Void> {
        let id = UUID()
        return AsyncStream { continuation in
            changeContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeChangeContinuation(id: id)
                }
            }
        }
    }

    private func removeChangeContinuation(id: UUID) {
        changeContinuations.removeValue(forKey: id)
    }

    private func notifyStateChanged() {
        for continuation in changeContinuations.values {
            continuation.yield(())
        }
    }

    public func currentNetworkState() -> NetworkPathState {
        networkState
    }

    private func handleNetworkStateChange(_ nextState: NetworkPathState) async {
        let wasInitialized = hasReceivedNetworkUpdate
        let previousState = networkState
        hasReceivedNetworkUpdate = true
        networkState = nextState
        notifyStateChanged()

        guard !wasInitialized || nextState != previousState else {
            return
        }

        if wasInitialized {
            logBuffer.log(
                RedactedLogEntry(
                    level: .info,
                    category: .network,
                    message: nextState.isSatisfied ? "Network became satisfied" : "Network became unsatisfied",
                    metadata: [
                        "constrained": "\(nextState.isConstrained)",
                        "expensive": "\(nextState.isExpensive)"
                    ]
                )
            )
        }

        if wasInitialized && !nextState.isSatisfied {
            for task in retryTasks.values {
                task.cancel()
            }
            retryTasks.removeAll()
        }

        if wasInitialized && !previousState.isSatisfied && nextState.isSatisfied {
            for task in retryTasks.values {
                task.cancel()
            }
            retryTasks.removeAll()
            failureCounts.removeAll()
            for accountID in accountStates.keys {
                accountStates[accountID]?.backoffSeconds = nil
            }
            notifyStateChanged()
            if reconnectSettleDelay > .zero {
                try? await Task.sleep(for: reconnectSettleDelay)
                guard !Task.isCancelled, networkState.isSatisfied else { return }
            }
            _ = await syncAllAccounts()
        }
    }

    // MARK: - Multi-Account Syncing

    public func syncAccount(id: UUID) async -> SyncResult {
        if let existingTask = activeSyncTasks[id] {
            return await existingTask.value
        }

        let epoch = accountEpochs[id] ?? 0
        var state = accountStates[id] ?? AccountSyncState(accountID: id)
        state.isSyncing = true
        state.lastErrorSummary = nil
        accountStates[id] = state
        notifyStateChanged()

        let task = Task<SyncResult, Never> { [weak self] in
            guard let self else { return SyncResult() }
            return await self.runSync(for: id, epoch: epoch)
        }
        activeSyncTasks[id] = task
        let result = await task.value
        if activeSyncTasks[id] == task {
            activeSyncTasks.removeValue(forKey: id)
        }
        return result
    }

    public func syncAllAccounts() async -> [UUID: SyncResult] {
        let accounts = (try? await eventStore.fetchAccounts()) ?? []
        let googleAccountIDs = accounts
            .filter { $0.provider == .google && $0.isEnabled }
            .map(\.id)

        guard !googleAccountIDs.isEmpty else { return [:] }

        return await withTaskGroup(of: (UUID, SyncResult).self) { group in
            for accountID in googleAccountIDs {
                group.addTask {
                    let result = await self.syncAccount(id: accountID)
                    return (accountID, result)
                }
            }

            var results: [UUID: SyncResult] = [:]
            for await (accountID, result) in group {
                results[accountID] = result
            }
            return results
        }
    }

    private func isActiveEpoch(_ epoch: Int, for accountID: UUID, actor: GoogleSyncActor) -> Bool {
        !Task.isCancelled && (accountEpochs[accountID] ?? 0) == epoch && syncActors[accountID] === actor
    }

    private func runSync(for accountID: UUID, epoch: Int) async -> SyncResult {
        let actor = syncActor(for: accountID)
        var state = accountStates[accountID] ?? AccountSyncState(accountID: accountID)

        do {
            let result = try await actor.syncAll()
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }
            let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }

            failureCounts[accountID] = 0
            retryTasks[accountID]?.cancel()
            retryTasks.removeValue(forKey: accountID)
            state.isSyncing = false
            state.needsReauth = false
            state.lastSuccessfulSync = Date()
            state.backoffSeconds = nil
            state.lastErrorSummary = nil
            state.pendingMutationCount = pendingCount
            accountStates[accountID] = state

            if !result.conflictsDetected.isEmpty {
                conflicts.append(contentsOf: result.conflictsDetected)
            }
            notifyStateChanged()
            return result
        } catch GoogleSyncError.needsReauth {
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }
            let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }

            retryTasks[accountID]?.cancel()
            retryTasks.removeValue(forKey: accountID)
            state.isSyncing = false
            state.needsReauth = true
            state.backoffSeconds = nil
            state.lastErrorSummary = GoogleSyncError.needsReauth.errorDescription
            state.pendingMutationCount = pendingCount
            accountStates[accountID] = state
            notifyStateChanged()
            return SyncResult(needsReauth: true)
        } catch let GoogleSyncError.rateLimited(retryAfter) {
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }
            let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }

            let attempt = failureCounts[accountID] ?? 0
            let delay = Self.backoffDelay(attempt: attempt, retryAfter: retryAfter, jitterFactor: Double.random(in: 0...1))
            failureCounts[accountID] = attempt + 1
            state.isSyncing = false
            state.backoffSeconds = delay
            state.lastErrorSummary = GoogleSyncError.rateLimited(retryAfter: delay).errorDescription
            state.pendingMutationCount = pendingCount
            accountStates[accountID] = state
            scheduleRetry(for: accountID, delaySeconds: delay, epoch: epoch)
            notifyStateChanged()
            return SyncResult()
        } catch {
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }
            let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
            guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return SyncResult() }

            let attempt = failureCounts[accountID] ?? 0
            let delay = Self.backoffDelay(attempt: attempt, jitterFactor: Double.random(in: 0...1))
            failureCounts[accountID] = attempt + 1
            state.isSyncing = false
            state.backoffSeconds = delay
            state.lastErrorSummary = (error as? LocalizedError)?.errorDescription ?? "Sync failed."
            state.pendingMutationCount = pendingCount
            accountStates[accountID] = state
            scheduleRetry(for: accountID, delaySeconds: delay, epoch: epoch)
            logBuffer.log(
                RedactedLogEntry(
                    level: .error,
                    category: .sync,
                    message: "Account sync failed",
                    accountTag: RedactedLogEntry.accountTag(accountID),
                    metadata: ["backoffSec": "\(Int(delay))"]
                )
            )
            notifyStateChanged()
            return SyncResult()
        }
    }

    // MARK: - Mutations & Conflict Resolution

    public func enqueueEventMutation(
        accountID: UUID,
        event: Event,
        operation: MutationOperation,
        payload: PendingMutationPayload,
        flushImmediately: Bool = true
    ) async throws {
        let shouldOverwriteLocalRow: Bool
        switch operation {
        case .create:
            shouldOverwriteLocalRow = true
        case .update:
            let isRecurringMaster = event.rrule != nil && event.recurringMasterID == nil
            shouldOverwriteLocalRow = !isRecurringMaster || payload.recurrenceScope == .all
        case .delete:
            shouldOverwriteLocalRow = false
        }
        if shouldOverwriteLocalRow {
            var dirtyEvent = event
            dirtyEvent.isDirty = true
            dirtyEvent.updatedAt = Date()
            try await eventStore.upsertEvents([dirtyEvent])
            if let attendees = payload.attendees {
                try await eventStore.replaceAttendees(attendees, forEventID: event.id)
            }
        }

        let payloadData = try JSONEncoder().encode(payload)
        let payloadJSON = String(data: payloadData, encoding: .utf8) ?? "{}"
        let mutation = PendingMutation(
            accountID: accountID,
            entityType: "event",
            entityID: event.id,
            operation: operation,
            payloadJSON: payloadJSON
        )
        try await eventStore.enqueueMutation(mutation)

        var state = accountStates[accountID] ?? AccountSyncState(accountID: accountID)
        state.pendingMutationCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
        accountStates[accountID] = state
        notifyStateChanged()

        if flushImmediately && networkState.isSatisfied {
            let epoch = accountEpochs[accountID] ?? 0
            let actor = syncActor(for: accountID)
            do {
                let flushResult = try await actor.flushPendingMutations()
                guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return }
                let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
                guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return }
                if !flushResult.conflicts.isEmpty {
                    conflicts.append(contentsOf: flushResult.conflicts)
                }
                var updatedState = accountStates[accountID] ?? state
                updatedState.lastErrorSummary = nil
                updatedState.pendingMutationCount = pendingCount
                accountStates[accountID] = updatedState
                notifyStateChanged()
            } catch GoogleSyncError.needsReauth {
                guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return }
                var updatedState = accountStates[accountID] ?? state
                updatedState.needsReauth = true
                updatedState.lastErrorSummary = GoogleSyncError.needsReauth.errorDescription
                accountStates[accountID] = updatedState
                notifyStateChanged()
            } catch {
                guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return }
                let pendingCount = (try? await eventStore.countPendingMutations(accountID: accountID)) ?? 0
                guard isActiveEpoch(epoch, for: accountID, actor: actor) else { return }
                var updatedState = accountStates[accountID] ?? state
                updatedState.lastErrorSummary = (error as? LocalizedError)?.errorDescription ?? "Failed to sync change."
                updatedState.pendingMutationCount = pendingCount
                accountStates[accountID] = updatedState
                logBuffer.log(
                    RedactedLogEntry(
                        level: .error,
                        category: .mutation,
                        message: "Immediate mutation flush failed; kept queued",
                        accountTag: RedactedLogEntry.accountTag(accountID)
                    )
                )
                notifyStateChanged()
            }
        }
    }

    public func reapplyConflict(_ conflict: SyncConflict) async throws {
        conflicts.removeAll { $0.id == conflict.id }
        guard let localSnapshot = conflict.localSnapshot else { return }

        let payload = PendingMutationPayload(
            calendarID: conflict.calendarID,
            remoteID: conflict.remoteID,
            expectedETag: conflict.serverETag,
            forceOverwrite: true,
            sendUpdates: conflict.sendUpdates,
            recurrenceScope: .all,
            eventSnapshot: localSnapshot
        )
        try await enqueueEventMutation(
            accountID: conflict.accountID,
            event: localSnapshot,
            operation: .update,
            payload: payload,
            flushImmediately: true
        )
    }

    public func dismissConflict(id: UUID) {
        conflicts.removeAll { $0.id == id }
        notifyStateChanged()
    }

    // MARK: - Sign-Out & Safe Cache Reset

    public func signOutAccount(id: UUID) async throws {
        // Invalidate epoch and purge in-memory state before any await so in-flight syncs cannot resurrect this account.
        accountEpochs[id, default: 0] += 1
        activeSyncTasks[id]?.cancel()
        activeSyncTasks.removeValue(forKey: id)
        retryTasks[id]?.cancel()
        retryTasks.removeValue(forKey: id)
        syncActors.removeValue(forKey: id)
        accountStates.removeValue(forKey: id)
        failureCounts.removeValue(forKey: id)
        conflicts.removeAll { $0.accountID == id }
        notifyStateChanged()

        if let tokens = try? keychainStore.loadTokens(for: id) {
            await oauthClient.revokeToken(tokens.refreshToken)
        }
        try? keychainStore.deleteTokens(for: id)
        try await eventStore.deleteAccountAndData(accountID: id)

        logBuffer.log(
            RedactedLogEntry(
                level: .info,
                category: .lifecycle,
                message: "Signed out account and purged local data",
                accountTag: RedactedLogEntry.accountTag(id)
            )
        )
        notifyStateChanged()
    }

    public func resetCloudCache() async throws {
        let knownIDs = Set(accountStates.keys)
            .union(syncActors.keys)
            .union(activeSyncTasks.keys)
        for accountID in knownIDs {
            accountEpochs[accountID, default: 0] += 1
        }
        for task in activeSyncTasks.values {
            task.cancel()
        }
        activeSyncTasks.removeAll()
        for task in retryTasks.values {
            task.cancel()
        }
        retryTasks.removeAll()
        syncActors.removeAll()
        failureCounts.removeAll()
        conflicts.removeAll()

        try await eventStore.resetCloudCache()
        for accountID in accountStates.keys {
            accountStates[accountID]?.lastSuccessfulSync = nil
            accountStates[accountID]?.backoffSeconds = nil
            accountStates[accountID]?.pendingMutationCount = 0
            accountStates[accountID]?.isSyncing = false
        }

        logBuffer.log(
            RedactedLogEntry(
                level: .info,
                category: .storage,
                message: "Reset cloud cache while preserving local accounts"
            )
        )
        notifyStateChanged()
    }

    // MARK: - Snapshots & Actor Access

    public func snapshotStates() -> [AccountSyncState] {
        accountStates.values.sorted { $0.accountID.uuidString < $1.accountID.uuidString }
    }

    public func snapshotConflicts() -> [SyncConflict] {
        conflicts
    }

    public func syncActor(for accountID: UUID) -> GoogleSyncActor {
        if let existing = syncActors[accountID] {
            return existing
        }
        let actor = GoogleSyncActor(
            accountID: accountID,
            eventStore: eventStore,
            keychainStore: keychainStore,
            oauthClient: oauthClient,
            session: session,
            baseURL: baseURL,
            logSink: logBuffer,
            defaultClientConfig: defaultClientConfig
        )
        syncActors[accountID] = actor
        return actor
    }
}
