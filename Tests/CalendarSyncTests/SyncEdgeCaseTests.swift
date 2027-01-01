import Foundation
import Testing
@testable import CalendarCore
@testable import CalendarStorage
@testable import CalendarSync

// MARK: - Test Doubles

private final class EdgeCaseURLProtocol: URLProtocol, @unchecked Sendable {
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
        let testID = request.value(forHTTPHeaderField: "X-Edge-Test-ID") ?? ""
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

private func makeEdgeSession(testID: String) -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [EdgeCaseURLProtocol.self]
    config.httpAdditionalHeaders = ["X-Edge-Test-ID": testID]
    return URLSession(configuration: config)
}

private func makeHTTPResponse(
    url: URL,
    status: Int,
    body: String,
    headers: [String: String] = [:]
) -> (HTTPURLResponse, Data) {
    var allHeaders = ["Content-Type": "application/json"]
    for (k, v) in headers {
        allHeaders[k] = v
    }
    let response = HTTPURLResponse(
        url: url,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: allHeaders
    )!
    return (response, Data(body.utf8))
}

private extension URL {
    var queryMap: [String: String] {
        var map: [String: String] = [:]
        for item in URLComponents(url: self, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            map[item.name] = item.value ?? ""
        }
        return map
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }

    var value: Int {
        lock.withLock { count }
    }
}

private actor EdgeFakeOAuthClient: GoogleOAuthClientProtocol {
    var nextRefreshError: Error?
    var refreshCallCount = 0
    var revokedTokens: [String] = []

    func setNextRefreshError(_ error: Error?) {
        nextRefreshError = error
    }

    func getRefreshCount() -> Int { refreshCallCount }
    func getRevokedTokens() -> [String] { revokedTokens }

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
        refreshCallCount += 1
        if let nextRefreshError {
            throw nextRefreshError
        }
        return OAuthTokens(
            accessToken: "fresh-\(refreshCallCount)",
            refreshToken: existingTokens.refreshToken,
            expiresAt: Date().addingTimeInterval(3600),
            scopes: existingTokens.scopes,
            clientConfig: existingTokens.clientConfig ?? config
        )
    }

    func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        GoogleUserInfo(sub: "sub-edge", email: "edge@example.com")
    }

    func revokeToken(_ token: String) async {
        revokedTokens.append(token)
    }
}

private let edgeClientConfig = GoogleOAuthClientConfig(
    clientID: "edge-placeholder-id.apps.example",
    clientSecret: "edge-placeholder-secret"
)

private func makeStoreAndAccount(
    name: String = "EdgeAccount"
) async throws -> (EventStore, Account, CalendarSource, InMemoryKeychainStore) {
    let db = try DatabaseManager(inMemory: true)
    let store = EventStore(databaseManager: db)
    let account = Account(provider: .google, displayName: name)
    try await store.saveAccount(account)
    let calendar = CalendarSource(accountID: account.id, remoteID: "primary", title: "Primary")
    try await store.saveCalendar(calendar)
    let keychain = InMemoryKeychainStore(initialTokens: [
        account.id: OAuthTokens(
            accessToken: "valid-placeholder",
            refreshToken: "refresh-placeholder",
            expiresAt: Date().addingTimeInterval(3600),
            clientConfig: edgeClientConfig
        )
    ])
    return (store, account, calendar, keychain)
}

// MARK: - Tests

@Suite("Google OAuth & Sync Engine Edge Case Tests")
struct SyncEdgeCaseTests {
    // MARK: OAuth Error Mapping & Redaction

    @Test("OAuth actionable error messages cover standard errors without leaking secret descriptions")
    func oauthActionableErrorMapping() {
        let codes = [
            "invalid_client",
            "redirect_uri_mismatch",
            "access_denied",
            "invalid_grant",
            "unauthorized_client",
            "org_internal",
            "invalid_scope",
            "invalid_request",
            "unsupported_grant_type",
            "admin_policy_enforced",
            "expired_token",
            "temporarily_unavailable",
            "server_error",
            "slow_down"
        ]
        for code in codes {
            let msg = GoogleOAuthError.actionableMessage(for: "  \(code.uppercased())  ")
            #expect(msg != nil, "Expected actionable guidance for \(code)")
            let desc = GoogleOAuthError.tokenRequestFailed(statusCode: 400, errorCode: code).errorDescription ?? ""
            #expect(desc.contains(code))
            #expect(desc.contains(msg ?? ""))
        }
        #expect(GoogleOAuthError.actionableMessage(for: "totally_unknown_code") == nil)
        #expect(GoogleOAuthError.actionableMessage(for: "   ") == nil)

        // Ensure raw error_description values are never echoed back.
        let secretMarker = "SENSITIVE_VALUE_NEVER_ECHO_12345"
        let payload = """
        {
          "error": "invalid_client",
          "error_description": "bad secret \(secretMarker)"
        }
        """
        let extracted = GoogleOAuthClient.extractErrorDetails(from: Data(payload.utf8))
        #expect(extracted.code == "invalid_client")
        #expect(extracted.description == GoogleOAuthError.actionableMessage(for: "invalid_client"))
        #expect(!(extracted.description?.contains(secretMarker) ?? false))

        // Also supports Google API error envelope.
        let apiPayload = """
        {
          "error": {
            "code": 403,
            "message": "forbidden \(secretMarker)",
            "errors": [{ "reason": "org_internal", "message": "\(secretMarker)" }]
          }
        }
        """
        let apiExtracted = GoogleOAuthClient.extractErrorDetails(from: Data(apiPayload.utf8))
        #expect(apiExtracted.code == "org_internal")
        #expect(!(apiExtracted.description?.contains(secretMarker) ?? false))
    }

