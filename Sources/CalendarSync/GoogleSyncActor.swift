import CalendarCore
import CalendarStorage
import Foundation

// MARK: - Sync Errors

public enum GoogleSyncError: LocalizedError, Sendable, Equatable {
    case noTokens
    case needsReauth
    case httpError(statusCode: Int, reason: String?)
    case rateLimited(retryAfter: TimeInterval?)
    case gone410
    case conflict412(serverETag: String?)
    case notFound404
    case invalidURL
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noTokens:
            return "No OAuth tokens stored for this Google account."
        case .needsReauth:
            return "Google session expired or was revoked. Please reconnect."
        case let .httpError(statusCode, reason):
            if let reason, !reason.isEmpty {
                return "Google Calendar API error (HTTP \(statusCode): \(reason))."
            }
            return "Google Calendar API error (HTTP \(statusCode))."
        case let .rateLimited(retryAfter):
            if let retryAfter {
                return "Google Calendar API rate limited (retry after \(Int(retryAfter))s)."
            }
            return "Google Calendar API rate limited."
        case .gone410:
            return "Sync token expired (HTTP 410 Gone)."
        case .conflict412:
            return "Remote event was modified concurrently (HTTP 412 Precondition Failed)."
        case .notFound404:
            return "Remote resource was not found (HTTP 404)."
        case .invalidURL:
            return "Failed to construct Google Calendar API URL."
        case let .decodingFailed(detail):
            return "Failed to decode Google Calendar API response: \(detail)"
        }
    }
}

// MARK: - Per-Account Google Sync Actor

