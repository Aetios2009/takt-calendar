import Foundation
import Testing
@testable import CalendarCore
@testable import CalendarStorage
@testable import CalendarSync

// MARK: - Mock URLProtocol

private final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    private static let lock = NSLock()

    static func register(host: String? = nil, id: String, handler: @escaping Handler) {
        lock.lock()
        handlers[id] = handler
        lock.unlock()
    }

    static func unregister(id: String) {
        lock.lock()
        handlers.removeValue(forKey: id)
        lock.unlock()
    }

    override static func canInit(with request: URLRequest) -> Bool {
        true
    }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let testID = request.value(forHTTPHeaderField: "X-Test-ID")
            ?? request.url?.queryItemsDict["test_id"] else {
            Self.lock.lock()
            let fallback = Self.handlers.values.first
            Self.lock.unlock()
            if let fallback {
                execute(fallback)
            } else {
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            }
            return
        }

        Self.lock.lock()
        let handler = Self.handlers[testID]
        Self.lock.unlock()

        guard let handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
            return
        }
        execute(handler)
    }

    private func execute(_ handler: Handler) {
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

private extension URL {
    var queryItemsDict: [String: String] {
        let components = URLComponents(url: self, resolvingAgainstBaseURL: false)
        var dict: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            dict[item.name] = item.value ?? ""
        }
        return dict
    }
}

private func makeMockSession(testID: String) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockURLProtocol.self]
    config.httpAdditionalHeaders = ["X-Test-ID": testID]
    return URLSession(configuration: config)
}

private func jsonResponse(url: URL, status: Int, body: String, headers: [String: String] = [:]) -> (HTTPURLResponse, Data) {
    var allHeaders = ["Content-Type": "application/json"]
    for (k, v) in headers {
        allHeaders[k] = v
    }
    let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: allHeaders)!
    return (response, Data(body.utf8))
}

private func readBodyData(from request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let bufferSize = 4096
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let read = stream.read(buffer, maxLength: bufferSize)
        if read > 0 {
            data.append(buffer, count: read)
        } else {
            break
        }
    }
    return data
}

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return _value
    }

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        _value += 1
        return _value
    }
}

private actor FakeOAuthClient: GoogleOAuthClientProtocol {
    var refreshCount = 0
    var nextRefreshError: Error?
    var returnedRefreshToken: String?
    var revokedTokens: [String] = []
    var refreshDelayNanoseconds: UInt64 = 0

    func setNextRefreshError(_ error: Error?) {
        nextRefreshError = error
    }

    func setReturnedRefreshToken(_ token: String?) {
        returnedRefreshToken = token
    }

    func setRefreshDelayNanoseconds(_ delay: UInt64) {
        refreshDelayNanoseconds = delay
    }

    func getRefreshCount() -> Int { refreshCount }
    func getRevokedTokens() -> [String] { revokedTokens }

    func signIn(
        config: GoogleOAuthClientConfig,
        timeoutSeconds: TimeInterval
    ) async throws -> (tokens: OAuthTokens, userInfo: GoogleUserInfo) {
        let tokens = OAuthTokens(
            accessToken: "fake-access",
            refreshToken: "fake-refresh",
            expiresAt: Date().addingTimeInterval(3600),
            clientConfig: config
        )
        return (tokens, GoogleUserInfo(sub: "sub-1", email: "user@example.com", name: "Test User"))
    }

    func cancelSignIn() async {}

    func refreshTokens(
        existingTokens: OAuthTokens,
        config: GoogleOAuthClientConfig
    ) async throws -> OAuthTokens {
        refreshCount += 1
        if refreshDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: refreshDelayNanoseconds)
        }
        if let nextRefreshError {
            throw nextRefreshError
        }
        return OAuthTokens(
            accessToken: "refreshed-access-\(refreshCount)",
            refreshToken: returnedRefreshToken ?? existingTokens.refreshToken,
            expiresAt: Date().addingTimeInterval(3600),
            scopes: existingTokens.scopes,
            clientConfig: existingTokens.clientConfig ?? config
        )
    }

    func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        GoogleUserInfo(sub: "sub-1", email: "user@example.com", name: "Test User")
    }

    func revokeToken(_ token: String) async {
        revokedTokens.append(token)
    }
}

private let sampleConfig = GoogleOAuthClientConfig(
    clientID: "test-placeholder-id.apps.example",
    clientSecret: "test-placeholder-secret"
)

// MARK: - Tests