    @Test("Query percent-decoding follows RFC 3986 (+ literal vs %20) and validates callback URLs")
    func queryPercentDecodingAndCallbackVariants() {
        let params = GoogleOAuthClient.decodeQueryParameters(
            fromPercentEncodedQuery: "code=4%2F0Ab+Cd%20Ef&state=st%3D1&code=ignored-dup",
            treatPlusAsSpace: false
        )
        #expect(params?["code"] == "4/0Ab+Cd Ef")
        #expect(params?["state"] == "st=1")

        let formParams = GoogleOAuthClient.decodeQueryParameters(
            fromPercentEncodedQuery: "msg=hello+world%21",
            treatPlusAsSpace: true
        )
        #expect(formParams?["msg"] == "hello world!")

        // Malformed percent escape must fail cleanly.
        #expect(GoogleOAuthClient.decodeQueryParameters(fromPercentEncodedQuery: "code=%ZZ") == nil)

        // Absolute-form loopback callback URL and percent-encoded code.
        let state = "expected-state-42"
        let absOK = GoogleOAuthClient.parseCallbackRequestLine(
            "GET http://127.0.0.1:54321/callback?code=4%2Fabc+def&state=\(state) HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(absOK == .success("4/abc+def"))

        // Non-loopback absolute URL must be rejected.
        let nonLoopback = GoogleOAuthClient.parseCallbackRequestLine(
            "GET http://example.com/callback?code=abc&state=\(state) HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(nonLoopback == .failure(.invalidResponse))

        // Error callback with matching state surfaces error code.
        let orgErr = GoogleOAuthClient.parseCallbackRequestLine(
            "GET /callback?error=org_internal&state=\(state) HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(orgErr == .failure(.tokenRequestFailed(statusCode: 400, errorCode: "org_internal")))

        // Mismatched state always beats error parameter.
        let mismatchBeatsErr = GoogleOAuthClient.parseCallbackRequestLine(
            "GET /callback?error=access_denied&state=wrong HTTP/1.1\r\n",
            expectedState: state
        )
        #expect(mismatchBeatsErr == .failure(.stateMismatch))
    }

    @Test("parseClientSecretJSON trims whitespace, defaults optional URIs, and rejects insecure endpoints")
    func parseClientSecretJSONEdgeCases() throws {
        let minimalJSON = """
        {
          "installed": {
            "client_id": "  trimmed-id.apps.example  ",
            "client_secret": "  trimmed-secret  "
          }
        }
        """
        let minimal = try GoogleOAuthClient.parseClientSecretJSON(Data(minimalJSON.utf8))
        #expect(minimal.clientID == "trimmed-id.apps.example")
        #expect(minimal.clientSecret == "trimmed-secret")
        #expect(minimal.authURI == GoogleOAuthClientConfig.defaultAuthURI)
        #expect(minimal.tokenURI == GoogleOAuthClientConfig.defaultTokenURI)

        let loopbackJSON = """
        {
          "installed": {
            "client_id": "local-id",
            "client_secret": "local-secret",
            "auth_uri": "  http://127.0.0.1:8080/auth  ",
            "token_uri": "http://localhost:8080/token"
          }
        }
        """
        let loopback = try GoogleOAuthClient.parseClientSecretJSON(Data(loopbackJSON.utf8))
        #expect(loopback.authURI.absoluteString == "http://127.0.0.1:8080/auth")
        #expect(loopback.tokenURI.absoluteString == "http://localhost:8080/token")

        let insecureJSON = """
        {
          "installed": {
            "client_id": "bad-id",
            "client_secret": "bad-secret",
            "token_uri": "http://example.com/token"
          }
        }
        """
        #expect(throws: GoogleOAuthError.self) {
            try GoogleOAuthClient.parseClientSecretJSON(Data(insecureJSON.utf8))
        }
    }

    @Test("OAuthTokens.isExpired clamps negative leeway and respects positive leeway")
    func tokenExpiryLeeway() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let tokens = OAuthTokens(
            accessToken: "tok",
            refreshToken: "ref",
            expiresAt: now.addingTimeInterval(60)
        )
        #expect(tokens.isExpired(leeway: 120, now: now) == true)
        #expect(tokens.isExpired(leeway: 30, now: now) == false)
        #expect(tokens.isExpired(leeway: -500, now: now) == false)
        #expect(tokens.isExpired(leeway: -500, now: now.addingTimeInterval(60)) == true)
    }

    // MARK: Transient Error vs invalid_grant

    @Test("Transient 5xx and network errors during refresh never mark needsReauth")
    func transientRefreshErrorsDoNotMarkNeedsReauth() async throws {
        let (store, account, _, keychain) = try await makeStoreAndAccount()
        try keychain.saveTokens(
            OAuthTokens(
                accessToken: "expired",
                refreshToken: "valid-refresh",
                expiresAt: Date().addingTimeInterval(-30),
                clientConfig: edgeClientConfig
            ),
            for: account.id
        )

        let oauth = EdgeFakeOAuthClient()
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth
        )

        await oauth.setNextRefreshError(GoogleOAuthError.tokenRequestFailed(statusCode: 503, errorCode: "temporarily_unavailable"))
        await #expect(throws: GoogleOAuthError.self) {
            _ = try await actor.validAccessToken()
        }
        #expect(await actor.needsReauth == false)

