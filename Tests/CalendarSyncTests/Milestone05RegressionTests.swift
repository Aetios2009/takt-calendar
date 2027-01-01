import Foundation
import Testing
@testable import CalendarCore
@testable import CalendarStorage
@testable import CalendarSync

private final class RegressionURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    private static let lock = NSLock()

    static func register(id: String, handler: @escaping Handler) {
        lock.lock()
        handlers[id] = handler
        lock.unlock()
    }

    static func unregister(id: String) {
        lock.lock()
        handlers.removeValue(forKey: id)
        lock.unlock()
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let testID = request.value(forHTTPHeaderField: "X-Regression-ID") ?? ""
        Self.lock.lock()
        let handler = Self.handlers[testID]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeRegressionSession(testID: String) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [RegressionURLProtocol.self]
    config.httpAdditionalHeaders = ["X-Regression-ID": testID]
    return URLSession(configuration: config)
}

private func makeJSONResponse(url: URL, status: Int, body: String) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
    return (response, Data(body.utf8))
}

private actor StubOAuthClient: GoogleOAuthClientProtocol {
    func signIn(
        config: GoogleOAuthClientConfig,
        timeoutSeconds: TimeInterval
    ) async throws -> (tokens: OAuthTokens, userInfo: GoogleUserInfo) {
        throw GoogleOAuthError.cancelled
    }

    func cancelSignIn() async {}

    func refreshTokens(existingTokens: OAuthTokens, config: GoogleOAuthClientConfig) async throws -> OAuthTokens {
        existingTokens
    }

    func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        GoogleUserInfo(sub: "sub-1", email: "user@example.com")
    }

    func revokeToken(_ token: String) async {}
}

private final class LockedList<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    func append(_ element: Element) {
        lock.lock()
        items.append(element)
        lock.unlock()
    }

    var values: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private let regressionConfig = GoogleOAuthClientConfig(
    clientID: "placeholder-reg.apps.example",
    clientSecret: "placeholder-reg-secret"
)

@Suite("Milestone 0.5 Live-Test Regression Tests")
struct Milestone05RegressionTests {
    @Test("NetworkPathMonitor stream yields initial state immediately and deduplicates updates")
    func networkMonitorInitialStateAndDedup() async {
        let monitor = StaticNetworkPathMonitor(initialState: .online)
        let stream = monitor.stateUpdates()
        var iterator = stream.makeAsyncIterator()

        let initial = await iterator.next()
        #expect(initial == .online)

        // Duplicate state should be ignored
        monitor.setState(.online)
        monitor.setState(.offline)
        let second = await iterator.next()
        #expect(second == .offline)

        monitor.setState(.online)
        let third = await iterator.next()
        #expect(third == .online)
    }

    @Test("Offline create -> reconnect auto-flush clears pending_mutations to 0 and notifies observers")
    func offlineCreateReconnectFlushesQueueToZero() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let capturedRequests = LockedList<String>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            capturedRequests.append("\(method) \(url.path)?\(url.query ?? "")")

            if method == "POST" && url.path.hasSuffix("/events") {
                return makeJSONResponse(url: url, status: 200, body: """
                {
                  "id": "created-remote-1",
                  "status": "confirmed",
                  "summary": "Offline Event",
                  "start": { "dateTime": "2027-01-02T23:12:00-08:00", "timeZone": "America/Los_Angeles" },
                  "end": { "dateTime": "2027-01-02T23:42:00-08:00", "timeZone": "America/Los_Angeles" },
                  "etag": "\\"etag-new\\""
                }
                """)
            }
            if url.path.hasSuffix("/calendarList") {
                return makeJSONResponse(url: url, status: 200, body: """
                {
                  "items": [
                    { "id": "primary", "summary": "Primary", "primary": true, "accessRole": "owner", "selected": true }
                  ]
                }
                """)
            }
            return makeJSONResponse(url: url, status: 200, body: #"{"items":[],"nextSyncToken":"tok-1"}"#)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "ReconnectTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let monitor = StaticNetworkPathMonitor(initialState: .offline)
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            networkMonitor: monitor,
            session: makeRegressionSession(testID: testID),
            reconnectSettleDelay: .zero
        )

        let changeStream = await coordinator.stateChanges()
        let changeTask = Task {
            var count = 0
            for await _ in changeStream {
                count += 1
                if let state = await coordinator.snapshotStates().first,
                   state.pendingMutationCount == 0,
                   state.lastSuccessfulSync != nil {
                    return count
                }
            }
            return count
        }

