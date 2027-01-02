import Foundation
import Testing
@testable import CalendarCore
@testable import CalendarStorage
@testable import CalendarSync

// MARK: - Test Doubles

private final class CrashSafetyURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (HTTPURLResponse, Data)

    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]
    private static let lock = NSLock()

    static func register(id: String, handler: @escaping Handler) {
        lock.withLock {
            handlers[id] = handler
        }
    }

    static func unregister(id: String) {
        _ = lock.withLock {
            handlers.removeValue(forKey: id)
        }
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let testID = request.value(forHTTPHeaderField: "X-CrashSafety-Test-ID") ?? ""
        let handler = Self.lock.withLock { Self.handlers[testID] }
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

private func makeTestSession(testID: String) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CrashSafetyURLProtocol.self]
    config.httpAdditionalHeaders = ["X-CrashSafety-Test-ID": testID]
    return URLSession(configuration: config)
}

private func makeRawResponse(
    url: URL,
    status: Int,
    data: Data,
    headers: [String: String] = [:]
) -> (HTTPURLResponse, Data) {
    let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: headers
    ) ?? HTTPURLResponse()
    return (response, data)
}

private final class StubOAuthClient: GoogleOAuthClientProtocol, @unchecked Sendable {
    func signIn(
        config: GoogleOAuthClientConfig,
        timeoutSeconds: TimeInterval
    ) async throws -> (tokens: OAuthTokens, userInfo: GoogleUserInfo) {
        throw GoogleOAuthError.cancelled
    }

    func cancelSignIn() async {}

    func refreshTokens(
        existingTokens: OAuthTokens,
        config: GoogleOAuthClientConfig
    ) async throws -> OAuthTokens {
        OAuthTokens(
            accessToken: "refreshed-access",
            refreshToken: existingTokens.refreshToken,
            expiresAt: Date().addingTimeInterval(3600),
            clientConfig: config
        )
    }

    func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        GoogleUserInfo(sub: "sub-1", email: "user@example.com")
    }

    func revokeToken(_ token: String) async {}
}

private func makeTestConfig() -> GoogleOAuthClientConfig {
    GoogleOAuthClientConfig(
        clientID: "test-client-id",
        clientSecret: "test-client-secret",
        authURI: URL(string: "https://auth.example.test/auth") ?? GoogleOAuthClientConfig.defaultAuthURI,
        tokenURI: URL(string: "https://auth.example.test/token") ?? GoogleOAuthClientConfig.defaultTokenURI
    )
}

private func makeValidTokens(config: GoogleOAuthClientConfig? = nil) -> OAuthTokens {
    OAuthTokens(
        accessToken: "access-token",
        refreshToken: "refresh-token",
        expiresAt: Date().addingTimeInterval(3600),
        clientConfig: config ?? makeTestConfig()
    )
}

// MARK: - Suite

@Suite("CalendarSync Crash & Fuzz Safety Tests")
struct SyncCrashSafetyTests {
    // MARK: JSONValue & DTO Hardening