        await oauth.setNextRefreshError(URLError(.notConnectedToInternet))
        await #expect(throws: URLError.self) {
            _ = try await actor.validAccessToken()
        }
        #expect(await actor.needsReauth == false)

        // Contrast: invalid_grant must mark needsReauth.
        await oauth.setNextRefreshError(GoogleOAuthError.invalidGrant)
        await #expect(throws: GoogleSyncError.needsReauth) {
            _ = try await actor.validAccessToken()
        }
        #expect(await actor.needsReauth == true)
    }

    // MARK: Pagination Loop Safety

    @Test("calendarList pagination guards against repeated and cyclic nextPageToken")
    func calendarListPaginationLoopGuard() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        let callCount = LockedCounter()
        EdgeCaseURLProtocol.register(id: testID) { request in
            let step = callCount.increment()
            let token = step == 1 ? "tok-a" : (step == 2 ? "tok-b" : "tok-a")
            return makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "items": [{ "id": "cal-\(step)", "summary": "Cal \(step)" }],
              "nextPageToken": "\(token)"
            }
            """)
        }

        let (store, account, _, keychain) = try await makeStoreAndAccount()
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )

        await #expect(throws: GoogleSyncError.paginationLoopDetected) {
            _ = try await actor.syncCalendarList()
        }
        #expect(callCount.value == 3)
    }

    @Test("events.list pagination guards against nextPageToken cycles and ignores blank tokens")
    func eventsPaginationLoopGuardAndBlankToken() async throws {
        let cycleID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: cycleID) }

        let calls = LockedCounter()
        EdgeCaseURLProtocol.register(id: cycleID) { request in
            let step = calls.increment()
            let nextToken = step == 1 ? "p1" : "p1"
            return makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "items": [],
              "nextPageToken": "\(nextToken)"
            }
            """)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: cycleID)
        )

        await #expect(throws: GoogleSyncError.paginationLoopDetected) {
            _ = try await actor.syncCalendarEvents(calendar)
        }
        #expect(calls.value == 2)

        // Blank whitespace nextPageToken terminates cleanly.
        let blankID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: blankID) }
        EdgeCaseURLProtocol.register(id: blankID) { request in
            makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "items": [],
              "nextPageToken": "   ",
              "nextSyncToken": "sync-clean"
            }
            """)
        }
        let cleanActor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: blankID)
        )
        let res = try await cleanActor.syncCalendarEvents(calendar)
        #expect(res.upserted == 0)
        #expect(try await store.fetchCalendar(id: calendar.id)?.syncToken == "sync-clean")
    }

    // MARK: Retry-After RFC 9110 Parsing

    @Test("Retry-After supports delta-seconds, HTTP-date formats, and clamps excessive/invalid values")
    func retryAfterParsing() {
        let now = Date(timeIntervalSince1970: 1_800_000_000) // Thu, 14 Jan 2027 08:00:00 GMT
        let imfFormatter = DateFormatter()
        imfFormatter.calendar = Calendar(identifier: .gregorian)
        imfFormatter.locale = Locale(identifier: "en_US_POSIX")
        imfFormatter.timeZone = .gmt
        imfFormatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"

        // Delta-seconds
        #expect(GoogleSyncActor.parseRetryAfter("0", now: now) == 0)
        #expect(GoogleSyncActor.parseRetryAfter(" 120 ", now: now) == 120)
        #expect(GoogleSyncActor.parseRetryAfter("999999", now: now) == GoogleSyncActor.maxRetryAfterSeconds)
        #expect(GoogleSyncActor.parseRetryAfter("-10", now: now) == nil)
        #expect(GoogleSyncActor.parseRetryAfter("inf", now: now) == nil)
        #expect(GoogleSyncActor.parseRetryAfter("nan", now: now) == nil)
        #expect(GoogleSyncActor.parseRetryAfter("   ", now: now) == nil)
        #expect(GoogleSyncActor.parseRetryAfter(nil, now: now) == nil)

        // IMF-fixdate (future and past)
        let futureHeader = imfFormatter.string(from: now.addingTimeInterval(45))
        #expect(abs((GoogleSyncActor.parseRetryAfter(futureHeader, now: now) ?? -1) - 45) < 0.001)

        let farFutureHeader = imfFormatter.string(from: now.addingTimeInterval(86_400))
        #expect(GoogleSyncActor.parseRetryAfter(farFutureHeader, now: now) == GoogleSyncActor.maxRetryAfterSeconds)

        let pastHeader = imfFormatter.string(from: now.addingTimeInterval(-30))
        #expect(GoogleSyncActor.parseRetryAfter(pastHeader, now: now) == 0)

        // RFC 850 obsolete format
        let rfc850Formatter = DateFormatter()
        rfc850Formatter.calendar = Calendar(identifier: .gregorian)
        rfc850Formatter.locale = Locale(identifier: "en_US_POSIX")
        rfc850Formatter.timeZone = .gmt
        rfc850Formatter.dateFormat = "EEEE, dd-MMM-yy HH:mm:ss 'GMT'"
        let rfc850Header = rfc850Formatter.string(from: now.addingTimeInterval(90))
        #expect(abs((GoogleSyncActor.parseRetryAfter(rfc850Header, now: now) ?? -1) - 90) < 0.001)

        // ANSI C asctime format
        let asctimeFormatter = DateFormatter()
        asctimeFormatter.calendar = Calendar(identifier: .gregorian)
        asctimeFormatter.locale = Locale(identifier: "en_US_POSIX")
        asctimeFormatter.timeZone = .gmt
        asctimeFormatter.dateFormat = "EEE MMM d HH:mm:ss yyyy"
        let asctimeHeader = asctimeFormatter.string(from: now.addingTimeInterval(60))
        #expect(abs((GoogleSyncActor.parseRetryAfter(asctimeHeader, now: now) ?? -1) - 60) < 0.001)

        // SyncCoordinator.backoffDelay clamps excessive and ignores non-finite values
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: 99_999) == GoogleSyncActor.maxRetryAfterSeconds)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: .infinity) == 30)
        #expect(SyncCoordinator.backoffDelay(attempt: 0, retryAfter: .nan) == 30)
    }

    // MARK: 410 Gone Preserving Dirty Local Edits

    @Test("410 Gone full resync clears syncToken and preserves local dirty events")
    func gone410PreservesDirtyEvents() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        let phase = LockedCounter()
        EdgeCaseURLProtocol.register(id: testID) { request in
            let step = phase.increment()
            if step == 1 {
                return makeHTTPResponse(url: request.url!, status: 410, body: #"{"error":{"code":410,"message":"Gone"}}"#)
            }
            #expect(request.url?.queryMap["syncToken"] == nil)
            return makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "items": [
                {
                  "id": "dirty-1",
                  "status": "confirmed",
                  "summary": "Server Old Title",
                  "start": { "dateTime": "2027-02-01T10:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-02-01T11:00:00Z", "timeZone": "UTC" },
                  "etag": "\\"etag-srv\\""
                },
                {
                  "id": "dirty-cancelled",
                  "status": "cancelled"
                },
                {
                  "id": "fresh-1",
                  "status": "confirmed",
                  "summary": "Fresh Server Event",
                  "start": { "dateTime": "2027-02-02T10:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-02-02T11:00:00Z", "timeZone": "UTC" },
                  "etag": "\\"etag-fresh\\""
                }
              ],
              "nextSyncToken": "sync-after-410"
            }
            """)
        }

        var (store, account, varCal, keychain) = try await makeStoreAndAccount()
        varCal.syncToken = "expired-token"
        try await store.saveCalendar(varCal)

        let base = try #require(TimezoneMath.makeDate(year: 2027, month: 2, day: 1, hour: 10, in: "UTC"))
        let dirtyEvent = Event(
            calendarID: varCal.id,
            remoteID: "dirty-1",
            title: "Local Unsynced Edit",
            startDate: base,
            endDate: base.addingTimeInterval(3600),
            timeZoneID: "UTC",
            isDirty: true
        )
        let dirtyCancelled = Event(
            calendarID: varCal.id,
            remoteID: "dirty-cancelled",
            title: "Local Pending Edit on Cancelled",
            startDate: base.addingTimeInterval(7200),
            endDate: base.addingTimeInterval(10_800),
            timeZoneID: "UTC",
            isDirty: true
        )
        let staleClean = Event(
            calendarID: varCal.id,
            remoteID: "stale-clean",
            title: "Should Be Purged",
            startDate: base.addingTimeInterval(14_400),
            endDate: base.addingTimeInterval(18_000),
            timeZoneID: "UTC",
            isDirty: false
        )
        try await store.upsertEvents([dirtyEvent, dirtyCancelled, staleClean])

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )

        let result = try await actor.syncCalendarEvents(varCal)
        #expect(result.triggeredFullResync == true)
        #expect(result.upserted == 1)

        let savedDirty = try #require(await store.fetchEvent(id: dirtyEvent.id))
        #expect(savedDirty.title == "Local Unsynced Edit")
        #expect(savedDirty.isDirty == true)

        let savedDirtyCancelled = try #require(await store.fetchEvent(id: dirtyCancelled.id))
        #expect(savedDirtyCancelled.title == "Local Pending Edit on Cancelled")
        #expect(savedDirtyCancelled.isDirty == true)

        #expect(try await store.fetchEvent(id: staleClean.id) == nil)
        #expect(try await store.fetchEvent(calendarID: varCal.id, remoteID: "fresh-1") != nil)
        #expect(try await store.fetchCalendar(id: varCal.id)?.syncToken == "sync-after-410")
    }

    // MARK: 412 Conflict Safety

    @Test("412 on single-instance patch does not overwrite master row and refreshes exception ETag")
    func conflict412OnMasterSingleInstancePreservesMaster() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        EdgeCaseURLProtocol.register(id: testID) { request in
            let url = request.url!
            if request.httpMethod == "PATCH" {
                return makeHTTPResponse(
                    url: url,
                    status: 412,
                    body: #"{"error":{"code":412,"message":"Precondition Failed"}}"#,
                    headers: ["ETag": "\"inst-etag-hdr\""]
                )
            }
            // Server GET omits etag field so fallbackETag header must be persisted.
            return makeHTTPResponse(url: url, status: 200, body: """
            {
              "id": "m1_20270302T090000Z",
              "recurringEventId": "m1",
              "originalStartTime": { "dateTime": "2027-03-02T09:00:00Z", "timeZone": "UTC" },
              "status": "confirmed",
              "summary": "Server Exception",
              "start": { "dateTime": "2027-03-02T10:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-03-02T10:30:00Z", "timeZone": "UTC" }
            }
            """)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let mar1 = try #require(TimezoneMath.makeDate(year: 2027, month: 3, day: 1, hour: 9, in: "UTC"))
        let mar2 = try #require(TimezoneMath.makeDate(year: 2027, month: 3, day: 2, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: calendar.id,
            remoteID: "m1",
            title: "Master Series",
            startDate: mar1,
            endDate: mar1.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=5",
            eTag: "\"m-etag\""
        )
        try await store.upsertEvents([master])

        let payload = PendingMutationPayload(
            calendarID: calendar.id,
            remoteID: "m1_20270302T090000Z",
            expectedETag: "\"stale\"",
            sendUpdates: .none,
            recurrenceScope: .this,
            occurrenceOriginalStart: mar2,
            eventSnapshot: master
        )
        let json = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!
        try await store.enqueueMutation(
            PendingMutation(accountID: account.id, entityID: master.id, operation: .update, payloadJSON: json)
        )

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        let result = try await actor.flushPendingMutations()
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].serverETag == "\"inst-etag-hdr\"")
        #expect(result.conflicts[0].localSnapshot?.title == "Master Series")

        // Master row must remain untouched.
        let storedMaster = try #require(await store.fetchEvent(id: master.id))
        #expect(storedMaster.title == "Master Series")
        #expect(storedMaster.rrule == "FREQ=DAILY;COUNT=5")

        // Exception row gets saved with refreshed header ETag.
        let storedExc = try #require(await store.fetchEvent(calendarID: calendar.id, remoteID: "m1_20270302T090000Z"))
        #expect(storedExc.title == "Server Exception")
        #expect(storedExc.eTag == "\"inst-etag-hdr\"")
        #expect(storedExc.recurringMasterID == master.id)
    }

    @Test("412 with unmappable server body still refreshes ETag and preserves local snapshot in conflict")
    func conflict412UnmappableBodyPreservesEdit() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        EdgeCaseURLProtocol.register(id: testID) { request in
            let url = request.url!
            if request.httpMethod == "PATCH" {
                return makeHTTPResponse(
                    url: url,
                    status: 412,
                    body: #"{"error":{"code":412}}"#,
                    headers: ["ETag": "\"hdr-v2\""]
                )
            }
            // Empty event object cannot be mapped to domain (no start/originalStartTime).
            return makeHTTPResponse(url: url, status: 200, body: #"{"id":"evt-u"}"#)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 3, day: 5, hour: 10, in: "UTC"))
        let localEvent = Event(
            calendarID: calendar.id,
            remoteID: "evt-u",
            title: "My Pending Edit",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "UTC",
            eTag: "\"old\"",
            isDirty: true
        )
        try await store.upsertEvents([localEvent])
        let payload = PendingMutationPayload(
            calendarID: calendar.id,
            remoteID: "evt-u",
            expectedETag: "\"old\"",
            sendUpdates: .none,
            eventSnapshot: localEvent
        )
        let json = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!
        try await store.enqueueMutation(
            PendingMutation(accountID: account.id, entityID: localEvent.id, operation: .update, payloadJSON: json)
        )

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        let result = try await actor.flushPendingMutations()
        #expect(result.conflicts.count == 1)
        #expect(result.conflicts[0].serverETag == "\"hdr-v2\"")
        #expect(result.conflicts[0].localSnapshot?.title == "My Pending Edit")
        #expect(try await store.fetchEvent(id: localEvent.id)?.eTag == "\"hdr-v2\"")
    }

    // MARK: Sign-Out During In-Flight Sync

    @Test("signOutAccount during in-flight sync cancels cleanly without resurrecting accountState")
    func signOutDuringInFlightSync() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        let (enteredStream, enteredContinuation) = AsyncStream<Void>.makeStream()
        let releaseServer = DispatchSemaphore(value: 0)
        EdgeCaseURLProtocol.register(id: testID) { request in
            enteredContinuation.yield(())
            _ = releaseServer.wait(timeout: .now() + 2)
            return makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "items": [{ "id": "primary", "summary": "Primary", "primary": true, "accessRole": "owner" }]
            }
            """)
        }

        let (store, account, _, keychain) = try await makeStoreAndAccount(name: "InFlight")
        let oauth = EdgeFakeOAuthClient()
        let coordinator = SyncCoordinator(
            eventStore: store,
            keychainStore: keychain,
            oauthClient: oauth,
            networkMonitor: StaticNetworkPathMonitor(initialState: .online),
            session: makeEdgeSession(testID: testID)
        )

        let syncTask = Task {
            await coordinator.syncAccount(id: account.id)
        }

        // Wait until the sync request is actually in flight inside URLProtocol.
        var iterator = enteredStream.makeAsyncIterator()
        _ = await iterator.next()

        try await coordinator.signOutAccount(id: account.id)
        releaseServer.signal()
        _ = await syncTask.value

        #expect(await coordinator.snapshotStates().isEmpty)
        #expect(await coordinator.snapshotConflicts().isEmpty)
        #expect(await oauth.getRevokedTokens() == ["refresh-placeholder"])
        #expect(try keychain.loadTokens(for: account.id) == nil)
        #expect(try await store.fetchAccount(id: account.id) == nil)
    }

    // MARK: DTO & Date Parser Round-Trip

    @Test("All-day 1-day, multi-day, and nil-end DST fallback preserve exclusive end.date")
    func allDayExclusiveEndRoundTrip() throws {
        let calID = UUID()
        let oneDayDTO = GoogleEventDTO(
            id: "ad-1",
            summary: "One Day",
            start: GoogleEventDateTime(date: "2027-04-10"),
            end: GoogleEventDateTime(date: "2027-04-11")
        )
        let oneDay = try #require(oneDayDTO.toDomain(calendarID: calID))
        let back1 = GoogleEventDTO.fromDomain(oneDay)
        #expect(back1.start?.date == "2027-04-10")
        #expect(back1.end?.date == "2027-04-11")
        #expect(back1.start?.dateTime == nil)
        #expect(back1.end?.timeZone == nil)

        let multiDayDTO = GoogleEventDTO(
            id: "ad-m",
            summary: "Conference",
            start: GoogleEventDateTime(date: "2027-04-10"),
            end: GoogleEventDateTime(date: "2027-04-14")
        )
        let multiDay = try #require(multiDayDTO.toDomain(calendarID: calID))
        let backM = GoogleEventDTO.fromDomain(multiDay)
        #expect(backM.start?.date == "2027-04-10")
        #expect(backM.end?.date == "2027-04-14")

        // Nil end on DST spring-forward date in America/Los_Angeles (2027-03-14 is 23h day).
        let dstDTO = GoogleEventDTO(
            id: "ad-dst",
            summary: "DST Day",
            start: GoogleEventDateTime(date: "2027-03-14", timeZone: "America/Los_Angeles"),
            end: nil
        )
        let dstEvent = try #require(dstDTO.toDomain(calendarID: calID))
        #expect(GoogleDateParser.formatAllDayDate(dstEvent.startDate, timeZoneID: "America/Los_Angeles") == "2027-03-14")
        #expect(GoogleDateParser.formatAllDayDate(dstEvent.endDate, timeZoneID: "America/Los_Angeles") == "2027-03-15")
    }

    @Test("DTO round-trips eventType, partial payloads, and unknown fields without stripping or crashing")
    func dtoUnknownFieldsAndPartialPayloads() throws {
        let json = """
        {
          "id": "evt-rich",
          "summary": "Deep Work",
          "eventType": "focusTime",
          "start": { "dateTime": "2027-05-01T10:00:00+05:30" },
          "end": { "dateTime": "2027-05-01T11:30:00+05:30" },
          "focusTimeProperties": { "autoDeclineMode": "declineAllConflictingInvitations", "chatStatus": "doNotDisturb" },
          "workingLocationProperties": { "type": "homeOffice" },
          "outOfOfficeProperties": { "autoDeclineMode": "declineNone" },
          "attendees": [{}, { "email": "bob@example.com" }],
          "reminders": {},
          "conferenceData": {},
          "customFutureField": { "nested": [1, true, "ok", null] }
        }
        """
        let dto = try JSONDecoder().decode(GoogleEventDTO.self, from: Data(json.utf8))
        #expect(dto.eventType == "focusTime")
        #expect(dto.unknownFields?["customFutureField"] != nil)

        let reencoded = try JSONEncoder().encode(dto)
        let redecoded = try JSONDecoder().decode(GoogleEventDTO.self, from: reencoded)
        #expect(redecoded == dto)

        let domain = try #require(dto.toDomain(calendarID: UUID()))
        #expect(domain.eventType == .focusTime)
        #expect(dto.toAttendees(eventID: domain.id).count == 1)

        // Verify outOfOffice and workingLocation map cleanly.
        for typeStr in ["outOfOffice", "workingLocation"] {
            let typed = GoogleEventDTO(
                id: "evt-\(typeStr)",
                start: GoogleEventDateTime(dateTime: "2027-05-01T10:00:00Z"),
                end: GoogleEventDateTime(dateTime: "2027-05-01T11:00:00Z"),
                eventType: typeStr
            )
            let mapped = try #require(typed.toDomain(calendarID: UUID()))
            #expect(mapped.eventType.rawValue == typeStr)
        }
    }

    @Test("GoogleDateParser handles RFC 3339 fractional seconds, offsets, and rejects invalid dates")
    func rfc3339AndAllDayParsing() throws {
        let base = try #require(GoogleDateParser.parseDateTime("2027-06-15T12:30:00Z"))
        let millis = try #require(GoogleDateParser.parseDateTime("2027-06-15T12:30:00.250Z"))
        #expect(abs(millis.timeIntervalSince(base) - 0.25) < 0.001)

        let nanos = try #require(GoogleDateParser.parseDateTime("2027-06-15T12:30:00.500123456Z"))
        #expect(abs(nanos.timeIntervalSince(base) - 0.5) < 0.001)

        let plusOffset = try #require(GoogleDateParser.parseDateTime("2027-06-15T18:00:00+05:30"))
        #expect(abs(plusOffset.timeIntervalSince(base)) < 0.001)

        let minusOffset = try #require(GoogleDateParser.parseDateTime("2027-06-15T04:30:00-08:00"))
        #expect(abs(minusOffset.timeIntervalSince(base)) < 0.001)

        let lowerTZ = try #require(GoogleDateParser.parseDateTime("2027-06-15t12:30:00z"))
        #expect(abs(lowerTZ.timeIntervalSince(base)) < 0.001)

        // Missing timeZone falls back to UTC for timed events.
        let parsedNoTZ = try #require(
            GoogleDateParser.parseEventDateTime(GoogleEventDateTime(dateTime: "2027-06-15T12:30:00Z"))
        )
        #expect(parsedNoTZ.timeZoneID == "UTC")

        // Non-lenient Gregorian parser rejects impossible dates.
        #expect(GoogleDateParser.parseAllDayDate("2027-02-30", timeZoneID: "UTC") == nil)
    }

    // MARK: RRULE Truncation Edge Cases

    @Test("truncateRRule handles COUNT, existing UNTIL, WKST, whitespace, and case insensitivity")
    func truncateRRuleEdgeCases() throws {
        let splitTimed = try #require(TimezoneMath.makeDate(year: 2027, month: 4, day: 10, hour: 9, in: "UTC"))
        let r1 = GoogleSyncActor.truncateRRule(
            "RRULE:FREQ=WEEKLY; INTERVAL=2; BYDAY=MO,WE; WKST=SU; count=12; ",
            before: splitTimed,
            isAllDay: false
        )
        #expect(r1 == "FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;WKST=SU;UNTIL=20270410T085959Z")

        let r2 = GoogleSyncActor.truncateRRule(
            "rrule:FREQ=DAILY;UNTIL=20271231T235959Z;WKST=MO",
            before: splitTimed,
            isAllDay: false
        )
        #expect(r2 == "FREQ=DAILY;WKST=MO;UNTIL=20270410T085959Z")

        let splitAllDay = try #require(TimezoneMath.makeDate(year: 2027, month: 4, day: 10, hour: 0, in: "America/New_York"))
        let r3 = GoogleSyncActor.truncateRRule(
            "FREQ=WEEKLY;UNTIL=20270601;WKST=SU",
            before: splitAllDay,
            isAllDay: true,
            timeZoneID: "America/New_York"
        )
        #expect(r3 == "FREQ=WEEKLY;WKST=SU;UNTIL=20270409")
    }

    // MARK: Audit Finding Regressions

    @Test("404/410 on scope=.this never deletes the recurring master row")
    func notFound404OnThisScopePreservesMaster() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        EdgeCaseURLProtocol.register(id: testID) { request in
            makeHTTPResponse(url: request.url!, status: 404, body: #"{"error":{"code":404}}"#)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 5, day: 1, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: calendar.id,
            remoteID: "master-keep",
            title: "Keep Me",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=5"
        )
        try await store.upsertEvents([master])

        let payload = PendingMutationPayload(
            calendarID: calendar.id,
            remoteID: "master-keep_20270502T090000Z",
            sendUpdates: .none,
            recurrenceScope: .this,
            occurrenceOriginalStart: start.addingTimeInterval(86_400),
            eventSnapshot: master
        )
        let json = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!
        try await store.enqueueMutation(
            PendingMutation(accountID: account.id, entityID: master.id, operation: .update, payloadJSON: json)
        )

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        _ = try await actor.flushPendingMutations()

        let stillThere = try await store.fetchEvent(id: master.id)
        #expect(stillThere != nil)
        #expect(stillThere?.title == "Keep Me")
        #expect(try await store.countPendingMutations(accountID: account.id) == 0)
    }

    @Test("Consecutive offline mutations chain remoteID and fresh server eTag without self-412")
    func consecutiveOfflineMutationsChainETag() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        let seenIfMatch = LockedStringList()
        EdgeCaseURLProtocol.register(id: testID) { request in
            let url = request.url!
            if request.httpMethod == "POST" {
                return makeHTTPResponse(url: url, status: 200, body: """
                {
                  "id": "srv-chained",
                  "status": "confirmed",
                  "summary": "V1",
                  "start": { "dateTime": "2027-05-10T10:00:00Z", "timeZone": "UTC" },
                  "end": { "dateTime": "2027-05-10T11:00:00Z", "timeZone": "UTC" },
                  "etag": "\\"etag-v1\\""
                }
                """)
            }
            let ifMatch = request.value(forHTTPHeaderField: "If-Match") ?? ""
            seenIfMatch.append(ifMatch)
            let expected = seenIfMatch.values.count == 1 ? "\"etag-v1\"" : "\"etag-v2\""
            guard ifMatch == expected else {
                return makeHTTPResponse(url: url, status: 412, body: #"{"error":{"code":412}}"#)
            }
            let nextTag = seenIfMatch.values.count == 1 ? "\"etag-v2\"" : "\"etag-v3\""
            let escaped = nextTag.replacingOccurrences(of: "\"", with: "\\\"")
            return makeHTTPResponse(url: url, status: 200, body: """
            {
              "id": "srv-chained",
              "status": "confirmed",
              "summary": "Updated",
              "start": { "dateTime": "2027-05-10T10:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-05-10T11:00:00Z", "timeZone": "UTC" },
              "etag": "\(escaped)"
            }
            """)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 5, day: 10, hour: 10, in: "UTC"))
        let event = Event(
            calendarID: calendar.id,
            title: "Offline V1",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            timeZoneID: "UTC"
        )
        try await store.upsertEvents([event])
        let encoder = JSONEncoder()
        let createPayload = PendingMutationPayload(calendarID: calendar.id, sendUpdates: .none, eventSnapshot: event)
        var edit2 = event
        edit2.title = "Offline V2"
        let updatePayload1 = PendingMutationPayload(calendarID: calendar.id, sendUpdates: .none, eventSnapshot: edit2)
        var edit3 = event
        edit3.title = "Offline V3"
        let updatePayload2 = PendingMutationPayload(calendarID: calendar.id, sendUpdates: .none, eventSnapshot: edit3)

        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: event.id,
                operation: .create,
                payloadJSON: String(data: try encoder.encode(createPayload), encoding: .utf8)!
            )
        )
        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: event.id,
                operation: .update,
                payloadJSON: String(data: try encoder.encode(updatePayload1), encoding: .utf8)!
            )
        )
        try await store.enqueueMutation(
            PendingMutation(
                accountID: account.id,
                entityID: event.id,
                operation: .update,
                payloadJSON: String(data: try encoder.encode(updatePayload2), encoding: .utf8)!
            )
        )

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        let result = try await actor.flushPendingMutations()
        #expect(result.flushed == 3)
        #expect(result.conflicts.isEmpty)
        #expect(seenIfMatch.values == ["\"etag-v1\"", "\"etag-v2\""])
        #expect(try await store.fetchEvent(id: event.id)?.eTag == "\"etag-v3\"")
    }

    @Test("syncAll isolates per-calendar 403/500 errors and syncs remaining calendars")
    func syncAllIsolatesCalendarErrors() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        EdgeCaseURLProtocol.register(id: testID) { request in
            let url = request.url!
            if url.path.hasSuffix("/calendarList") {
                return makeHTTPResponse(url: url, status: 200, body: """
                {
                  "items": [
                    { "id": "broken-cal", "summary": "Broken", "accessRole": "reader", "timeZone": "UTC" },
                    { "id": "good-cal", "summary": "Good", "accessRole": "owner", "timeZone": "America/New_York" }
                  ]
                }
                """)
            }
            if url.path.contains("broken-cal") {
                return makeHTTPResponse(url: url, status: 403, body: #"{"error":{"code":403,"errors":[{"reason":"forbidden"}]}}"#)
            }
            return makeHTTPResponse(url: url, status: 200, body: """
            {
              "items": [
                {
                  "id": "good-evt",
                  "status": "confirmed",
                  "summary": "Still Synced",
                  "start": { "dateTime": "2027-05-12T14:00:00Z" },
                  "end": { "dateTime": "2027-05-12T15:00:00Z" }
                }
              ],
              "nextSyncToken": "good-tok"
            }
            """)
        }

        let (store, account, _, keychain) = try await makeStoreAndAccount()
        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        let result = try await actor.syncAll()
        #expect(result.calendarsSynced == 2)
        #expect(result.eventsUpserted == 1)

        let goodCal = try #require(await store.fetchCalendars(accountID: account.id).first(where: { $0.remoteID == "good-cal" }))
        let goodEvt = try #require(await store.fetchEvent(calendarID: goodCal.id, remoteID: "good-evt"))
        #expect(goodEvt.title == "Still Synced")
        #expect(goodEvt.timeZoneID == "America/New_York")
    }

    @Test("fromDomain decodes both [ICSReminder] arrays and GoogleEventReminders objects")
    func remindersJSONThreeWayCompatibility() throws {
        let baseStart = try #require(TimezoneMath.makeDate(year: 2027, month: 5, day: 15, hour: 10, in: "UTC"))
        let icsJSON = String(data: try JSONEncoder().encode([ICSReminder(method: "popup", minutes: 15)]), encoding: .utf8)!
        let eventICS = Event(
            calendarID: UUID(),
            title: "ICS Reminder",
            startDate: baseStart,
            endDate: baseStart.addingTimeInterval(1800),
            timeZoneID: "UTC",
            remindersJSON: icsJSON
        )
        let dtoICS = GoogleEventDTO.fromDomain(eventICS)
        #expect(dtoICS.reminders?.useDefault == false)
        #expect(dtoICS.reminders?.overrides?.first?.minutes == 15)
        #expect(dtoICS.reminders?.overrides?.first?.method == "popup")

        let eventEmpty = Event(
            calendarID: UUID(),
            title: "No Reminder",
            startDate: baseStart,
            endDate: baseStart.addingTimeInterval(1800),
            timeZoneID: "UTC",
            remindersJSON: "[]"
        )
        let dtoEmpty = GoogleEventDTO.fromDomain(eventEmpty)
        #expect(dtoEmpty.reminders?.useDefault == false)
        #expect(dtoEmpty.reminders?.overrides == nil)

        let googleJSON = #"{"useDefault":false,"overrides":[{"method":"email","minutes":30}]}"#
        let eventGoogle = Event(
            calendarID: UUID(),
            title: "Google Reminder",
            startDate: baseStart,
            endDate: baseStart.addingTimeInterval(1800),
            timeZoneID: "UTC",
            remindersJSON: googleJSON
        )
        let dtoGoogle = GoogleEventDTO.fromDomain(eventGoogle)
        #expect(dtoGoogle.reminders?.overrides?.first?.method == "email")
        #expect(dtoGoogle.reminders?.overrides?.first?.minutes == 30)
    }

    @Test("Incremental sync omits singleEvents and prunes orphan cancelled exceptions")
    func incrementalSyncOmitsSingleEventsAndPrunesOrphans() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        EdgeCaseURLProtocol.register(id: testID) { request in
            let url = request.url!
            #expect(url.queryMap["syncToken"] == "tok-inc")
            #expect(url.queryMap["singleEvents"] == nil)
            #expect(url.queryMap["showDeleted"] == nil)
            return makeHTTPResponse(url: url, status: 200, body: """
            {
              "items": [
                { "id": "m-del", "status": "cancelled" },
                { "id": "m-del_20270601T090000Z", "status": "cancelled", "recurringEventId": "m-del" }
              ],
              "nextSyncToken": "tok-inc-2"
            }
            """)
        }

        var (store, account, calendar, keychain) = try await makeStoreAndAccount()
        calendar.syncToken = "tok-inc"
        try await store.saveCalendar(calendar)

        let start = try #require(TimezoneMath.makeDate(year: 2027, month: 6, day: 1, hour: 9, in: "UTC"))
        let master = Event(
            calendarID: calendar.id,
            remoteID: "m-del",
            title: "Deleted Master",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY"
        )
        let orphan = Event(
            calendarID: calendar.id,
            remoteID: "m-del_20270601T090000Z",
            title: "Orphan Exc",
            startDate: start,
            endDate: start.addingTimeInterval(1800),
            timeZoneID: "UTC",
            recurringMasterID: master.id,
            status: .cancelled,
            recurrenceID: start
        )
        try await store.upsertEvents([master, orphan])

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        let res = try await actor.syncCalendarEvents(calendar)
        #expect(res.upserted == 0)
        #expect(try await store.fetchEvents(calendarID: calendar.id).isEmpty)
    }

    @Test("Applying .all update from a detached override preserves master schedule and rrule")
    func allUpdateFromOverridePreservesMasterSchedule() async throws {
        let testID = UUID().uuidString
        defer { EdgeCaseURLProtocol.unregister(id: testID) }

        let capturedBody = LockedStringList()
        EdgeCaseURLProtocol.register(id: testID) { request in
            var bodyData = request.httpBody ?? Data()
            if bodyData.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
                defer { buffer.deallocate() }
                while stream.hasBytesAvailable {
                    let count = stream.read(buffer, maxLength: 4096)
                    if count > 0 { bodyData.append(buffer, count: count) } else { break }
                }
            }
            capturedBody.append(String(bytes: bodyData, encoding: .utf8) ?? "")
            return makeHTTPResponse(url: request.url!, status: 200, body: """
            {
              "id": "m-all",
              "status": "confirmed",
              "summary": "Renamed Series",
              "start": { "dateTime": "2027-07-01T09:00:00Z", "timeZone": "UTC" },
              "end": { "dateTime": "2027-07-01T09:30:00Z", "timeZone": "UTC" },
              "recurrence": ["RRULE:FREQ=DAILY;COUNT=10"],
              "etag": "\\"m-v2\\""
            }
            """)
        }

        let (store, account, calendar, keychain) = try await makeStoreAndAccount()
        let jul1 = try #require(TimezoneMath.makeDate(year: 2027, month: 7, day: 1, hour: 9, in: "UTC"))
        let jul5 = try #require(TimezoneMath.makeDate(year: 2027, month: 7, day: 5, hour: 15, in: "UTC"))
        let master = Event(
            calendarID: calendar.id,
            remoteID: "m-all",
            title: "Original Series",
            startDate: jul1,
            endDate: jul1.addingTimeInterval(1800),
            timeZoneID: "UTC",
            rrule: "FREQ=DAILY;COUNT=10",
            eTag: "\"m-v1\""
        )
        let override = Event(
            calendarID: calendar.id,
            remoteID: "m-all_20270705T090000Z",
            title: "Renamed Series",
            startDate: jul5,
            endDate: jul5.addingTimeInterval(3600),
            timeZoneID: "UTC",
            recurringMasterID: master.id,
            eTag: "\"ov-v1\"",
            isDirty: true,
            recurrenceID: jul5
        )
        try await store.upsertEvents([master, override])

        let payload = PendingMutationPayload(
            calendarID: calendar.id,
            remoteID: master.remoteID,
            expectedETag: master.eTag,
            sendUpdates: .none,
            recurrenceScope: .all,
            eventSnapshot: override
        )
        let json = String(data: try JSONEncoder().encode(payload), encoding: .utf8)!
        try await store.enqueueMutation(
            PendingMutation(accountID: account.id, entityID: override.id, operation: .update, payloadJSON: json)
        )

        let actor = GoogleSyncActor(
            accountID: account.id,
            eventStore: store,
            keychainStore: keychain,
            oauthClient: EdgeFakeOAuthClient(),
            session: makeEdgeSession(testID: testID)
        )
        _ = try await actor.flushPendingMutations()

        let patchedDTO = try JSONDecoder().decode(GoogleEventDTO.self, from: Data((capturedBody.values.first ?? "{}").utf8))
        #expect(patchedDTO.summary == "Renamed Series")
        #expect(patchedDTO.recurrence == ["RRULE:FREQ=DAILY;COUNT=10"])
        #expect(patchedDTO.start?.dateTime == "2027-07-01T09:00:00Z")
    }
}

private final class LockedStringList: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ value: String) {
        lock.withLock { storage.append(value) }
    }

    var values: [String] {
        lock.withLock { storage }
    }
}