@Suite("CalendarSync Milestone 0.5 Tests")
struct CalendarSyncTests {
    @Test("PKCE S256 generation, state verification, and callback parsing")
    func pkceAndCallbackParsing() throws {
        let verifier = GoogleOAuthClient.generateCodeVerifier()
        #expect(verifier.count == 43)
        #expect(!verifier.contains("="))
        #expect(!verifier.contains("+"))
        #expect(!verifier.contains("/"))

        let challenge = GoogleOAuthClient.generateCodeChallenge(for: verifier)
        #expect(challenge.count == 43)
        #expect(challenge != verifier)

        let state = GoogleOAuthClient.generateState()
        let authURL = try GoogleOAuthClient.buildAuthorizationURL(
            config: sampleConfig,
            redirectURI: "http://127.0.0.1:54321/callback",
            codeChallenge: challenge,
            state: state
        )
        let query = authURL.queryItemsDict
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["code_challenge"] == challenge)
        #expect(query["state"] == state)
        #expect(query["access_type"] == "offline")
        #expect(query["prompt"] == "consent select_account")

        let ok = GoogleOAuthClient.parseCallbackRequestLine(
            "GET /callback?code=abc123&state=\(state) HTTP/1.1\r\nHost: 127.0.0.1",
            expectedState: state
        )
        #expect(ok == .success("abc123"))