public actor GoogleSyncActor {
    public static let defaultBaseURL = URL(string: "https://www.googleapis.com/calendar/v3")!

    public let accountID: UUID
    private let eventStore: EventStore
    private let keychainStore: any KeychainStoreProtocol
    private let oauthClient: any GoogleOAuthClientProtocol
    private let session: URLSession
    private let baseURL: URL
    private let logSink: (any RedactedLogSink)?
    private let defaultClientConfig: GoogleOAuthClientConfig?

    private var refreshTask: Task<OAuthTokens, Error>?
    public private(set) var needsReauth: Bool = false

    public init(
        accountID: UUID,
        eventStore: EventStore,
        keychainStore: any KeychainStoreProtocol,
        oauthClient: any GoogleOAuthClientProtocol,
        session: URLSession = .shared,
        baseURL: URL = GoogleSyncActor.defaultBaseURL,
        logSink: (any RedactedLogSink)? = nil,
        defaultClientConfig: GoogleOAuthClientConfig? = nil
    ) {
        self.accountID = accountID
        self.eventStore = eventStore
        self.keychainStore = keychainStore
        self.oauthClient = oauthClient
        self.session = session
        self.baseURL = baseURL
        self.logSink = logSink
        self.defaultClientConfig = defaultClientConfig
    }

    public func resetReauthState() {
        needsReauth = false
    }

    // MARK: - Single-Flight Token Refresh

    public func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let existingTokens = try keychainStore.loadTokens(for: accountID) else {
            throw GoogleSyncError.noTokens
        }

        if !forceRefresh && !existingTokens.isExpired(leeway: 120) {
            needsReauth = false
            return existingTokens.accessToken
        }

        if let inFlight = refreshTask {
            let refreshed = try await inFlight.value
            return refreshed.accessToken
        }

        guard let config = existingTokens.clientConfig ?? defaultClientConfig else {
            throw GoogleOAuthError.missingClientConfig
        }

        let task = Task<OAuthTokens, Error> { [oauthClient, keychainStore, accountID] in
            var refreshed = try await oauthClient.refreshTokens(existingTokens: existingTokens, config: config)
            if refreshed.refreshToken.isEmpty {
                refreshed.refreshToken = existingTokens.refreshToken
            }
            if refreshed.clientConfig == nil {
                refreshed.clientConfig = existingTokens.clientConfig ?? config
            }
            try keychainStore.saveTokens(refreshed, for: accountID)
            return refreshed
        }

        refreshTask = task
        defer { refreshTask = nil }

        do {
            let refreshed = try await task.value
            needsReauth = false
            emitLog(level: .info, category: .oauth, message: "Refreshed access token")
            return refreshed.accessToken
        } catch let error as GoogleOAuthError where error == .invalidGrant {
            needsReauth = true
            emitLog(level: .warning, category: .oauth, message: "Token refresh failed with invalid_grant")
            throw GoogleSyncError.needsReauth
        }
    }

    // MARK: - Full Account Sync

    public func syncAll() async throws -> SyncResult {
        let flushResult = try await flushPendingMutations()
        let calendars = try await syncCalendarList()

        var totalUpserted = 0
        var totalDeleted = 0
        var fullResyncs = 0

        for calendar in calendars {
            let result = try await syncCalendarEvents(calendar)
            totalUpserted += result.upserted
            totalDeleted += result.deleted
            if result.triggeredFullResync {
                fullResyncs += 1
            }
        }

        emitLog(
            level: .info,
            category: .sync,
            message: "Account sync completed",
            metadata: [
                "calendars": "\(calendars.count)",
                "upserted": "\(totalUpserted)",
                "deleted": "\(totalDeleted)",
                "fullResyncs": "\(fullResyncs)",
                "flushed": "\(flushResult.flushed)",
                "conflicts": "\(flushResult.conflicts.count)"
            ]
        )

        return SyncResult(
            calendarsSynced: calendars.count,
            eventsUpserted: totalUpserted,
            eventsDeleted: totalDeleted,
            fullResyncsTriggered: fullResyncs,
            mutationsFlushed: flushResult.flushed,
            conflictsDetected: flushResult.conflicts,
            needsReauth: false
        )
    }

    // MARK: - Calendar List Sync

    public func syncCalendarList() async throws -> [CalendarSource] {
        var pageToken: String?
        var fetchedEntries: [GoogleCalendarListEntry] = []

        repeat {
            var queryItems = [
                URLQueryItem(name: "minAccessRole", value: "freeBusyReader"),
                URLQueryItem(name: "showHidden", value: "false")
            ]
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }

            let url = try makeURL(pathSegments: ["users", "me", "calendarList"], queryItems: queryItems)
            let (data, _) = try await performRequest(url: url, method: "GET")
            let response: GoogleCalendarListResponse
            do {
                response = try JSONDecoder().decode(GoogleCalendarListResponse.self, from: data)
            } catch {
                throw GoogleSyncError.decodingFailed("calendarList")
            }

            if let items = response.items {
                fetchedEntries.append(contentsOf: items)
            }
            pageToken = response.nextPageToken
        } while pageToken != nil

        let existingCalendars = try await eventStore.fetchCalendars(accountID: accountID)
        let existingByRemoteID = Dictionary(uniqueKeysWithValues: existingCalendars.map { ($0.remoteID, $0) })

        var syncedCalendars: [CalendarSource] = []
        var activeRemoteIDs: Set<String> = []
        for entry in fetchedEntries {
            activeRemoteIDs.insert(entry.id)
            let mapped = entry.toDomain(
                accountID: accountID,
                existingCalendar: existingByRemoteID[entry.id]
            )
            syncedCalendars.append(mapped)
        }

        if !syncedCalendars.isEmpty {
            try await eventStore.saveCalendars(syncedCalendars)
        }

        let pendingMutations = try await eventStore.fetchPendingMutations(accountID: accountID)
        let decoder = JSONDecoder()
        let calendarsWithPendingMutations: Set<UUID> = Set(
            pendingMutations.compactMap { mutation in
                guard let data = mutation.payloadJSON.data(using: .utf8),
                      let payload = try? decoder.decode(PendingMutationPayload.self, from: data) else {
                    return nil
                }
                return payload.calendarID
            }
        )

        var deletedCount = 0
        for existing in existingCalendars where !activeRemoteIDs.contains(existing.remoteID) {
            let events = try await eventStore.fetchEvents(calendarID: existing.id)
            let hasDirtyEvents = events.contains { $0.isDirty }
            if !hasDirtyEvents && !calendarsWithPendingMutations.contains(existing.id) {
                try await eventStore.deleteCalendar(id: existing.id)
                deletedCount += 1
            }
        }

        emitLog(
            level: .info,
            category: .sync,
            message: "Calendar list synced",
            metadata: ["count": "\(syncedCalendars.count)", "removed": "\(deletedCount)"]
        )

        return syncedCalendars
    }

    // MARK: - Event Sync (Full + Incremental + 410 Gone Recovery)

    public func syncCalendarEvents(
        _ calendar: CalendarSource
    ) async throws -> (upserted: Int, deleted: Int, triggeredFullResync: Bool) {
        let calTag = RedactedLogEntry.calendarTag(calendar.id)

        do {
            let result = try await pullAndCommitCalendarEvents(
                calendar: calendar,
                syncToken: calendar.syncToken,
                deleteNonDirtyBeforeCommit: false
            )
            emitLog(
                level: .info,
                category: .sync,
                message: "Calendar events synced",
                metadata: [
                    "cal": calTag,
                    "mode": calendar.syncToken == nil ? "full" : "delta",
                    "upserted": "\(result.upserted)",
                    "deleted": "\(result.deleted)",
                    "syncTokenLen": "\(result.syncTokenLength)"
                ]
            )
            return (result.upserted, result.deleted, false)
        } catch GoogleSyncError.gone410 where calendar.syncToken != nil {
            emitLog(
                level: .warning,
                category: .sync,
                message: "Received 410 Gone; clearing syncToken and running full resync",
                httpStatus: 410,
                metadata: ["cal": calTag]
            )
            var cleared = calendar
            cleared.syncToken = nil
            let result = try await pullAndCommitCalendarEvents(
                calendar: cleared,
                syncToken: nil,
                deleteNonDirtyBeforeCommit: true
            )
            emitLog(
                level: .info,
                category: .sync,
                message: "Full resync after 410 completed",
                metadata: [
                    "cal": calTag,
                    "upserted": "\(result.upserted)",
                    "deleted": "\(result.deleted)",
                    "syncTokenLen": "\(result.syncTokenLength)"
                ]
            )
            return (result.upserted, result.deleted, true)
        }
    }

    private func pullAndCommitCalendarEvents(
        calendar: CalendarSource,
        syncToken: String?,
        deleteNonDirtyBeforeCommit: Bool
    ) async throws -> (upserted: Int, deleted: Int, syncTokenLength: Int) {
        var pageToken: String?
        var finalSyncToken: String?
        var allItems: [GoogleEventDTO] = []

        repeat {
            var queryItems: [URLQueryItem] = [
                URLQueryItem(name: "singleEvents", value: "false"),
                URLQueryItem(name: "maxResults", value: "2500")
            ]
            if let syncToken {
                // Google forbids timeMin/timeMax/orderBy/q/showDeleted=false when syncToken is set.
                queryItems.append(URLQueryItem(name: "syncToken", value: syncToken))
            } else {
                queryItems.append(URLQueryItem(name: "showDeleted", value: "false"))
            }
            if let pageToken {
                queryItems.append(URLQueryItem(name: "pageToken", value: pageToken))
            }

            let url = try makeURL(
                pathSegments: ["calendars", calendar.remoteID, "events"],
                queryItems: queryItems
            )
            let (data, _) = try await performRequest(url: url, method: "GET")
            let response: GoogleEventsListResponse
            do {
                response = try JSONDecoder().decode(GoogleEventsListResponse.self, from: data)
            } catch {
                throw GoogleSyncError.decodingFailed("events")
            }

            if let items = response.items {
                allItems.append(contentsOf: items)
            }
            pageToken = response.nextPageToken
            if pageToken == nil {
                finalSyncToken = response.nextSyncToken
            }
        } while pageToken != nil

        let existingEvents = try await eventStore.fetchEvents(calendarID: calendar.id)
        var existingByRemoteID: [String: Event] = [:]
        var remoteToLocalID: [String: UUID] = [:]
        for event in existingEvents {
            if let remoteID = event.remoteID {
                existingByRemoteID[remoteID] = event
                remoteToLocalID[remoteID] = event.id
            }
        }

        var upsertedEvents: [Event] = []
        var deletedEventIDs: [UUID] = []
        var attendeesByEventID: [UUID: [EventAttendee]] = [:]
        var recentAttendees: [RecentAttendee] = []

        let mastersAndSingles = allItems.filter { $0.recurringEventId == nil }
        let exceptions = allItems.filter { $0.recurringEventId != nil }

        // Pass 1: masters and non-recurring events so master IDs exist before exceptions resolve.
        for dto in mastersAndSingles {
            guard let remoteID = dto.id else { continue }
            let existing = existingByRemoteID[remoteID]

            if dto.status == "cancelled" {
                if let existingID = existing?.id {
                    deletedEventIDs.append(existingID)
                    remoteToLocalID.removeValue(forKey: remoteID)
                }
                continue
            }

            let localID = existing?.id ?? UUID()
            guard let event = dto.toDomain(
                calendarID: calendar.id,
                localID: localID,
                resolvedMasterID: nil,
                calendarTimeZone: nil
            ) else {
                continue
            }

            remoteToLocalID[remoteID] = event.id
            upsertedEvents.append(event)

            let attendees = dto.toAttendees(eventID: event.id)
            attendeesByEventID[event.id] = attendees
            for attendee in attendees where !attendee.isSelf {
                recentAttendees.append(
                    RecentAttendee(
                        email: attendee.email.lowercased(),
                        displayName: attendee.displayName,
                        lastSeenAt: event.updatedAt,
                        useCount: 1
                    )
                )
            }
        }

        // Pass 2: modified and cancelled single occurrences (`recurringEventId != nil`).
        for dto in exceptions {
            guard let remoteID = dto.id, let masterRemoteID = dto.recurringEventId else { continue }
            let existing = existingByRemoteID[remoteID]
            let localID = existing?.id ?? UUID()
            let resolvedMasterID = remoteToLocalID[masterRemoteID] ?? existing?.recurringMasterID

            guard let event = dto.toDomain(
                calendarID: calendar.id,
                localID: localID,
                resolvedMasterID: resolvedMasterID,
                calendarTimeZone: nil
            ) else {
                continue
            }

            remoteToLocalID[remoteID] = event.id
            upsertedEvents.append(event)

            if event.status != .cancelled {
                let attendees = dto.toAttendees(eventID: event.id)
                attendeesByEventID[event.id] = attendees
                for attendee in attendees where !attendee.isSelf {
                    recentAttendees.append(
                        RecentAttendee(
                            email: attendee.email.lowercased(),
                            displayName: attendee.displayName,
                            lastSeenAt: event.updatedAt,
                            useCount: 1
                        )
                    )
                }
            }
        }

        var updatedCalendar = calendar
        updatedCalendar.syncToken = finalSyncToken

        try await eventStore.commitCalendarSync(
            calendar: updatedCalendar,
            upsertedEvents: upsertedEvents,
            deletedEventIDs: deletedEventIDs,
            attendeesByEventID: attendeesByEventID,
            recentAttendees: recentAttendees,
            deleteNonDirtyBeforeCommit: deleteNonDirtyBeforeCommit
        )

        return (upsertedEvents.count, deletedEventIDs.count, finalSyncToken?.count ?? 0)
    }

    // MARK: - Two-Way Mutation Flushing

    public func flushPendingMutations() async throws -> (flushed: Int, conflicts: [SyncConflict]) {
        let mutations = try await eventStore.fetchPendingMutations(accountID: accountID)
        guard !mutations.isEmpty else { return (0, []) }

        var flushed = 0
        var conflicts: [SyncConflict] = []
        let decoder = JSONDecoder()

        for mutation in mutations {
            guard let mutationID = mutation.id else { continue }
            guard let payloadData = mutation.payloadJSON.data(using: .utf8),
                  let payload = try? decoder.decode(PendingMutationPayload.self, from: payloadData) else {
                try await eventStore.deleteMutation(id: mutationID)
                continue
            }

            guard let calendar = try await eventStore.fetchCalendar(id: payload.calendarID) else {
                try await eventStore.deleteMutation(id: mutationID)
                continue
            }

            do {
                switch mutation.operation {
                case .create:
                    try await flushCreate(mutation: mutation, payload: payload, calendar: calendar)
                case .update:
                    try await flushUpdate(mutation: mutation, payload: payload, calendar: calendar)
                case .delete:
                    try await flushDelete(mutation: mutation, payload: payload, calendar: calendar)
                }
                try await eventStore.deleteMutation(id: mutationID)
                flushed += 1
            } catch let GoogleSyncError.conflict412(serverETag) {
                let conflict = try await resolveConflict412(
                    mutation: mutation,
                    payload: payload,
                    calendar: calendar,
                    fallbackETag: serverETag
                )
                try await eventStore.deleteMutation(id: mutationID)
                if let conflict {
                    conflicts.append(conflict)
                }
            } catch GoogleSyncError.notFound404, GoogleSyncError.gone410 {
                try await eventStore.deleteEvent(id: mutation.entityID)
                try await eventStore.deleteMutation(id: mutationID)
                emitLog(
                    level: .info,
                    category: .mutation,
                    message: "Cleared mutation for remotely deleted event",
                    metadata: ["evt": RedactedLogEntry.eventTag(mutation.entityID)]
                )
            } catch GoogleSyncError.needsReauth {
                throw GoogleSyncError.needsReauth
            } catch let GoogleSyncError.rateLimited(retryAfter) {
                try await eventStore.updateMutationRetry(id: mutationID, retryCount: mutation.retryCount + 1)
                throw GoogleSyncError.rateLimited(retryAfter: retryAfter)
            } catch {
                try await eventStore.updateMutationRetry(id: mutationID, retryCount: mutation.retryCount + 1)
                throw error
            }
        }

        return (flushed, conflicts)
    }

    private func flushCreate(
        mutation: PendingMutation,
        payload: PendingMutationPayload,
        calendar: CalendarSource
    ) async throws {
        let localEvent: Event?
        if let snapshot = payload.eventSnapshot {
            localEvent = snapshot
        } else {
            localEvent = try await eventStore.fetchEvent(id: mutation.entityID)
        }
        guard let event = localEvent else { return }

        let dto = GoogleEventDTO.fromDomain(
            event,
            attendees: payload.attendees,
            requestGoogleMeet: payload.requestGoogleMeet
        )
        let body = try JSONEncoder().encode(dto)
        let url = try makeURL(
            pathSegments: ["calendars", calendar.remoteID, "events"],
            queryItems: [
                URLQueryItem(name: "sendUpdates", value: payload.sendUpdates.rawValue),
                URLQueryItem(name: "conferenceDataVersion", value: "1")
            ]
        )

        let (data, _) = try await performRequest(url: url, method: "POST", body: body)
        let createdDTO = try decodeEvent(from: data)
        if let saved = createdDTO.toDomain(
            calendarID: calendar.id,
            localID: event.id,
            resolvedMasterID: event.recurringMasterID,
            calendarTimeZone: event.timeZoneID
        ) {
            try await eventStore.upsertEvents([saved])
            let attendees = createdDTO.toAttendees(eventID: saved.id)
            try await eventStore.replaceAttendees(attendees, forEventID: saved.id)
        }

        emitLog(
            level: .info,
            category: .mutation,
            message: "Created remote event",
            metadata: [
                "cal": RedactedLogEntry.calendarTag(calendar.id),
                "evt": RedactedLogEntry.eventTag(event.id)
            ]
        )
    }

    private func flushUpdate(
        mutation: PendingMutation,
        payload: PendingMutationPayload,
        calendar: CalendarSource
    ) async throws {
        let localEvent: Event?
        if let snapshot = payload.eventSnapshot {
            localEvent = snapshot
        } else {
            localEvent = try await eventStore.fetchEvent(id: mutation.entityID)
        }
        guard let event = localEvent else { return }

        switch payload.recurrenceScope {
        case .all:
            let masterEvent: Event?
            if let masterID = event.recurringMasterID {
                masterEvent = try await eventStore.fetchEvent(id: masterID)
            } else {
                masterEvent = nil
            }
            let targetEvent = masterEvent ?? event
            guard let targetRemoteID = masterEvent?.remoteID ?? payload.remoteID ?? event.remoteID else { return }
            let dto = GoogleEventDTO.fromDomain(
                event,
                attendees: payload.attendees,
                requestGoogleMeet: payload.requestGoogleMeet
            )
            let updatedDTO = try await patchEvent(
                calendarRemoteID: calendar.remoteID,
                eventRemoteID: targetRemoteID,
                dto: dto,
                sendUpdates: payload.sendUpdates,
                expectedETag: payload.forceOverwrite ? nil : (masterEvent?.eTag ?? payload.expectedETag ?? event.eTag)
            )
            if let saved = updatedDTO.toDomain(
                calendarID: calendar.id,
                localID: targetEvent.id,
                resolvedMasterID: targetEvent.recurringMasterID,
                calendarTimeZone: targetEvent.timeZoneID
            ) {
                try await eventStore.upsertEvents([saved])
                try await eventStore.replaceAttendees(updatedDTO.toAttendees(eventID: saved.id), forEventID: saved.id)
            }

        case .this:
            let instanceRemoteID = try await resolveInstanceRemoteID(
                event: event,
                payload: payload
            )
            var instanceEvent = event
            instanceEvent.rrule = nil
            let dto = GoogleEventDTO.fromDomain(
                instanceEvent,
                attendees: payload.attendees,
                requestGoogleMeet: payload.requestGoogleMeet,
                recurrenceOverride: nil
            )
            let updatedDTO = try await patchEvent(
                calendarRemoteID: calendar.remoteID,
                eventRemoteID: instanceRemoteID,
                dto: dto,
                sendUpdates: payload.sendUpdates,
                expectedETag: payload.forceOverwrite ? nil : (event.recurringMasterID != nil ? payload.expectedETag : nil)
            )
            let masterID = event.recurringMasterID ?? (event.rrule != nil ? event.id : nil)
            let exceptionLocalID = (event.recurringMasterID != nil) ? event.id : UUID()
            if let saved = updatedDTO.toDomain(
                calendarID: calendar.id,
                localID: exceptionLocalID,
                resolvedMasterID: masterID,
                calendarTimeZone: event.timeZoneID
            ) {
                try await eventStore.upsertEvents([saved])
                try await eventStore.replaceAttendees(updatedDTO.toAttendees(eventID: saved.id), forEventID: saved.id)
            }
            if let masterID {
                await refreshMasterETagIfPossible(masterID: masterID, calendar: calendar)
            }

        case .thisAndFollowing:
            let splitStart = payload.splitStartDate ?? event.startDate
            let masterID = event.recurringMasterID ?? event.id
            guard let oldMaster = try await eventStore.fetchEvent(id: masterID),
                  let oldMasterRemoteID = oldMaster.remoteID ?? payload.remoteID,
                  let oldRRule = oldMaster.rrule else {
                return
            }

            if splitStart <= oldMaster.startDate {
                let dto = GoogleEventDTO.fromDomain(
                    event,
                    attendees: payload.attendees,
                    requestGoogleMeet: payload.requestGoogleMeet
                )
                let updatedDTO = try await patchEvent(
                    calendarRemoteID: calendar.remoteID,
                    eventRemoteID: oldMasterRemoteID,
                    dto: dto,
                    sendUpdates: payload.sendUpdates,
                    expectedETag: payload.forceOverwrite ? nil : (payload.expectedETag ?? oldMaster.eTag)
                )
                if let saved = updatedDTO.toDomain(
                    calendarID: calendar.id,
                    localID: oldMaster.id,
                    resolvedMasterID: nil,
                    calendarTimeZone: oldMaster.timeZoneID
                ) {
                    try await eventStore.upsertEvents([saved])
                    try await eventStore.replaceAttendees(updatedDTO.toAttendees(eventID: saved.id), forEventID: saved.id)
                }
                return
            }

            let truncatedRRule = Self.truncateRRule(
                oldRRule,
                before: splitStart,
                isAllDay: oldMaster.isAllDay,
                timeZoneID: oldMaster.timeZoneID
            )
            let truncatedLine = truncatedRRule.hasPrefix("RRULE:") ? truncatedRRule : "RRULE:\(truncatedRRule)"
            let patchDTO = GoogleEventDTO(recurrence: [truncatedLine])
            let patchedMasterDTO = try await patchEvent(
                calendarRemoteID: calendar.remoteID,
                eventRemoteID: oldMasterRemoteID,
                dto: patchDTO,
                sendUpdates: payload.sendUpdates,
                expectedETag: payload.forceOverwrite ? nil : (oldMaster.eTag ?? payload.expectedETag)
            )
            if let updatedMaster = patchedMasterDTO.toDomain(
                calendarID: calendar.id,
                localID: oldMaster.id,
                resolvedMasterID: nil,
                calendarTimeZone: oldMaster.timeZoneID
            ) {
                try await eventStore.upsertEvents([updatedMaster])
            }

            var newSeriesEvent = event
            if newSeriesEvent.rrule == nil {
                newSeriesEvent.rrule = oldRRule
            }
            newSeriesEvent.recurringMasterID = nil
            newSeriesEvent.recurrenceID = nil
            let newMasterDTO = GoogleEventDTO.fromDomain(
                newSeriesEvent,
                attendees: payload.attendees,
                requestGoogleMeet: payload.requestGoogleMeet
            )
            let body = try JSONEncoder().encode(newMasterDTO)
            let url = try makeURL(
                pathSegments: ["calendars", calendar.remoteID, "events"],
                queryItems: [
                    URLQueryItem(name: "sendUpdates", value: payload.sendUpdates.rawValue),
                    URLQueryItem(name: "conferenceDataVersion", value: "1")
                ]
            )
            let (data, _) = try await performRequest(url: url, method: "POST", body: body)
            let createdDTO = try decodeEvent(from: data)
            let newLocalID = event.id == oldMaster.id ? UUID() : event.id
            if let createdMaster = createdDTO.toDomain(
                calendarID: calendar.id,
                localID: newLocalID,
                resolvedMasterID: nil,
                calendarTimeZone: event.timeZoneID
            ) {
                try await eventStore.upsertEvents([createdMaster])
                try await eventStore.replaceAttendees(
                    createdDTO.toAttendees(eventID: createdMaster.id),
                    forEventID: createdMaster.id
                )
            }
        }

        emitLog(
            level: .info,
            category: .mutation,
            message: "Updated remote event",
            metadata: [
                "cal": RedactedLogEntry.calendarTag(calendar.id),
                "evt": RedactedLogEntry.eventTag(event.id),
                "scope": payload.recurrenceScope.rawValue
            ]
        )
    }

    private func flushDelete(
        mutation: PendingMutation,
        payload: PendingMutationPayload,
        calendar: CalendarSource
    ) async throws {
        let localEvent = try await eventStore.fetchEvent(id: mutation.entityID) ?? payload.eventSnapshot

        switch payload.recurrenceScope {
        case .all:
            let masterEvent: Event?
            if let masterID = localEvent?.recurringMasterID {
                masterEvent = try await eventStore.fetchEvent(id: masterID)
            } else {
                masterEvent = nil
            }
            let targetLocalID = masterEvent?.id ?? mutation.entityID
            guard let targetRemoteID = masterEvent?.remoteID ?? payload.remoteID ?? localEvent?.remoteID else {
                try await eventStore.deleteEvent(id: targetLocalID)
                return
            }
            try await deleteRemoteEvent(
                calendarRemoteID: calendar.remoteID,
                eventRemoteID: targetRemoteID,
                sendUpdates: payload.sendUpdates,
                expectedETag: payload.forceOverwrite ? nil : (masterEvent?.eTag ?? payload.expectedETag ?? localEvent?.eTag)
            )
            try await eventStore.deleteEvent(id: targetLocalID)

        case .this:
            guard let event = localEvent else { return }
            let instanceRemoteID = try await resolveInstanceRemoteID(event: event, payload: payload)
            do {
                try await deleteRemoteEvent(
                    calendarRemoteID: calendar.remoteID,
                    eventRemoteID: instanceRemoteID,
                    sendUpdates: payload.sendUpdates,
                    expectedETag: payload.forceOverwrite ? nil : (event.recurringMasterID != nil ? payload.expectedETag : nil)
                )
            } catch GoogleSyncError.notFound404, GoogleSyncError.gone410 {
                // Already deleted remotely; continue to persist cancelled exception locally.
            }

            let masterID = event.recurringMasterID ?? (event.rrule != nil ? event.id : nil)
            let originalStart = payload.occurrenceOriginalStart ?? event.recurrenceID ?? event.startDate
            let cancelled = Event(
                id: event.recurringMasterID != nil ? event.id : UUID(),
                calendarID: calendar.id,
                remoteID: instanceRemoteID,
                title: event.title,
                startDate: originalStart,
                endDate: originalStart.addingTimeInterval(max(0, event.endDate.timeIntervalSince(event.startDate))),
                timeZoneID: event.timeZoneID,
                isAllDay: event.isAllDay,
                recurringMasterID: masterID,
                status: .cancelled,
                isDirty: false,
                recurrenceID: originalStart
            )
            try await eventStore.upsertEvents([cancelled])
            if let masterID {
                await refreshMasterETagIfPossible(masterID: masterID, calendar: calendar)
            }

        case .thisAndFollowing:
            guard let event = localEvent else { return }
            let splitStart = payload.splitStartDate ?? event.startDate
            let masterID = event.recurringMasterID ?? event.id
            guard let oldMaster = try await eventStore.fetchEvent(id: masterID),
                  let oldMasterRemoteID = oldMaster.remoteID ?? payload.remoteID else {
                return
            }

            if splitStart <= oldMaster.startDate {
                try await deleteRemoteEvent(
                    calendarRemoteID: calendar.remoteID,
                    eventRemoteID: oldMasterRemoteID,
                    sendUpdates: payload.sendUpdates,
                    expectedETag: payload.forceOverwrite ? nil : (payload.expectedETag ?? oldMaster.eTag)
                )
                try await eventStore.deleteEvent(id: oldMaster.id)
                return
            }

            guard let oldRRule = oldMaster.rrule else { return }
            let truncatedRRule = Self.truncateRRule(
                oldRRule,
                before: splitStart,
                isAllDay: oldMaster.isAllDay,
                timeZoneID: oldMaster.timeZoneID
            )
            let truncatedLine = truncatedRRule.hasPrefix("RRULE:") ? truncatedRRule : "RRULE:\(truncatedRRule)"
            let patchedDTO = try await patchEvent(
                calendarRemoteID: calendar.remoteID,
                eventRemoteID: oldMasterRemoteID,
                dto: GoogleEventDTO(recurrence: [truncatedLine]),
                sendUpdates: payload.sendUpdates,
                expectedETag: payload.forceOverwrite ? nil : (oldMaster.eTag ?? payload.expectedETag)
            )
            if let updatedMaster = patchedDTO.toDomain(
                calendarID: calendar.id,
                localID: oldMaster.id,
                resolvedMasterID: nil,
                calendarTimeZone: oldMaster.timeZoneID
            ) {
                try await eventStore.upsertEvents([updatedMaster])
            }
        }

        emitLog(
            level: .info,
            category: .mutation,
            message: "Deleted remote event",
            metadata: [
                "cal": RedactedLogEntry.calendarTag(calendar.id),
                "evt": RedactedLogEntry.eventTag(mutation.entityID),
                "scope": payload.recurrenceScope.rawValue
            ]
        )
    }

    private func resolveConflict412(
        mutation: PendingMutation,
        payload: PendingMutationPayload,
        calendar: CalendarSource,
        fallbackETag: String?
    ) async throws -> SyncConflict? {
        let localEvent: Event?
        if let snapshot = payload.eventSnapshot {
            localEvent = snapshot
        } else {
            localEvent = try await eventStore.fetchEvent(id: mutation.entityID)
        }
        guard let remoteID = payload.remoteID ?? localEvent?.remoteID else {
            return nil
        }

        let url = try makeURL(pathSegments: ["calendars", calendar.remoteID, "events", remoteID])
        do {
            let (data, _) = try await performRequest(url: url, method: "GET")
            let serverDTO = try decodeEvent(from: data)
            if let serverEvent = serverDTO.toDomain(
                calendarID: calendar.id,
                localID: mutation.entityID,
                resolvedMasterID: localEvent?.recurringMasterID,
                calendarTimeZone: localEvent?.timeZoneID
            ) {
                try await eventStore.upsertEvents([serverEvent])
                try await eventStore.replaceAttendees(serverDTO.toAttendees(eventID: serverEvent.id), forEventID: serverEvent.id)
                emitLog(
                    level: .warning,
                    category: .conflict,
                    message: "412 conflict resolved with server wins",
                    httpStatus: 412,
                    metadata: ["evt": RedactedLogEntry.eventTag(mutation.entityID)]
                )
                return SyncConflict(
                    accountID: accountID,
                    calendarID: calendar.id,
                    eventID: mutation.entityID,
                    remoteID: remoteID,
                    eventTitle: localEvent?.title ?? serverEvent.title,
                    serverETag: serverEvent.eTag ?? fallbackETag,
                    localSnapshot: localEvent,
                    sendUpdates: payload.sendUpdates
                )
            }
            return nil
        } catch GoogleSyncError.notFound404, GoogleSyncError.gone410 {
            try await eventStore.deleteEvent(id: mutation.entityID)
            return nil
        }
    }

    private func resolveInstanceRemoteID(
        event: Event,
        payload: PendingMutationPayload
    ) async throws -> String {
        if let explicitRemoteID = payload.remoteID, explicitRemoteID.contains("_") {
            return explicitRemoteID
        }
        if event.recurringMasterID != nil, let ownRemoteID = event.remoteID {
            return ownRemoteID
        }
        let masterID = event.recurringMasterID ?? event.id
        let masterRemoteID: String
        if let fetchedMaster = try await eventStore.fetchEvent(id: masterID), let remoteID = fetchedMaster.remoteID {
            masterRemoteID = remoteID
        } else if let remoteID = payload.remoteID ?? event.remoteID {
            masterRemoteID = remoteID
        } else {
            throw GoogleSyncError.notFound404
        }
        let originalStart = payload.occurrenceOriginalStart ?? event.recurrenceID ?? event.startDate
        return GoogleDateParser.formatInstanceID(
            masterRemoteID: masterRemoteID,
            originalStart: originalStart,
            isAllDay: event.isAllDay,
            timeZoneID: event.timeZoneID
        )
    }

    private func patchEvent(
        calendarRemoteID: String,
        eventRemoteID: String,
        dto: GoogleEventDTO,
        sendUpdates: GoogleSendUpdates,
        expectedETag: String?
    ) async throws -> GoogleEventDTO {
        let body = try JSONEncoder().encode(dto)
        let url = try makeURL(
            pathSegments: ["calendars", calendarRemoteID, "events", eventRemoteID],
            queryItems: [
                URLQueryItem(name: "sendUpdates", value: sendUpdates.rawValue),
                URLQueryItem(name: "conferenceDataVersion", value: "1")
            ]
        )
        let (data, _) = try await performRequest(
            url: url,
            method: "PATCH",
            body: body,
            ifMatch: expectedETag
        )
        return try decodeEvent(from: data)
    }

    private func deleteRemoteEvent(
        calendarRemoteID: String,
        eventRemoteID: String,
        sendUpdates: GoogleSendUpdates,
        expectedETag: String?
    ) async throws {
        let url = try makeURL(
            pathSegments: ["calendars", calendarRemoteID, "events", eventRemoteID],
            queryItems: [URLQueryItem(name: "sendUpdates", value: sendUpdates.rawValue)]
        )
        _ = try await performRequest(url: url, method: "DELETE", ifMatch: expectedETag)
    }

    /// Best-effort refresh of a recurring master's `eTag` after mutating one of its instances,
    /// because Google Calendar bumps the master's `etag` when an exception is edited or deleted.
    private func refreshMasterETagIfPossible(masterID: UUID, calendar: CalendarSource) async {
        guard var master = try? await eventStore.fetchEvent(id: masterID),
              let masterRemoteID = master.remoteID,
              !master.isDirty,
              let url = try? makeURL(pathSegments: ["calendars", calendar.remoteID, "events", masterRemoteID]) else {
            return
        }
        guard let (data, _) = try? await performRequest(url: url, method: "GET"),
              let dto = try? decodeEvent(from: data),
              let freshETag = dto.etag,
              !freshETag.isEmpty,
              freshETag != master.eTag else {
            return
        }
        master.eTag = freshETag
        try? await eventStore.upsertEvents([master])
    }

    private func decodeEvent(from data: Data) throws -> GoogleEventDTO {
        do {
            return try JSONDecoder().decode(GoogleEventDTO.self, from: data)
        } catch {
            throw GoogleSyncError.decodingFailed("event")
        }
    }

    // MARK: - Pure RRULE Truncation Helper

    /// Truncates an RFC 5545 `RRULE` to end strictly before `splitStart`,
    /// converting any `COUNT` into `UNTIL` for Google Calendar parity.
    public static func truncateRRule(
        _ rrule: String,
        before splitStart: Date,
        isAllDay: Bool,
        timeZoneID: String = TimeZone.current.identifier
    ) -> String {
        let cleaned = rrule
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "RRULE:", with: "", options: [.anchored, .caseInsensitive])

        var parts: [String] = []
        for token in cleaned.split(separator: ";") {
            let key = token.split(separator: "=", maxSplits: 1).first?.uppercased() ?? ""
            if key == "COUNT" || key == "UNTIL" {
                continue
            }
            parts.append(String(token))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if isAllDay {
            let tz = TimeZone(identifier: timeZoneID) ?? .current
            formatter.timeZone = tz
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let previousDay = cal.date(byAdding: .day, value: -1, to: splitStart)
                ?? splitStart.addingTimeInterval(-86_400)
            formatter.dateFormat = "yyyyMMdd"
            parts.append("UNTIL=\(formatter.string(from: previousDay))")
        } else {
            formatter.timeZone = .gmt
            let cutoff = splitStart.addingTimeInterval(-1)
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            parts.append("UNTIL=\(formatter.string(from: cutoff))")
        }

        return parts.joined(separator: ";")
    }

    // MARK: - HTTP Execution & URL Encoding

    private func performRequest(
        url: URL,
        method: String,
        body: Data? = nil,
        ifMatch: String? = nil,
        canRetryAuth: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        let accessToken = try await validAccessToken(forceRefresh: !canRetryAuth)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let ifMatch, !ifMatch.isEmpty {
            let formattedETag = ifMatch.hasPrefix("\"") ? ifMatch : "\"\(ifMatch)\""
            request.setValue(formattedETag, forHTTPHeaderField: "If-Match")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GoogleSyncError.httpError(statusCode: -1, reason: "Invalid response")
        }

        switch http.statusCode {
        case 200...299:
            return (data, http)
        case 401:
            if canRetryAuth {
                emitLog(level: .warning, category: .oauth, message: "Received 401; retrying once after token refresh", httpStatus: 401)
                return try await performRequest(
                    url: url,
                    method: method,
                    body: body,
                    ifMatch: ifMatch,
                    canRetryAuth: false
                )
            }
            needsReauth = true
            throw GoogleSyncError.needsReauth
        case 403:
            let errorBody = try? JSONDecoder().decode(GoogleAPIErrorResponse.self, from: data)
            let reason = errorBody?.error.primaryReason
            if reason == "rateLimitExceeded" || reason == "userRateLimitExceeded" {
                let retryAfter = Self.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                emitLog(level: .warning, category: .sync, message: "Google API rate limit (403)", httpStatus: 403)
                throw GoogleSyncError.rateLimited(retryAfter: retryAfter)
            }
            throw GoogleSyncError.httpError(statusCode: 403, reason: reason)
        case 404:
            throw GoogleSyncError.notFound404
        case 410:
            throw GoogleSyncError.gone410
        case 412:
            let serverETag = http.value(forHTTPHeaderField: "ETag")
            throw GoogleSyncError.conflict412(serverETag: serverETag)
        case 429, 500...504:
            let retryAfter = Self.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
            emitLog(
                level: .warning,
                category: .sync,
                message: "Transient Google API error",
                httpStatus: http.statusCode
            )
            throw GoogleSyncError.rateLimited(retryAfter: retryAfter)
        default:
            let errorBody = try? JSONDecoder().decode(GoogleAPIErrorResponse.self, from: data)
            throw GoogleSyncError.httpError(statusCode: http.statusCode, reason: errorBody?.error.primaryReason)
        }
    }

    public static func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private func makeURL(pathSegments: [String], queryItems: [URLQueryItem] = []) throws -> URL {
        let baseString = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPath = pathSegments.map(Self.encodePathSegment).joined(separator: "/")
        let fullString = encodedPath.isEmpty ? baseString : "\(baseString)/\(encodedPath)"
        guard var components = URLComponents(string: fullString) else {
            throw GoogleSyncError.invalidURL
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw GoogleSyncError.invalidURL
        }
        return url
    }

    private static func parseRetryAfter(_ header: String?) -> TimeInterval? {
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines), !header.isEmpty else {
            return nil
        }
        if let seconds = TimeInterval(header), seconds >= 0 {
            return seconds
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: header) {
            return max(0, date.timeIntervalSinceNow)
        }
        return nil
    }

    private func emitLog(
        level: RedactedLogLevel,
        category: RedactedLogCategory,
        message: String,
        httpStatus: Int? = nil,
        metadata: [String: String] = [:]
    ) {
        logSink?.log(
            RedactedLogEntry(
                level: level,
                category: category,
                message: message,
                accountTag: RedactedLogEntry.accountTag(accountID),
                httpStatus: httpStatus,
                metadata: metadata
            )
        )
    }
}