    @Test("Deeply nested JSONValue throws cleanly without stack overflow")
    func deeplyNestedJSONValue() throws {
        let depth = 120
        let nested = String(repeating: "[", count: depth) + "1" + String(repeating: "]", count: depth)
        let data = Data(nested.utf8)

        #expect(throws: (any Error).self) {
            _ = try JSONDecoder().decode(JSONValue.self, from: data)
        }
    }

    @Test("Non-finite doubles in JSONValue encode safely as null")
    func nonFiniteJSONValueEncodesAsNull() throws {
        let value = JSONValue.object([
            "nan": .number(.nan),
            "posInf": .number(.infinity),
            "negInf": .number(-.infinity),
            "finite": .number(42.5)
        ])
        let encoded = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: encoded)
        guard case let .object(dict) = decoded else {
            Issue.record("Expected JSONValue.object")
            return
        }
        #expect(dict["nan"] == .null)
        #expect(dict["posInf"] == .null)
        #expect(dict["negInf"] == .null)
        #expect(dict["finite"] == .number(42.5))
    }

    @Test("GoogleEventDTO handles empty colorId, unknown eventType, and malformed subfields")
    func malformedEventDTOSubfields() throws {
        let json = """
        {
          "id": "evt-1",
          "eventType": "someFutureGoogleEventType",
          "colorId": "   ",
          "start": { "dateTime": "2027-01-05T10:00:00Z" },
          "end": { "dateTime": "2027-01-05T11:00:00Z" },
          "attendees": [
            { "email": "good@example.com", "responseStatus": "accepted" },
            { "email": 12345 },
            null,
            { "email": "" }
          ],
          "reminders": {
            "useDefault": false,
            "overrides": [
              { "method": "popup", "minutes": 15 },
              { "method": "popup", "minutes": "bad" },
              null
            ]
          },
          "conferenceData": {
            "entryPoints": [
              { "entryPointType": "video", "uri": "   " },
              { "entryPointType": 999 },
              null,
              { "entryPointType": "video", "uri": "https://meet.google.com/abc-defg-hij" }
            ]
          }
        }
        """
        let dto = try JSONDecoder().decode(GoogleEventDTO.self, from: Data(json.utf8))
        let event = dto.toDomain(calendarID: UUID())
        #expect(event != nil)
        #expect(event?.eventType == .default)
        #expect(event?.colorID == nil)
        #expect(dto.attendees?.count == 2)
        #expect(dto.toAttendees(eventID: UUID()).count == 1)
        #expect(dto.reminders?.overrides?.count == 1)
        #expect(dto.conferenceData?.entryPoints?.count == 2)
        #expect(dto.conferenceData?.primaryVideoURL == nil)
    }

    @Test("GoogleEventDTO caps unknownFields and ignores deeply nested unknown values")
    func unknownFieldsCapAndDepthSafety() throws {
        var pairs: [String] = [
            "\"id\":\"evt-cap\"",
            "\"start\":{\"dateTime\":\"2027-01-05T10:00:00Z\"}",
            "\"end\":{\"dateTime\":\"2027-01-05T11:00:00Z\"}"
        ]
        let deep = String(repeating: "{\"a\":", count: 80) + "1" + String(repeating: "}", count: 80)
        pairs.append("\"tooDeep\":\(deep)")
        for idx in 0..<(GoogleEventDTO.maxUnknownFields + 100) {
            pairs.append("\"x_\(idx)\":\(idx)")
        }
        let json = "{\(pairs.joined(separator: ","))}"
        let dto = try JSONDecoder().decode(GoogleEventDTO.self, from: Data(json.utf8))
        #expect(dto.id == "evt-cap")
        #expect((dto.unknownFields?.count ?? 0) <= GoogleEventDTO.maxUnknownFields)
        #expect(dto.unknownFields?["tooDeep"] == nil)
    }

    @Test("GoogleCalendarListResponse and GoogleEventsListResponse decode lossily")
    func lossyListResponses() throws {
        let calJSON = """
        {
          "items": [
            { "id": "primary", "summaryOverride": "   ", "summary": "Work", "colorId": "", "backgroundColor": "  " },
            { "id": 123 },
            null
          ]
        }
        """
        let calResp = try JSONDecoder().decode(GoogleCalendarListResponse.self, from: Data(calJSON.utf8))
        #expect(calResp.items?.count == 1)
        let domainCal = calResp.items?[0].toDomain(accountID: UUID())
        #expect(domainCal?.title == "Work")
        #expect(domainCal?.colorID == nil)
        #expect(domainCal?.colorHex == "#0A84FF")

        let evtJSON = """
        {
          "items": [
            { "id": "valid-1", "start": { "dateTime": "2027-01-05T10:00:00Z" } },
            12345,
            null,
            { "id": "valid-2" }
          ]
        }
        """
        let evtResp = try JSONDecoder().decode(GoogleEventsListResponse.self, from: Data(evtJSON.utf8))
        #expect(evtResp.items?.count == 2)
        #expect(evtResp.items?[0].toDomain(calendarID: UUID()) != nil)
        #expect(evtResp.items?[1].toDomain(calendarID: UUID()) == nil)
    }

    @Test("GoogleDateParser handles empty, invalid, and sub-millisecond dates safely")
    func dateParserEdgeCases() {
        #expect(GoogleDateParser.parseDateTime("") == nil)
        #expect(GoogleDateParser.parseDateTime("   ") == nil)
        #expect(GoogleDateParser.parseDateTime("not-a-date") == nil)
        #expect(GoogleDateParser.parseAllDayDate("") == nil)
        #expect(GoogleDateParser.parseAllDayDate("2027-99-99") == nil)
        #expect(GoogleDateParser.parseDateTime("2027-01-05t10:00:00.123456789z") != nil)
        let parsed = GoogleDateParser.parseRecurrenceLines([
            "EXDATE;TZID=Invalid/Zone:notadate,20270105",
            "EXDATE"
        ])
        #expect(parsed.rrule == nil)
        #expect(parsed.exdates.count == 1)
    }

    // MARK: Numeric Overflow & Retry-After Safety

    @Test("GoogleSyncError.rateLimited errorDescription never overflows Int")
    func rateLimitedDescriptionOverflowSafety() {
        let huge = GoogleSyncError.rateLimited(retryAfter: 1e30).errorDescription ?? ""
        #expect(huge.contains("3600"))
        let nan = GoogleSyncError.rateLimited(retryAfter: .nan).errorDescription ?? ""
        #expect(!nan.isEmpty)
        let neg = GoogleSyncError.rateLimited(retryAfter: -5).errorDescription ?? ""
        #expect(!neg.isEmpty)
    }

    @Test("parseRetryAfter handles huge, negative, NaN, and malformed headers")
    func parseRetryAfterEdgeCases() {
        #expect(GoogleSyncActor.parseRetryAfter(nil) == nil)
        #expect(GoogleSyncActor.parseRetryAfter("") == nil)
        #expect(GoogleSyncActor.parseRetryAfter("-10") == nil)
        #expect(GoogleSyncActor.parseRetryAfter("nan") == nil)
        #expect(GoogleSyncActor.parseRetryAfter("inf") == nil)
        #expect(GoogleSyncActor.parseRetryAfter("99999999999999999999999") == GoogleSyncActor.maxRetryAfterSeconds)
        #expect(GoogleSyncActor.parseRetryAfter("not-a-date") == nil)
    }

    @Test("OAuthTokens.isExpired handles NaN and infinite leeway safely")
    func tokensIsExpiredEdgeCases() {
        let now = Date()
        let future = OAuthTokens(
            accessToken: "a",
            refreshToken: "r",
            expiresAt: now.addingTimeInterval(600)
        )
        #expect(!future.isExpired(leeway: .nan, now: now))
        #expect(!future.isExpired(leeway: .infinity, now: now))
        #expect(!future.isExpired(leeway: -100, now: now))
    }

    @Test("SyncCoordinator.backoffDelay handles non-finite inputs safely")
    func backoffDelayEdgeCases() {
        #expect(SyncCoordinator.backoffDelay(attempt: -5, retryAfter: nil, jitterFactor: .nan) == 30)
        #expect(SyncCoordinator.backoffDelay(attempt: 999, retryAfter: nil, jitterFactor: .infinity) == 900)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: .nan, jitterFactor: 0) == 30)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: .infinity, jitterFactor: 0) == 30)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: -10, jitterFactor: 0) == 0)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: 1e20, jitterFactor: 0) == GoogleSyncActor.maxRetryAfterSeconds)
    }

    // MARK: OAuth Hardening

    @Test("OAuth helpers reject malformed callbacks and accept zero/negative byteCount safely")
    func oauthHelperSafety() {
        #expect(!GoogleOAuthClient.generateCodeVerifier(byteCount: 0).isEmpty)
        #expect(!GoogleOAuthClient.generateState(byteCount: -5).isEmpty)
        let badInputs = [
            "",
            "\r\n\r\n",
            "POST /callback?code=a&state=s HTTP/1.1",
            "GET /wrong?code=a&state=s HTTP/1.1",
            "GET http://evil.example/callback?code=a&state=s HTTP/1.1",
            "GET /callback?state=s HTTP/1.1",
            "GET /callback?code=a HTTP/1.1"
        ]
        for input in badInputs {
            if case .success = GoogleOAuthClient.parseCallbackRequestLine(input, expectedState: "s") {
                Issue.record("Unexpected success for input: \(input)")
            }
        }
        #expect(GoogleOAuthClient.decodeQueryParameters(fromPercentEncodedQuery: "code=%ZZ&state=s") == nil)
    }

    @Test("OAuth refreshTokens clamps huge expires_in safely")
    func oauthRefreshClampsHugeExpiresIn() async throws {
        let testID = "oauth-huge-expires-\(UUID().uuidString)"
        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleOAuthClientConfig.defaultTokenURI
            let body = """
            {"access_token":"new-tok","expires_in":9223372036854775807}
            """
            return makeRawResponse(url: url, status: 200, data: Data(body.utf8))
        }
        defer { CrashSafetyURLProtocol.unregister(id: testID) }

        let client = GoogleOAuthClient(session: makeTestSession(testID: testID))
        let config = makeTestConfig()
        let refreshed = try await client.refreshTokens(existingTokens: makeValidTokens(config: config), config: config)
        #expect(refreshed.accessToken == "new-tok")
        #expect(refreshed.expiresAt.timeIntervalSinceNow > 0)
        #expect(refreshed.expiresAt.timeIntervalSinceNow <= TimeInterval(10 * 365 * 86_400 + 60))
    }

    @Test("Pre-cancelled signIn returns cancelled without leaking or hanging")
    func preCancelledSignIn() async {
        let client = GoogleOAuthClient(openURLHandler: { _ in }, activateAppHandler: {})
        let config = makeTestConfig()
        let task = Task {
            try await client.signIn(config: config, timeoutSeconds: .nan)
        }
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch let error as GoogleOAuthError {
            #expect(error == .cancelled)
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    // MARK: GoogleSyncActor Malformed Payload & Duplicate Key Safety

    @Test("syncCalendarList survives duplicate local remoteIDs and empty remote IDs")
    func syncCalendarListDuplicateRemoteIDs() async throws {
        let testID = "sync-dup-cal-\(UUID().uuidString)"
        let store = EventStore(databaseManager: try DatabaseManager(inMemory: true))
        let account = Account(provider: .google, displayName: "dup@example.com")
        try await store.saveAccount(account)

        let cal1 = CalendarSource(accountID: account.id, remoteID: "primary", title: "Local 1")
        let cal2 = CalendarSource(accountID: account.id, remoteID: "primary", title: "Local 2")
        try await store.saveCalendars([cal1, cal2])

        let keychain = InMemoryKeychainStore(initialTokens: [account.id: makeValidTokens()])
        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleSyncActor.defaultBaseURL
            let body = """
            {
              "items": [
                { "id": "   ", "summary": "Empty ID" },
                { "id": "primary", "summary": "Primary" }
              ]
            }
            """
            return makeRawResponse(url: url, status: 200, data: Data(body.utf8))
        }
        defer { CrashSafetyURLProtocol.unregister(id: testID) }

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            session: makeTestSession(testID: testID)
        )

        let calendars = try await actor.syncCalendarList()
        #expect(calendars.count == 1)
        #expect(calendars.first?.remoteID == "primary")
    }

    @Test("syncCalendarEvents survives empty ids, invalid UTF-8 errors, and empty non-2xx bodies")
    func syncCalendarEventsMalformedPayloads() async throws {
        let testID = "sync-malformed-\(UUID().uuidString)"
        let store = EventStore(databaseManager: try DatabaseManager(inMemory: true))
        let account = Account(provider: .google, displayName: "fuzz@example.com")
        try await store.saveAccount(account)
        let calendar = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendars([calendar])

        let keychain = InMemoryKeychainStore(initialTokens: [account.id: makeValidTokens()])
        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleSyncActor.defaultBaseURL
            let body = """
            {
              "items": [
                { "id": "", "start": { "dateTime": "2027-01-05T10:00:00Z" } },
                { "id": "ex-empty-master", "recurringEventId": "", "start": { "dateTime": "2027-01-05T10:00:00Z" } },
                { "id": "ok-1", "summary": "Valid", "start": { "dateTime": "2027-01-05T10:00:00Z" }, "end": { "dateTime": "2027-01-05T11:00:00Z" } }
              ],
              "nextSyncToken": "tok-1"
            }
            """
            return makeRawResponse(url: url, status: 200, data: Data(body.utf8))
        }
        defer { CrashSafetyURLProtocol.unregister(id: testID) }

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            session: makeTestSession(testID: testID)
        )

        let result = try await actor.syncCalendarEvents(calendar)
        #expect(result.upserted == 1)

        // Now verify invalid UTF-8 non-2xx body does not crash.
        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleSyncActor.defaultBaseURL
            return makeRawResponse(url: url, status: 500, data: Data([0xFF, 0xFE, 0xFD]), headers: ["Retry-After": "-999"])
        }
        do {
            _ = try await actor.syncCalendarEvents(calendar)
            Issue.record("Expected error for HTTP 500")
        } catch let GoogleSyncError.rateLimited(retryAfter) {
            #expect(retryAfter == nil)
        }
    }

    @Test("syncCalendarEvents prunes non-cancelled orphan exception when master is deleted in Pass 1")
    func deletedMasterPrunesNonCancelledException() async throws {
        let testID = "sync-orphan-ex-\(UUID().uuidString)"
        let store = EventStore(databaseManager: try DatabaseManager(inMemory: true))
        let account = Account(provider: .google, displayName: "orphan@example.com")
        try await store.saveAccount(account)
        let calendar = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendars([calendar])

        let master = Event(
            calendarID: calendar.id,
            remoteID: "master-1",
            title: "Series",
            startDate: Date(),
            endDate: Date().addingTimeInterval(3600),
            rrule: "FREQ=DAILY"
        )
        let existingException = Event(
            calendarID: calendar.id,
            remoteID: "master-1_20270106T100000Z",
            title: "Modified Occurrence",
            startDate: Date().addingTimeInterval(86400),
            endDate: Date().addingTimeInterval(90000),
            recurringMasterID: master.id
        )
        try await store.upsertEvents([master, existingException])

        let keychain = InMemoryKeychainStore(initialTokens: [account.id: makeValidTokens()])
        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleSyncActor.defaultBaseURL
            let body = """
            {
              "items": [
                { "id": "master-1", "status": "cancelled" },
                {
                  "id": "master-1_20270106T100000Z",
                  "recurringEventId": "master-1",
                  "status": "confirmed",
                  "summary": "Orphaned",
                  "start": { "dateTime": "2027-01-06T10:00:00Z" },
                  "end": { "dateTime": "2027-01-06T11:00:00Z" }
                }
              ],
              "nextSyncToken": "tok-2"
            }
            """
            return makeRawResponse(url: url, status: 200, data: Data(body.utf8))
        }
        defer { CrashSafetyURLProtocol.unregister(id: testID) }

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            session: makeTestSession(testID: testID)
        )

        let result = try await actor.syncCalendarEvents(calendar)
        #expect(result.upserted == 0)
        #expect(result.deleted == 2)
        let remaining = try await store.fetchEvents(calendarID: calendar.id)
        #expect(remaining.isEmpty)
    }

    // MARK: Concurrency Stress Tests

    @Test("SyncCoordinator survives concurrent sync, signOut, resetCloudCache, and mutation enqueue")
    func coordinatorReentrancyStress() async throws {
        let testID = "coord-stress-\(UUID().uuidString)"
        let store = EventStore(databaseManager: try DatabaseManager(inMemory: true))
        let account = Account(provider: .google, displayName: "race@example.com")
        try await store.saveAccount(account)
        let calendar = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
        try await store.saveCalendars([calendar])
        let keychain = InMemoryKeychainStore(initialTokens: [account.id: makeValidTokens()])

        CrashSafetyURLProtocol.register(id: testID) { request in
            let url = request.url ?? GoogleSyncActor.defaultBaseURL
            let body = """
            { "items": [] }
            """
            return makeRawResponse(url: url, status: 200, data: Data(body.utf8))
        }
        defer { CrashSafetyURLProtocol.unregister(id: testID) }

        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: StubOAuthClient(),
            session: makeTestSession(testID: testID)
        )

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    _ = await coordinator.syncAllAccounts()
                }
            }
            group.addTask {
                try? await coordinator.resetCloudCache()
            }
            group.addTask {
                let evt = Event(
                    calendarID: calendar.id,
                    title: "Race Event",
                    startDate: Date(),
                    endDate: Date().addingTimeInterval(3600)
                )
                let payload = PendingMutationPayload(calendarID: calendar.id, eventSnapshot: evt)
                try? await coordinator.enqueueEventMutation(
                    accountID: account.id,
                    event: evt,
                    operation: .create,
                    payload: payload,
                    flushImmediately: true
                )
            }
            group.addTask {
                try? await coordinator.signOutAccount(id: account.id)
            }
        }

        let remainingStates = await coordinator.snapshotStates()
        #expect(remainingStates.count <= 1)
    }

    @Test("InMemoryKeychainStore survives concurrent reads, writes, and deletes")
    func keychainConcurrentAccess() async {
        let store = InMemoryKeychainStore()
        let ids = (0..<8).map { _ in UUID() }

        await withTaskGroup(of: Void.self) { group in
            for i in 0..<40 {
                let id = ids[i % ids.count]
                group.addTask {
                    if i.isMultiple(of: 3) {
                        try? store.saveTokens(makeValidTokens(), for: id)
                    } else if i.isMultiple(of: 5) {
                        try? store.deleteTokens(for: id)
                    } else {
                        _ = try? store.loadTokens(for: id)
                        _ = try? store.listAccountIDs()
                    }
                }
            }
        }

        let listed = (try? store.listAccountIDs()) ?? []
        #expect(listed.count <= ids.count)
    }
}