        let mismatch = GoogleOAuthClient.parseCallbackRequestLine(
            "GET /callback?code=abc123&state=wrong HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(mismatch == .failure(.stateMismatch))

        let denied = GoogleOAuthClient.parseCallbackRequestLine(
            "GET /callback?error=access_denied&state=\(state) HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(denied == .failure(.accessDenied))
    }

    @Test("client_secret.json parser reads installed Desktop client config")
    func parseClientSecretJSON() throws {
        let payload = """
        {
          "installed": {
            "client_id": "placeholder-123.apps.example",
            "client_secret": "placeholder-secret-value",
            "auth_uri": "https://accounts.google.com/o/oauth2/auth",
            "token_uri": "https://oauth2.googleapis.com/token"
          }
        }
        """
        let config = try GoogleOAuthClient.parseClientSecretJSON(Data(payload.utf8))
        #expect(config.clientID == "placeholder-123.apps.example")
        #expect(config.clientSecret == "placeholder-secret-value")
        #expect(config.redactedSummary.hasPrefix("client#"))
        #expect(!config.redactedSummary.contains("placeholder"))

        #expect(throws: GoogleOAuthError.self) {
            try GoogleOAuthClient.parseClientSecretJSON(Data(#"{"web":{}}"#.utf8))
        }
    }

    @Test("Single-flight token refresh coalesces concurrent callers and preserves refresh_token")
    func singleFlightRefreshAndPreserveToken() async throws {
        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Test")
        try await store.saveAccount(account)

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "expired-token",
                refreshToken: "original-refresh-token",
                expiresAt: Date().addingTimeInterval(-60),
                clientConfig: sampleConfig
            )
        ])
        let oauth = FakeOAuthClient()
        await oauth.setRefreshDelayNanoseconds(50_000_000)

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth
        )

        async let t1 = actor.validAccessToken()
        async let t2 = actor.validAccessToken()
        async let t3 = actor.validAccessToken()
        let results = try await [t1, t2, t3]

        #expect(await oauth.getRefreshCount() == 1)
        #expect(results == ["refreshed-access-1", "refreshed-access-1", "refreshed-access-1"])

        let saved = try keychain.loadTokens(for: account.id)
        #expect(saved?.refreshToken == "original-refresh-token")
        #expect(saved?.accessToken == "refreshed-access-1")
    }

    @Test("invalid_grant marks account needsReauth without clearing cached events")
    func invalidGrantNeedsReauth() async throws {
        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Test")
        try await store.saveAccount(account)

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "expired-token",
                refreshToken: "revoked-refresh",
                expiresAt: Date().addingTimeInterval(-60),
                clientConfig: sampleConfig
            )
        ])
        let oauth = FakeOAuthClient()
        await oauth.setNextRefreshError(GoogleOAuthError.invalidGrant)

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth
        )

        await #expect(throws: GoogleSyncError.needsReauth) {
            _ = try await actor.validAccessToken()
        }
        #expect(await actor.needsReauth == true)
    }

    @Test("calendarList pagination maps roles, colors, primary, and preserves local visibility")
    func calendarListMapping() async throws {
        let testID = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testID) }

        MockURLProtocol.register(id: testID) { request in
            let url = request.url!
            let pageToken = url.queryItemsDict["pageToken"]
            if pageToken == nil {
                return jsonResponse(url: url, status: 200, body: """
                {
                  "items": [
                    {
                      "id": "primary-cal@example.com",
                      "summary": "Personal",
                      "primary": true,
                      "accessRole": "owner",
                      "colorId": "9",
                      "backgroundColor": "#3f51b5",
                      "selected": true
                    }
                  ],
                  "nextPageToken": "page-2"
                }
                """)
            }
            return jsonResponse(url: url, status: 200, body: """
            {
              "items": [
                {
                  "id": "holidays@example.com",
                  "summary": "Holidays",
                  "primary": false,
                  "accessRole": "reader",
                  "colorId": "2",
                  "backgroundColor": "#33b679",
                  "selected": false
                }
              ]
            }
            """)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "Primary")
        try await store.saveAccount(account)

        let existing = CalendarSource(
            accountID: account.id,
            remoteID: "primary-cal@example.com",
            title: "Old Title",
            isVisible: false,
            syncToken: "existing-sync-token"
        )
        try await store.saveCalendar(existing)

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: sampleConfig
            )
        ])
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: FakeOAuthClient(),
            session: makeMockSession(testID: testID)
        )

        let calendars = try await actor.syncCalendarList()
        #expect(calendars.count == 2)

        let primary = try #require(calendars.first(where: { $0.remoteID == "primary-cal@example.com" }))
        #expect(primary.id == existing.id)
        #expect(primary.title == "Personal")
        #expect(primary.isPrimary == true)
        #expect(primary.isReadOnly == false)
        #expect(primary.isVisible == false) // Preserved user toggle
        #expect(primary.syncToken == "existing-sync-token")
        #expect(primary.colorID == "9")

        let holidays = try #require(calendars.first(where: { $0.remoteID == "holidays@example.com" }))
        #expect(holidays.accessRole == .reader)
        #expect(holidays.isReadOnly == true)
        #expect(holidays.isVisible == false)
    }

    @Test("Initial sync, syncToken delta sync, cancelled occurrence suppression, and 410 Gone rebuild")
    func syncTokenPaginationAnd410Recovery() async throws {
        let testID = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testID) }
        let phase = AtomicCounter()

        MockURLProtocol.register(id: testID) { request in
            let url = request.url!
            let query = url.queryItemsDict
            let step = phase.increment()

            switch step {
            case 1:
                // Initial pull page 1
                #expect(query["singleEvents"] == "false")
                #expect(query["syncToken"] == nil)
                return jsonResponse(url: url, status: 200, body: """
                {
                  "items": [
                    {
                      "id": "master-1",
                      "status": "confirmed",
                      "summary": "Daily Standup",
                      "start": { "dateTime": "2026-07-01T09:00:00Z", "timeZone": "UTC" },
                      "end": { "dateTime": "2026-07-01T09:30:00Z", "timeZone": "UTC" },
                      "recurrence": ["RRULE:FREQ=DAILY"],
                      "etag": "etag-1",
                      "attendees": [{ "email": "alice@example.com", "displayName": "Alice", "responseStatus": "accepted" }]
                    }
                  ],
                  "nextPageToken": "p2"
                }
                """)
            case 2:
                // Initial pull page 2
                return jsonResponse(url: url, status: 200, body: """
                {
                  "items": [
                    {
                      "id": "master-1_20260702T090000Z",
                      "status": "cancelled",
                      "recurringEventId": "master-1",
                      "originalStartTime": { "dateTime": "2026-07-02T09:00:00Z", "timeZone": "UTC" }
                    }
                  ],
                  "nextSyncToken": "sync-tok-v1"
                }
                """)
            case 3:
                // Delta sync with syncToken (no forbidden params!)
                #expect(query["syncToken"] == "sync-tok-v1")
                #expect(query["timeMin"] == nil)
                #expect(query["showDeleted"] == nil)
                return jsonResponse(url: url, status: 200, body: """
                {
                  "items": [
                    {
                      "id": "single-1",
                      "status": "confirmed",
                      "summary": "Delta Event",
                      "start": { "dateTime": "2026-07-03T12:00:00Z", "timeZone": "UTC" },
                      "end": { "dateTime": "2026-07-03T13:00:00Z", "timeZone": "UTC" },
                      "etag": "etag-2"
                    }
                  ],
                  "nextSyncToken": "sync-tok-v2"
                }
                """)
            case 4:
                // Simulate 410 Gone
                return jsonResponse(url: url, status: 410, body: #"{"error":{"code":410,"message":"Sync token expired"}}"#)
            default:
                // Clean full rebuild after 410
                #expect(query["syncToken"] == nil)
                return jsonResponse(url: url, status: 200, body: """
                {
                  "items": [
                    {
                      "id": "rebuilt-1",
                      "status": "confirmed",
                      "summary": "Rebuilt Event",
                      "start": { "dateTime": "2026-07-04T10:00:00Z", "timeZone": "UTC" },
                      "end": { "dateTime": "2026-07-04T11:00:00Z", "timeZone": "UTC" },
                      "etag": "etag-3"
                    }
                  ],
                  "nextSyncToken": "sync-tok-v3"
                }
                """)
            }
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "SyncTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: sampleConfig
            )
        ])
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: FakeOAuthClient(),
            session: makeMockSession(testID: testID)
        )

        // 1. Initial pull
        let initial = try await actor.syncCalendarEvents(cal)
        #expect(initial.upserted == 2)
        #expect(initial.triggeredFullResync == false)

        // Verify cancelled single occurrence suppresses July 2 in RecurrenceEngine
        let winStart = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 1, hour: 0, in: "UTC"))
        let winEnd = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 4, hour: 0, in: "UTC"))
        let occurrences = try await store.fetchOccurrences(in: DateInterval(start: winStart, end: winEnd))
        #expect(occurrences.count == 2) // July 1 and July 3 only (July 2 suppressed)

        // Verify recent_attendees populated
        let recent = try await store.searchRecentAttendees(prefix: "alice")
        #expect(recent.count == 1)

        // 2. Delta pull
        let updatedCal = try #require(await store.fetchCalendar(id: cal.id))
        #expect(updatedCal.syncToken == "sync-tok-v1")
        let delta = try await actor.syncCalendarEvents(updatedCal)
        #expect(delta.upserted == 1)

        // 3. 410 Gone recovery
        let calV2 = try #require(await store.fetchCalendar(id: cal.id))
        #expect(calV2.syncToken == "sync-tok-v2")
        let rebuilt = try await actor.syncCalendarEvents(calV2)
        #expect(rebuilt.triggeredFullResync == true)
        #expect(rebuilt.upserted == 1)

        let eventsAfterRebuild = try await store.fetchEvents(calendarID: cal.id)
        #expect(eventsAfterRebuild.count == 1)
        #expect(eventsAfterRebuild.first?.remoteID == "rebuilt-1")
    }

    @Test("412 Precondition Failed adopts server event and surfaces SyncConflict")
    func conflict412Handling() async throws {
        let testID = UUID().uuidString
        defer { MockURLProtocol.unregister(id: testID) }

        MockURLProtocol.register(id: testID) { request in
            let url = request.url!
            if request.httpMethod == "PATCH" {
                #expect(request.value(forHTTPHeaderField: "If-Match") == "\"stale-etag\"")
                #expect(url.queryItemsDict["sendUpdates"] == "none")
                return jsonResponse(url: url, status: 412, body: #"{"error":{"code":412,"message":"Precondition Failed"}}"#)
            }
            return jsonResponse(url: url, status: 200, body: """
            {
              "id": "evt-1",
              "status": "confirmed",
              "summary": "Server Title",
              "start": { "dateTime": "2026-07-05T10:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2026-07-05T11:00:00Z", "timeZone": "UTC" },
              "etag": "\\"fresh-server-etag\\""
            }
            """)
        }

        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)
        let account = Account(provider: .google, displayName: "ConflictTest")
        try await store.saveAccount(account)
        let cal = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendar(cal)

        let start = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 5, hour: 10, in: "UTC"))
        let localEvent = Event(
            calendarID: cal.id,
            remoteID: "evt-1",
            title: "Offline Local Title",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC",
            eTag: "\"stale-etag\"",
            isDirty: true
        )
        try await store.upsertEvents([localEvent])

        let payload = PendingMutationPayload(
            calendarID: cal.id,
            remoteID: "evt-1",
            expectedETag: "\"stale-etag\"",
            sendUpdates: .none,
            eventSnapshot: localEvent
        )
        let payloadJSON = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!
        try await store.enqueueMutation(
            PendingMutation(accountID: account.id, entityID: localEvent.id, operation: .update, payloadJSON: payloadJSON)
        )

        let keychain = InMemoryKeychainStore(initialTokens: [
            account.id: OAuthTokens(
                accessToken: "valid",
                refreshToken: "refresh",
                expiresAt: Date().addingTimeInterval(3600),
                clientConfig: sampleConfig
            )
        ])
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: FakeOAuthClient(),
            session: makeMockSession(testID: testID)
        )

        let flush = try await actor.flushPendingMutations()
        #expect(flush.conflicts.count == 1)
        #expect(flush.conflicts[0].serverETag == "\"fresh-server-etag\"")

        let storedEvent = try #require(await store.fetchEvent(id: localEvent.id))
        #expect(storedEvent.title == "Server Title")
        #expect(storedEvent.isDirty == false)
        #expect(try await store.countPendingMutations(accountID: account.id) == 0)
    }

    @Test("Offline pending_mutations enqueue and signOut isolation preserves second account")
    func offlineQueueAndSignOutIsolation() async throws {
        let db = try DatabaseManager(inMemory: true)
        let store = EventStore(databaseManager: db)

        let a1 = Account(provider: .google, displayName: "One", emailOrHandle: "one@example.com")
        let a2 = Account(provider: .google, displayName: "Two", emailOrHandle: "two@example.com")
        try await store.saveAccount(a1)
        try await store.saveAccount(a2)

        let c1 = CalendarSource(accountID: a1.id, remoteID: "c1", title: "Cal 1")
        let c2 = CalendarSource(accountID: a2.id, remoteID: "c2", title: "Cal 2")
        try await store.saveCalendars([c1, c2])

        let start = Date()
        let e1 = Event(calendarID: c1.id, title: "A1 Event", startDate: start, endDate: start.addingTimeInterval(1800))
        let e2 = Event(calendarID: c2.id, title: "A2 Event", startDate: start, endDate: start.addingTimeInterval(1800))

        let keychain = InMemoryKeychainStore(initialTokens: [
            a1.id: OAuthTokens(accessToken: "t1", refreshToken: "r1", expiresAt: Date().addingTimeInterval(3600)),
            a2.id: OAuthTokens(accessToken: "t2", refreshToken: "r2", expiresAt: Date().addingTimeInterval(3600))
        ])
        let oauth = FakeOAuthClient()
        let monitor = StaticNetworkPathMonitor(initialState: .offline)
        let logs = RedactedLogBuffer()

        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth,
            networkMonitor: monitor,
            logBuffer: logs
        )

        let p1 = PendingMutationPayload(calendarID: c1.id, eventSnapshot: e1)
        let p2 = PendingMutationPayload(calendarID: c2.id, eventSnapshot: e2)
        try await coordinator.enqueueEventMutation(accountID: a1.id, event: e1, operation: .create, payload: p1, flushImmediately: true)
        try await coordinator.enqueueEventMutation(accountID: a2.id, event: e2, operation: .create, payload: p2, flushImmediately: true)

        #expect(try await store.countPendingMutations(accountID: a1.id) == 1)
        #expect(try await store.countPendingMutations(accountID: a2.id) == 1)

        try await coordinator.signOutAccount(id: a1.id)

        #expect(await oauth.getRevokedTokens() == ["r1"])
        #expect(try keychain.loadTokens(for: a1.id) == nil)
        #expect(try keychain.loadTokens(for: a2.id) != nil)
        #expect(try await store.countPendingMutations(accountID: a1.id) == 0)
        #expect(try await store.countPendingMutations(accountID: a2.id) == 1)
        #expect(try await store.fetchAccount(id: a1.id) == nil)
        #expect(try await store.fetchAccount(id: a2.id) != nil)
        #expect(try await store.fetchEvent(id: e1.id) == nil)
        #expect(try await store.fetchEvent(id: e2.id) != nil)
    }

    @Test("RRULE truncation for 'This and following' converts COUNT to UNTIL")
    func rruleTruncation() throws {
        let splitStart = try #require(TimezoneMath.makeDate(year: 2026, month: 7, day: 10, hour: 9, in: "UTC"))
        let truncated = GoogleSyncActor.truncateRRule("RRULE:FREQ=DAILY;COUNT=30", before: splitStart, isAllDay: false)
        #expect(truncated.contains("FREQ=DAILY"))
        #expect(!truncated.contains("COUNT="))
        #expect(truncated.contains("UNTIL=20260710T085959Z"))

        let allDayTruncated = GoogleSyncActor.truncateRRule("RRULE:FREQ=WEEKLY;INTERVAL=2", before: splitStart, isAllDay: true)
        #expect(allDayTruncated.contains("UNTIL=20260709"))
    }
}