        await coordinator.startMonitoringNetwork()
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 23, minute: 12, in: "America/Los_Angeles"))
        let event = Event(
            calendarID: cal.id,
            title: "Offline Event",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "America/Los_Angeles"
        )
        let payload = PendingMutationPayload(calendarID: cal.id, sendUpdates: .none, eventSnapshot: event)
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: event,
            operation: .create,
            payload: payload,
            flushImmediately: true
        )

        #expect(try await store.countPendingMutations(accountID: account.id) == 1)

        // Simulate Wi-Fi reconnect
        monitor.setState(.online)

        let notifications = await changeTask.value
        #expect(notifications >= 1)
        #expect(try await store.countPendingMutations(accountID: account.id) == 0)

        let states = await coordinator.snapshotStates()
        #expect(states.first?.pendingMutationCount == 0)
        #expect(await coordinator.currentNetworkState().isSatisfied == true)

        let stored = try #require(await store.fetchEvent(id: event.id))
        #expect(stored.remoteID == "created-remote-1")
        #expect(stored.isDirty == false)
        #expect(capturedRequests.values.contains(where: { $0.contains("POST") && $0.contains("sendUpdates=none") }))
    }

    @Test("Re-applying a 412 conflict clears queue and omits stale If-Match")
    func reapplyConflictClearsQueue() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let sawForcePatch = LockedList<Bool>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            if request.httpMethod == "PATCH" {
                let ifMatch = request.value(forHTTPHeaderField: "If-Match")
                if ifMatch == "\"stale\"" {
                    return makeJSONResponse(url: url, status: 412, body: #"{"error":{"code":412,"message":"Precondition"}}"#)
                }
                sawForcePatch.append(ifMatch == nil)
                return makeJSONResponse(url: url, status: 200, body: """
                {
                  "id": "evt-c",
                  "status": "confirmed",
                  "summary": "Local Wins Now",
                  "start": { "dateTime": "2027-01-03T10:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-01-03T11:00:00Z", "timeZone": "UTC" },
                  "etag": "\\"etag-v3\\""
                }
                """)
            }
            return makeJSONResponse(url: url, status: 200, body: """
            {
              "id": "evt-c",
              "status": "confirmed",
              "summary": "Server Version",
              "start": { "dateTime": "2027-01-03T10:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-01-03T11:00:00Z", "timeZone": "UTC" },
              "etag": "\\"etag-v2\\""
            }
            """)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Reapply")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 3, hour: 10, in: "UTC"))
        let localEvent = Event(
            calendarID: cal.id,
            remoteID: "evt-c",
            title: "Local Wins Now",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC",
            eTag: "\"stale\"",
            isDirty: true
        )
        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            networkMonitor: StaticNetworkPathMonitor(initialState: .online),
            session: makeRegressionSession(testID: testID)
        )

        let payload = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: "evt-c",
            expectedETag: "\"stale\"",
            sendUpdates: .none,
            eventSnapshot: localEvent
        )
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: localEvent,
            operation: .update,
            payload: payload,
            flushImmediately: true
        )

        let conflicts = await coordinator.snapshotConflicts()
        #expect(conflicts.count == 1)

        try await coordinator.reapplyConflict(conflicts[0])
        #expect(await coordinator.snapshotConflicts().isEmpty)
        #expect(try await store.countPendingMutations(accountID: account.id) == 0)
        #expect(sawForcePatch.values == [true])

        let saved = try #require(await store.fetchEvent(id: localEvent.id))
        #expect(saved.title == "Local Wins Now")
        #expect(saved.eTag == "\"etag-v3\"")
    }

    @Test("Recurring scopes (This, This and following, All) and delete send sendUpdates=none")
    func recurringScopesAndDelete() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let requests = LockedList<String>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            requests.append("\(method) \(url.path)?\(url.query ?? "")")
            if method != "GET" {
                #expect(url.query?.contains("sendUpdates=none") == true)
            }

            if method == "DELETE" {
                return makeJSONResponse(url: url, status: 204, body: "")
            }
            let responseID = method == "POST" ? "new-series" : url.lastPathComponent
            return makeJSONResponse(url: url, status: 200, body: """
            {
              "id": "\(responseID)",
              "status": "confirmed",
              "summary": "Standup",
              "start": { "dateTime": "2027-01-10T09:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-01-10T09:30:00Z", "timeZone": "UTC" },
              "recurrence": ["RRULE:FREQ=DAILY"],
              "etag": "\\"etag-r\\""
            }
            """)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Recur")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let masterStart = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: cal.id,
            remoteID: "master-r",
            title: "Standup",
            startDate: masterStart,
            endDate: masterStart.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY",
            eTag: "\"etag-1\""
        )
        try await store.upsertEvents([master])

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            session: makeRegressionSession(testID: testID)
        )

        let splitStart = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 10, hour: 9, in: "UTC"))
        let payloadThis = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: "master-r",
            sendUpdates: .none,
            recurrenceScope: .this,
            occurrenceOriginalStart: splitStart,
            eventSnapshot: master
        )
        let payloadFollowing = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: "master-r",
            sendUpdates: .none,
            recurrenceScope: .thisAndFollowing,
            splitStartDate: splitStart,
            eventSnapshot: master
        )
        let payloadDeleteAll = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: "master-r",
            sendUpdates: .none,
            recurrenceScope: .all,
            eventSnapshot: master
        )

        let encoder = JSONEncoder()
        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: master.id,
                operation: .update,
                payloadJSON: String(data: try encoder.encode(payloadThis), encoding: .utf8)!
            )
        )
        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: master.id,
                operation: .update,
                payloadJSON: String(data: try encoder.encode(payloadFollowing), encoding: .utf8)!
            )
        )
        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: master.id,
                operation: .delete,
                payloadJSON: String(data: try encoder.encode(payloadDeleteAll), encoding: .utf8)!
            )
        )

        let flushed = try await actor.flushPendingMutations()
        #expect(flushed.flushed == 3)
        #expect(try await store.countPendingMutations(accountID: account.id) == 0)
        #expect(requests.values.contains(where: { $0.contains("PATCH") && $0.contains("master-r_20270110T090000Z") }))
        #expect(requests.values.contains(where: { $0.contains("POST") && $0.contains("/events?") }))
        #expect(requests.values.contains(where: { $0.contains("DELETE") && $0.contains("/events/master-r?") }))
    }

    @Test("Timed and all-day Google DTO round-trip preserves exact local date and hour in America/Los_Angeles")
    func timezoneAndAllDayRoundTrip() throws {
        // Timed event: Jan 2, 2027 23:12–23:42 America/Los_Angeles
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 23, minute: 12, in: "America/Los_Angeles"))
        let end = start.addingTimeInterval(1800)
        let timed = Event(
            calendarID: UUID(),
            title: "test",
            startDate: start,
            endDate: end,
            timeZoneID: "America/Los_Angeles"
        )
        let dto = GoogleEventDTO.fromDomain(timed)
        #expect(dto.start?.dateTime == "2027-01-02T23:12:00-08:00")
        #expect(dto.start?.timeZone == "America/Los_Angeles")

        let decoded = try #require(dto.toDomain(calendarID: timed.calendarID, localID: timed.id, calendarTimeZone: "UTC"))
        #expect(abs(decoded.startDate.timeIntervalSince(start)) < 1.0)
        #expect(decoded.timeZoneID == "America/Los_Angeles")

        // All-day event with UTC calendarTimeZone should still parse in local timezone (no day shift)
        let allDayDTO = GoogleEventDTO(
            id: "allday-1",
            summary: "New Year Holiday",
            start: GoogleEventDateTime(date: "2027-01-03"),
            end: GoogleEventDateTime(date: "2027-01-04")
        )
        let allDay = try #require(allDayDTO.toDomain(calendarID: UUID(), calendarTimeZone: "UTC"))
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour], from: allDay.startDate)
        #expect(comps.year == 2027)
        #expect(comps.month == 1)
        #expect(comps.day == 3)
        #expect(comps.hour == 0)
        #expect(GoogleDateParser.formatAllDayDate(allDay.startDate, timeZoneID: allDay.timeZoneID) == "2027-01-03")
    }

    @Test("All-day instance ID and RRULE truncation preserve local calendar date east and west of UTC")
    func allDayInstanceIDAndTruncationTimezones() throws {
        // East of UTC (Europe/Berlin, CET = UTC+1): 2027-01-01 00:00 CET == 2026-12-31 23:00 UTC
        let berlinJan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 0, in: "Europe/Berlin"))
        #expect(
            GoogleDateParser.formatInstanceID(
                masterRemoteID: "m-de",
                originalStart: berlinJan1,
                isAllDay: true,
                timeZoneID: "Europe/Berlin"
            ) == "m-de_20270101"
        )
        #expect(
            GoogleSyncActor.truncateRRule(
                "FREQ=DAILY",
                before: berlinJan1,
                isAllDay: true,
                timeZoneID: "Europe/Berlin"
            ) == "FREQ=DAILY;UNTIL=20261231"
        )

        // West of UTC (America/Los_Angeles, PST = UTC-8): 2027-01-01 00:00 PST == 2027-01-01 08:00 UTC
        let laJan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 0, in: "America/Los_Angeles"))
        #expect(
            GoogleDateParser.formatInstanceID(
                masterRemoteID: "m-la",
                originalStart: laJan1,
                isAllDay: true,
                timeZoneID: "America/Los_Angeles"
            ) == "m-la_20270101"
        )
        #expect(
            GoogleSyncActor.truncateRRule(
                "FREQ=DAILY;COUNT=5",
                before: laJan1,
                isAllDay: true,
                timeZoneID: "America/Los_Angeles"
            ) == "FREQ=DAILY;UNTIL=20261231"
        )
    }

    @Test("Editing a recurring master with scope=this preserves local master row and sends override patch")
    func editSingleOccurrencePreservesMaster() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let patchedPaths = LockedList<String>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            patchedPaths.append("\(request.httpMethod ?? "GET") \(url.path)")
            return makeJSONResponse(url: url, status: 200, body: """
            {
              "id": "master-x_20270102T090000Z",
              "recurringEventId": "master-x",
              "originalStartTime": { "dateTime": "2027-01-02T09:00:00Z", "timeZone": "UTC" },
              "status": "confirmed",
              "summary": "Renamed One Day",
              "start": { "dateTime": "2027-01-02T09:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-01-02T09:30:00Z", "timeZone": "UTC" },
              "etag": "\\"etag-ov\\""
            }
            """)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "ScopeTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let jan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 9, in: "UTC"))
        let jan2 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: cal.id,
            remoteID: "master-x",
            title: "Original Series",
            startDate: jan1,
            endDate: jan1.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=3",
            eTag: "\"etag-m\""
        )
        try await store.upsertEvents([master])

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            networkMonitor: StaticNetworkPathMonitor(initialState: .online),
            session: makeRegressionSession(testID: testID)
        )

        var editedOccurrence = master
        editedOccurrence.title = "Renamed One Day"
        editedOccurrence.startDate = jan2
        editedOccurrence.endDate = jan2.addingTimeInterval(1800)

        let payload = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: master.remoteID,
            expectedETag: master.eTag,
            sendUpdates: .none,
            recurrenceScope: .this,
            occurrenceOriginalStart: jan2,
            eventSnapshot: editedOccurrence
        )
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: editedOccurrence,
            operation: .update,
            payload: payload,
            flushImmediately: true
        )

        let storedMaster = try #require(await store.fetchEvent(id: master.id))
        #expect(storedMaster.title == "Original Series")
        #expect(storedMaster.startDate == jan1)
        #expect(storedMaster.isDirty == false)

        let storedOverride = try #require(await store.fetchEvent(calendarID: cal.id, remoteID: "master-x_20270102T090000Z"))
        #expect(storedOverride.title == "Renamed One Day")
        #expect(storedOverride.recurringMasterID == master.id)
        #expect(patchedPaths.values.contains(where: { $0.contains("PATCH") && $0.contains("master-x_20270102T090000Z") }))
    }

    @Test("Deleting with scope=all from a detached override deletes the master and child rows")
    func deleteAllFromOverrideDeletesMaster() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let deletedPaths = LockedList<String>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            deletedPaths.append("\(request.httpMethod ?? "GET") \(url.path)")
            return makeJSONResponse(url: url, status: 204, body: "")
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "DeleteAllTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let jan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 9, in: "UTC"))
        let jan2 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: cal.id,
            remoteID: "master-del",
            title: "Series",
            startDate: jan1,
            endDate: jan1.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=3",
            eTag: "\"etag-m\""
        )
        let override = Event(
            calendarID: cal.id,
            remoteID: "master-del_20270102T090000Z",
            title: "Series (Moved)",
            startDate: jan2,
            endDate: jan2.addingTimeInterval(1800),
            timeZoneID: "UTC",
            recurringMasterID: master.id,
            recurrenceID: jan2
        )
        try await store.upsertEvents([master, override])

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            networkMonitor: StaticNetworkPathMonitor(initialState: .online),
            session: makeRegressionSession(testID: testID)
        )
        let payload = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: override.remoteID,
            sendUpdates: .none,
            recurrenceScope: .all,
            eventSnapshot: override
        )
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: override,
            operation: .delete,
            payload: payload,
            flushImmediately: true
        )

        #expect(deletedPaths.values.contains(where: { $0.contains("DELETE") && $0.hasSuffix("/events/master-del") }))
        #expect(try await store.fetchEvent(id: master.id) == nil)
        #expect(try await store.fetchEvent(id: override.id) == nil)
    }

    @Test("Deleting one instance refreshes master eTag so following 'thisAndFollowing' delete avoids 412")
    func deleteInstanceRefreshesMasterETagForFollowingDelete() async throws {
        let testID = UUID().uuidString
        defer { RegressionURLProtocol.unregister(id: testID) }

        let seenIfMatch = LockedList<String>()
        RegressionURLProtocol.register(id: testID) { request in
            let url = request.url!
            let method = request.httpMethod ?? "GET"
            if method == "DELETE" && url.path.contains("_") {
                return makeJSONResponse(url: url, status: 204, body: "")
            }
            if method == "GET" && url.path.hasSuffix("/events/master-seq") {
                return makeJSONResponse(url: url, status: 200, body: """
                {
                  "id": "master-seq",
                  "status": "confirmed",
                  "summary": "Seq",
                  "start": { "dateTime": "2027-01-01T09:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-01-01T09:30:00Z", "timeZone": "UTC" },
                  "recurrence": ["RRULE:FREQ=DAILY;COUNT=5"],
                  "etag": "\\"etag-bumped\\""
                }
                """)
            }
            if method == "PATCH" && url.path.hasSuffix("/events/master-seq") {
                let ifMatch = request.value(forHTTPHeaderField: "If-Match") ?? ""
                seenIfMatch.append(ifMatch)
                guard ifMatch == "\"etag-bumped\"" else {
                    return makeJSONResponse(url: url, status: 412, body: #"{"error":{"code":412,"message":"Stale"}}"#)
                }
                return makeJSONResponse(url: url, status: 200, body: """
                {
                  "id": "master-seq",
                  "status": "confirmed",
                  "summary": "Seq",
                  "start": { "dateTime": "2027-01-01T09:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-01-01T09:30:00Z", "timeZone": "UTC" },
                  "recurrence": ["RRULE:FREQ=DAILY;UNTIL=20270102T085959Z"],
                  "etag": "\\"etag-truncated\\""
                }
                """)
            }
            return makeJSONResponse(url: url, status: 404, body: "{}")
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "SeqTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let jan1 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 1, hour: 9, in: "UTC"))
        let jan2 = try #require(TimezoneMath.makeDate(year: 2027, month: 1, day: 2, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: cal.id,
            remoteID: "master-seq",
            title: "Seq",
            startDate: jan1,
            endDate: jan1.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=5",
            eTag: "\"etag-initial\""
        )
        try await store.upsertEvents([master])

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: regressionConfig
            )
        ])
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            networkMonitor: StaticNetworkPathMonitor(initialState: .online),
            session: makeRegressionSession(testID: testID)
        )

        // 1. Delete single instance (Jan 1) -> master eTag is bumped server-side and refreshed locally
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: master,
            operation: .delete,
            payload: PendingMutationPayload(
                calendarID: cal.id,
                remoteID: master.remoteID,
                expectedETag: "\"etag-initial\"",
                sendUpdates: .none,
                recurrenceScope: .this,
                occurrenceOriginalStart: jan1,
                eventSnapshot: master
            ),
            flushImmediately: true
        )
        #expect(try await store.fetchEvent(id: master.id)?.eTag == "\"etag-bumped\"")

        // 2. Immediately delete "This and following" starting Jan 2 using stale payload eTag -> succeeds with zero 412!
        try await coordinator.enqueueEventMutation(
            accountID: account.id,
            event: master,
            operation: .delete,
            payload: PendingMutationPayload(
                calendarID: cal.id,
                remoteID: master.remoteID,
                expectedETag: "\"etag-initial\"",
                sendUpdates: .none,
                recurrenceScope: .thisAndFollowing,
                splitStartDate: jan2,
                eventSnapshot: master
            ),
            flushImmediately: true
        )

        #expect(seenIfMatch.values == ["\"etag-bumped\""])
        #expect(await coordinator.snapshotConflicts().isEmpty)
        #expect(try await store.fetchEvent(id: master.id)?.eTag == "\"etag-truncated\"")
    }
}
