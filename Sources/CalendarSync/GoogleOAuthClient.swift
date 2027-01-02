import CryptoKit
import Foundation
import Network
import Security
#if canImport(AppKit)
import AppKit
#endif

public final class GoogleOAuthClient: GoogleOAuthClientProtocol, Sendable {
    private let session: URLSession
    private let openURLHandler: @Sendable (URL) -> Void
    private let activateAppHandler: @Sendable () -> Void
    private let logSink: (any RedactedLogSink)?
    private let listenerQueue = DispatchQueue(label: "com.aetios2009.takt.oauth.listener")
    private let sessionLock = NSLock()
    private let sessionBox = ActiveSessionBox()

    public init(
        session: URLSession = .shared,
        openURLHandler: (@Sendable (URL) -> Void)? = nil,
        activateAppHandler: (@Sendable () -> Void)? = nil,
        logSink: (any RedactedLogSink)? = nil
    ) {
        self.session = session
        self.openURLHandler = openURLHandler ?? Self.defaultOpenURLHandler
        self.activateAppHandler = activateAppHandler ?? Self.defaultActivateAppHandler
        self.logSink = logSink
    }

    private static let defaultOpenURLHandler: @Sendable (URL) -> Void = { url in
        #if canImport(AppKit)
        Task { @MainActor in
            NSWorkspace.shared.open(url)
        }
        #else
        _ = url
        #endif
    }

    private static let defaultActivateAppHandler: @Sendable () -> Void = {
        #if canImport(AppKit)
        Task { @MainActor in
            NSApp?.activate(ignoringOtherApps: true)
        }
        #endif
    }

    // MARK: - PKCE, State & Config Helpers

    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func generateCodeVerifier(byteCount: Int = 32) -> String {
        base64URLEncode(generateRandomBytesFallback(count: byteCount))
    }

    public static func generateCodeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    public static func generateState(byteCount: Int = 32) -> String {
        base64URLEncode(generateRandomBytesFallback(count: byteCount))
    }

    public static func buildAuthorizationURL(
        config: GoogleOAuthClientConfig,
        redirectURI: String,
        codeChallenge: String,
        state: String
    ) throws -> URL {
        guard var components = URLComponents(url: config.authURI, resolvingAgainstBaseURL: false) else {
            throw GoogleOAuthError.invalidRedirectURL
        }

        components.queryItems = [
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthClientConfig.defaultScopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account")
        ]

        guard let url = components.url else {
            throw GoogleOAuthError.invalidRedirectURL
        }
        return url
    }

    public static func decodeQueryParameters(
        fromPercentEncodedQuery query: String?,
        treatPlusAsSpace: Bool = false
    ) -> [String: String]? {
        guard let query, !query.isEmpty else { return [:] }
        var params: [String: String] = [:]
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let rawName = parts.first, !rawName.isEmpty else { continue }
            let rawValue = parts.count > 1 ? String(parts[1]) : ""
            let nameSource = treatPlusAsSpace ? String(rawName).replacingOccurrences(of: "+", with: " ") : String(rawName)
            let valueSource = treatPlusAsSpace ? rawValue.replacingOccurrences(of: "+", with: " ") : rawValue
            guard let name = nameSource.removingPercentEncoding,
                  let value = valueSource.removingPercentEncoding else {
                return nil
            }
            if params[name] == nil {
                params[name] = value
            }
        }
        return params
    }

    static func parseCallbackComponents(fromRequestLine target: String) -> URLComponents? {
        if target.hasPrefix("http://") || target.hasPrefix("https://") {
            guard let components = URLComponents(string: target),
                  let host = components.host?.lowercased(),
                  host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]" else {
                return nil
            }
            return components
        }
        guard target.hasPrefix("/") else { return nil }
        return URLComponents(string: "http://127.0.0.1\(target)")
    }

    public static func parseCallbackRequestLine(
        _ rawHTTP: String,
        expectedState: String
    ) -> Result<String, GoogleOAuthError> {
        let firstLine = rawHTTP
            .split(whereSeparator: { $0 == "\r" || $0 == "\n" })
            .first
            .map(String.init) ?? ""

        let parts = firstLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2,
              parts[0] == "GET" else {
            return .failure(.invalidResponse)
        }

        let target = String(parts[1])
        guard let components = parseCallbackComponents(fromRequestLine: target),
              components.path == "/callback" else {
            return .failure(.invalidResponse)
        }

        guard let params = decodeQueryParameters(
            fromPercentEncodedQuery: components.percentEncodedQuery,
            treatPlusAsSpace: false
        ) else {
            return .failure(.invalidResponse)
        }

        if let returnedState = params["state"] {
            guard constantTimeEquals(returnedState, expectedState) else {
                return .failure(.stateMismatch)
            }
        }

        if let rawError = params["error"], !rawError.isEmpty {
            let errorCode = sanitizeErrorCode(rawError) ?? "unknown_error"
            if errorCode == "access_denied" {
                return .failure(.accessDenied)
            }
            return .failure(.tokenRequestFailed(statusCode: 400, errorCode: errorCode))
        }

        guard params["state"] != nil else {
            return .failure(.stateMismatch)
        }

        guard let code = params["code"], !code.isEmpty else {
            return .failure(.missingAuthorizationCode)
        }

        return .success(code)
    }

    public static func loadClientConfig(from url: URL) throws -> GoogleOAuthClientConfig {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw GoogleOAuthError.invalidClientSecretJSON("Unable to read client configuration file.")
        }
        return try parseClientSecretJSON(data)
    }

    public static func parseClientSecretJSON(_ data: Data) throws -> GoogleOAuthClientConfig {
        let wrapper: InstalledClientWrapper
        do {
            wrapper = try JSONDecoder().decode(InstalledClientWrapper.self, from: data)
        } catch {
            throw GoogleOAuthError.invalidClientSecretJSON("Expected Google Desktop app 'installed' JSON object.")
        }

        guard let installed = wrapper.installed else {
            throw GoogleOAuthError.invalidClientSecretJSON("Missing 'installed' Desktop app client object.")
        }

        let clientID = installed.clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientSecret = installed.clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty, !clientSecret.isEmpty else {
            throw GoogleOAuthError.invalidClientSecretJSON("Client ID and Client Secret must be non-empty.")
        }

        let authURI: URL
        if let rawAuthURI = installed.authURI?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawAuthURI.isEmpty {
            authURI = try validateEndpointURI(rawAuthURI, fieldName: "auth_uri")
        } else {
            authURI = GoogleOAuthClientConfig.defaultAuthURI
        }

        let tokenURI: URL
        if let rawTokenURI = installed.tokenURI?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTokenURI.isEmpty {
            tokenURI = try validateEndpointURI(rawTokenURI, fieldName: "token_uri")
        } else {
            tokenURI = GoogleOAuthClientConfig.defaultTokenURI
        }

        return GoogleOAuthClientConfig(
            clientID: clientID,
            clientSecret: clientSecret,
            authURI: authURI,
            tokenURI: tokenURI
        )
    }

    private static func validateEndpointURI(_ raw: String, fieldName: String) throws -> URL {
        guard let parsed = URL(string: raw),
              let scheme = parsed.scheme?.lowercased(),
              let host = parsed.host?.lowercased(),
              !host.isEmpty else {
            throw GoogleOAuthError.invalidClientSecretJSON("Invalid \(fieldName) value.")
        }
        let isLoopback = host == "127.0.0.1" || host == "localhost" || host == "::1" || host == "[::1]"
        guard scheme == "https" || (scheme == "http" && isLoopback) else {
            throw GoogleOAuthError.invalidClientSecretJSON("\(fieldName) must use HTTPS.")
        }
        return parsed
    }

    // MARK: - GoogleOAuthClientProtocol

    public func signIn(
        config: GoogleOAuthClientConfig,
        timeoutSeconds: TimeInterval = 180
    ) async throws -> (tokens: OAuthTokens, userInfo: GoogleUserInfo) {
        log(.info, "Starting OAuth loopback sign-in", metadata: ["client": config.redactedSummary])

        let codeVerifier = Self.base64URLEncode(try Self.generateRandomBytes(count: 32))
        let codeChallenge = Self.generateCodeChallenge(for: codeVerifier)
        let expectedState = Self.base64URLEncode(try Self.generateRandomBytes(count: 32))

        let (code, redirectURI) = try await waitForAuthorizationCode(
            config: config,
            codeChallenge: codeChallenge,
            expectedState: expectedState,
            timeoutSeconds: timeoutSeconds
        )

        log(.info, "Exchanging authorization code for tokens")
        let tokens = try await exchangeCodeForTokens(
            code: code,
            codeVerifier: codeVerifier,
            redirectURI: redirectURI,
            config: config
        )

        log(.info, "Fetching Google account profile")
        let userInfo = try await fetchUserInfo(accessToken: tokens.accessToken)
        log(.info, "OAuth sign-in completed")
        return (tokens, userInfo)
    }

    public func cancelSignIn() async {
        let session = sessionLock.withLock { () -> LoopbackSignInSession? in
            let current = sessionBox.current
            sessionBox.current = nil
            return current
        }
        if let session {
            log(.info, "Cancelling OAuth sign-in")
            session.finish(with: .failure(.cancelled))
        }
    }

    public func refreshTokens(
        existingTokens: OAuthTokens,
        config: GoogleOAuthClientConfig
    ) async throws -> OAuthTokens {
        log(.info, "Refreshing OAuth access token", metadata: ["client": config.redactedSummary])

        let params: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": existingTokens.refreshToken,
            "client_id": config.clientID,
            "client_secret": config.clientSecret
        ]

        let (data, httpResponse) = try await postForm(url: config.tokenURI, parameters: params)
        let status = httpResponse.statusCode

        guard (200..<300).contains(status) else {
            let errorDetails = Self.extractErrorDetails(from: data)
            var metadata: [String: String] = [:]
            if let errorCode = errorDetails.code {
                metadata["error"] = errorCode
            }
            log(.error, "OAuth token refresh failed", httpStatus: status, metadata: metadata)
            if status == 400 && errorDetails.code == "invalid_grant" {
                log(.warning, "OAuth refresh token revoked or expired", httpStatus: status, metadata: ["error": "invalid_grant"])
                throw GoogleOAuthError.invalidGrant
            }
            throw GoogleOAuthError.tokenRequestFailed(statusCode: status, errorCode: errorDetails.code)
        }

        let tokenResponse: TokenResponse
        do {
            tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            log(.error, "Failed to decode token refresh response", httpStatus: status)
            throw GoogleOAuthError.invalidResponse
        }

        guard !tokenResponse.accessToken.isEmpty else {
            throw GoogleOAuthError.invalidResponse
        }

        let refreshedToken: String
        if let rotated = tokenResponse.refreshToken,
           !rotated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            refreshedToken = rotated
        } else {
            refreshedToken = existingTokens.refreshToken
        }
        let scopes = tokenResponse.scope.map {
            $0.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        } ?? existingTokens.scopes
        let maxExpiresInSeconds = 10 * 365 * 86_400
        let effectiveExpiresIn = tokenResponse.expiresIn.map { min(max(0, $0), maxExpiresInSeconds) } ?? 3600
        let expiresAt = Date().addingTimeInterval(TimeInterval(effectiveExpiresIn))

        log(.info, "OAuth access token refreshed", httpStatus: status)
        return OAuthTokens(
            accessToken: tokenResponse.accessToken,
            refreshToken: refreshedToken,
            expiresAt: expiresAt,
            scopes: scopes.isEmpty ? existingTokens.scopes : scopes,
            clientConfig: config
        )
    }

    public func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo {
        var request = URLRequest(url: GoogleOAuthClientConfig.defaultUserInfoURI)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleOAuthError.invalidResponse
        }

        let status = httpResponse.statusCode
        guard (200..<300).contains(status) else {
            log(.error, "Failed to fetch Google userinfo", httpStatus: status)
            throw GoogleOAuthError.userInfoFailed(statusCode: status)
        }

        do {
            return try JSONDecoder().decode(GoogleUserInfo.self, from: data)
        } catch {
            log(.error, "Failed to decode Google userinfo response", httpStatus: status)
            throw GoogleOAuthError.invalidResponse
        }
    }

    public func revokeToken(_ token: String) async {
        guard !token.isEmpty else { return }
        do {
            let (_, response) = try await postForm(
                url: GoogleOAuthClientConfig.defaultRevokeURI,
                parameters: ["token": token]
            )
            log(.info, "OAuth token revocation attempted", httpStatus: response.statusCode)
        } catch {
            log(.warning, "OAuth token revocation request ignored due to transport error")
        }
    }

    // MARK: - Loopback Listener

    private func waitForAuthorizationCode(
        config: GoogleOAuthClientConfig,
        codeChallenge: String,
        expectedState: String,
        timeoutSeconds: TimeInterval
    ) async throws -> (code: String, redirectURI: String) {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)

        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            throw GoogleOAuthError.listenerFailed(error.localizedDescription)
        }

        let signInSession = LoopbackSignInSession(listener: listener)

        let previousSession = sessionLock.withLock { () -> LoopbackSignInSession? in
            let previous = sessionBox.current
            sessionBox.current = signInSession
            return previous
        }
        previousSession?.finish(with: .failure(.cancelled))

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                signInSession.start(
                    queue: listenerQueue,
                    timeoutSeconds: timeoutSeconds,
                    expectedState: expectedState,
                    config: config,
                    codeChallenge: codeChallenge,
                    continuation: continuation,
                    openURLHandler: openURLHandler,
                    activateAppHandler: activateAppHandler,
                    logSink: logSink,
                    onCleanup: { [weak self] finishedSession in
                        guard let self else { return }
                        self.sessionLock.withLock {
                            if self.sessionBox.current === finishedSession {
                                self.sessionBox.current = nil
                            }
                        }
                    }
                )
            }
        } onCancel: {
            signInSession.finish(with: .failure(.cancelled))
        }
    }

    // MARK: - Token Exchange Helpers

    private func exchangeCodeForTokens(
        code: String,
        codeVerifier: String,
        redirectURI: String,
        config: GoogleOAuthClientConfig
    ) async throws -> OAuthTokens {
        let params: [String: String] = [
            "code": code,
            "code_verifier": codeVerifier,
            "client_id": config.clientID,
            "client_secret": config.clientSecret,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code"
        ]

        let (data, httpResponse) = try await postForm(url: config.tokenURI, parameters: params)
        let status = httpResponse.statusCode

        guard (200..<300).contains(status) else {
            let errorDetails = Self.extractErrorDetails(from: data)
            var metadata: [String: String] = [:]
            if let errorCode = errorDetails.code {
                metadata["error"] = errorCode
            }
            log(.error, "OAuth token exchange failed", httpStatus: status, metadata: metadata)
            throw GoogleOAuthError.tokenRequestFailed(statusCode: status, errorCode: errorDetails.code)
        }

        let tokenResponse: TokenResponse
        do {
            tokenResponse = try JSONDecoder().decode(TokenResponse.self, from: data)
        } catch {
            log(.error, "Failed to decode token exchange response", httpStatus: status)
            throw GoogleOAuthError.invalidResponse
        }

        guard let refreshToken = tokenResponse.refreshToken, !refreshToken.isEmpty else {
            log(.warning, "OAuth token exchange omitted refresh_token", httpStatus: status)
            throw GoogleOAuthError.missingRefreshToken
        }

        guard !tokenResponse.accessToken.isEmpty else {
            throw GoogleOAuthError.invalidResponse
        }

        let scopes = tokenResponse.scope.map {
            $0.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        } ?? GoogleOAuthClientConfig.defaultScopes
        let maxExpiresInSeconds = 10 * 365 * 86_400
        let effectiveExpiresIn = tokenResponse.expiresIn.map { min(max(0, $0), maxExpiresInSeconds) } ?? 3600

        log(.info, "OAuth token exchange succeeded", httpStatus: status)
        return OAuthTokens(
            accessToken: tokenResponse.accessToken,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(effectiveExpiresIn)),
            scopes: scopes.isEmpty ? GoogleOAuthClientConfig.defaultScopes : scopes,
            clientConfig: config
        )
    }

    private func postForm(url: URL, parameters: [String: String]) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(Self.encodeFormBody(parameters).utf8)

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleOAuthError.invalidResponse
        }
        return (data, httpResponse)
    }

    private static func encodeFormBody(_ parameters: [String: String]) -> String {
        parameters
            .keys
            .sorted()
            .map { key in
                let value = parameters[key] ?? ""
                return "\(formPercentEncode(key))=\(formPercentEncode(value))"
            }
            .joined(separator: "&")
    }

    private static func formPercentEncode(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }

    private static func generateRandomBytes(count: Int) throws -> Data {
        guard count > 0 else {
            throw GoogleOAuthError.listenerFailed("Random byte count must be positive.")
        }
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw GoogleOAuthError.listenerFailed("SecRandomCopyBytes failed with status \(status).")
        }
        return Data(bytes)
    }

    private static func generateRandomBytesFallback(count: Int) -> Data {
        let safeCount = max(1, count)
        if let data = try? generateRandomBytes(count: safeCount) {
            return data
        }
        var rng = SystemRandomNumberGenerator()
        let bytes = (0..<safeCount).map { _ in UInt8.random(in: .min ... .max, using: &rng) }
        return Data(bytes)
    }

    private static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let lhsBytes = Array(lhs.utf8)
        let rhsBytes = Array(rhs.utf8)
        guard lhsBytes.count == rhsBytes.count else { return false }
        var diff: UInt8 = 0
        for index in lhsBytes.indices {
            diff |= lhsBytes[index] ^ rhsBytes[index]
        }
        return diff == 0
    }

    static func extractErrorDetails(from data: Data) -> (code: String?, description: String?) {
        var rawCode: String?
        if let errorPayload = try? JSONDecoder().decode(TokenErrorResponse.self, from: data) {
            rawCode = errorPayload.error
        } else if let apiError = try? JSONDecoder().decode(GoogleAPIErrorResponse.self, from: data) {
            rawCode = apiError.error.primaryReason
        }
        let code = sanitizeErrorCode(rawCode)
        // Return only curated, secret-free guidance mapped from the known error code.
        let actionableDescription = GoogleOAuthError.actionableMessage(for: code)
        return (code, actionableDescription)
    }

    static func sanitizeErrorCode(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
        let sanitizedScalars = trimmed.unicodeScalars.prefix(64).filter { allowed.contains($0) }
        let sanitized = String(String.UnicodeScalarView(sanitizedScalars))
        return sanitized.isEmpty ? nil : sanitized
    }

    private func log(
        _ level: RedactedLogLevel,
        _ message: String,
        httpStatus: Int? = nil,
        metadata: [String: String] = [:]
    ) {
        logSink?.log(RedactedLogEntry(
            level: level,
            category: .oauth,
            message: message,
            httpStatus: httpStatus,
            metadata: metadata
        ))
    }
}

// MARK: - Internal DTOs

private struct InstalledClientWrapper: Decodable {
    let installed: InstalledClientPayload?
}

private struct InstalledClientPayload: Decodable {
    let clientID: String
    let clientSecret: String
    let authURI: String?
    let tokenURI: String?

    enum CodingKeys: String, CodingKey {
        case clientID = "client_id"
        case clientSecret = "client_secret"
        case authURI = "auth_uri"
        case tokenURI = "token_uri"
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int?
    let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case scope
    }
}

private struct TokenErrorResponse: Decodable {
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case error
        case errorDescription = "error_description"
    }
}

private final class ActiveSessionBox: @unchecked Sendable {
    var current: LoopbackSignInSession?
}

// MARK: - Loopback Session State Machine

private final class LoopbackSignInSession: @unchecked Sendable {
    private static let maxRequestBytes = 16 * 1024

    private let lock = NSLock()
    private let listener: NWListener
    private var activeConnections: [ObjectIdentifier: NWConnection] = [:]
    private var continuation: CheckedContinuation<(code: String, redirectURI: String), Error>?
    private var timeoutWorkItem: DispatchWorkItem?
    private var redirectURI: String?
    private var didOpenBrowser = false
    private var callbackHandled = false
    private var isFinished = false
    private var logSink: (any RedactedLogSink)?
    private var onCleanup: (@Sendable (LoopbackSignInSession) -> Void)?

    init(listener: NWListener) {
        self.listener = listener
    }

    func start(
        queue: DispatchQueue,
        timeoutSeconds: TimeInterval,
        expectedState: String,
        config: GoogleOAuthClientConfig,
        codeChallenge: String,
        continuation: CheckedContinuation<(code: String, redirectURI: String), Error>,
        openURLHandler: @escaping @Sendable (URL) -> Void,
        activateAppHandler: @escaping @Sendable () -> Void,
        logSink: (any RedactedLogSink)?,
        onCleanup: @escaping @Sendable (LoopbackSignInSession) -> Void
    ) {
        let earlyFailure: GoogleOAuthError? = lock.withLock {
            if isFinished {
                return .cancelled
            }
            self.continuation = continuation
            self.logSink = logSink
            self.onCleanup = onCleanup
            return nil
        }
        if let earlyFailure {
            continuation.resume(throwing: earlyFailure)
            return
        }

        let safeTimeout: TimeInterval = (timeoutSeconds.isFinite && timeoutSeconds >= 0)
            ? min(timeoutSeconds, 3600)
            : 180
        let workItem = DispatchWorkItem { [weak self] in
            self?.log(.warning, "OAuth loopback sign-in timed out")
            self?.finish(with: .failure(.timeout))
        }
        lock.withLock {
            self.timeoutWorkItem = workItem
        }
        queue.asyncAfter(deadline: .now() + safeTimeout, execute: workItem)

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.handleListenerReady(
                    config: config,
                    codeChallenge: codeChallenge,
                    expectedState: expectedState,
                    openURLHandler: openURLHandler
                )
            case let .failed(error):
                self.log(.error, "OAuth loopback listener failed")
                self.finish(with: .failure(.listenerFailed(error.localizedDescription)))
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] connection in
            self?.handleConnection(
                connection,
                queue: queue,
                expectedState: expectedState,
                activateAppHandler: activateAppHandler
            )
        }

        listener.start(queue: queue)
    }

    func finish(with result: Result<String, GoogleOAuthError>) {
        let (continuationToResume, workItem, uri, cleanup, connectionsToCancel) = lock.withLock {
            () -> (
                CheckedContinuation<(code: String, redirectURI: String), Error>?,
                DispatchWorkItem?,
                String?,
                (@Sendable (LoopbackSignInSession) -> Void)?,
                [NWConnection]
            ) in
            guard !isFinished else {
                return (nil, nil, nil, nil, [])
            }
            isFinished = true
            let cont = continuation
            continuation = nil
            let item = timeoutWorkItem
            timeoutWorkItem = nil
            let cleanupHandler = onCleanup
            onCleanup = nil
            let conns = Array(activeConnections.values)
            activeConnections.removeAll()
            return (cont, item, redirectURI, cleanupHandler, conns)
        }

        workItem?.cancel()
        for connection in connectionsToCancel {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        listener.stateUpdateHandler = nil
        listener.newConnectionHandler = nil
        listener.cancel()
        cleanup?(self)

        guard let continuationToResume else { return }
        switch result {
        case let .success(code):
            if let uri {
                continuationToResume.resume(returning: (code: code, redirectURI: uri))
            } else {
                continuationToResume.resume(throwing: GoogleOAuthError.invalidRedirectURL)
            }
        case let .failure(error):
            continuationToResume.resume(throwing: error)
        }
    }

    private func handleListenerReady(
        config: GoogleOAuthClientConfig,
        codeChallenge: String,
        expectedState: String,
        openURLHandler: @escaping @Sendable (URL) -> Void
    ) {
        let shouldOpen: Bool = lock.withLock {
            guard !isFinished, !didOpenBrowser else { return false }
            didOpenBrowser = true
            return true
        }
        guard shouldOpen else { return }

        guard let port = listener.port else {
            finish(with: .failure(.listenerFailed("Ephemeral port unavailable.")))
            return
        }

        let uri = "http://127.0.0.1:\(port.rawValue)/callback"
        lock.withLock {
            redirectURI = uri
        }

        do {
            let authURL = try GoogleOAuthClient.buildAuthorizationURL(
                config: config,
                redirectURI: uri,
                codeChallenge: codeChallenge,
                state: expectedState
            )
            log(.info, "OAuth loopback listener ready; opening system browser")
            openURLHandler(authURL)
        } catch let error as GoogleOAuthError {
            finish(with: .failure(error))
        } catch {
            finish(with: .failure(.invalidRedirectURL))
        }
    }

    private func handleConnection(
        _ connection: NWConnection,
        queue: DispatchQueue,
        expectedState: String,
        activateAppHandler: @escaping @Sendable () -> Void
    ) {
        let connID = ObjectIdentifier(connection)
        let shouldStart = lock.withLock { () -> Bool in
            guard !isFinished else { return false }
            activeConnections[connID] = connection
            return true
        }
        guard shouldStart else {
            connection.cancel()
            return
        }

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.removeConnection(connID)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receiveHTTPRequest(
            on: connection,
            buffer: Data(),
            expectedState: expectedState,
            activateAppHandler: activateAppHandler
        )
    }

    private func removeConnection(_ connID: ObjectIdentifier) {
        _ = lock.withLock {
            activeConnections.removeValue(forKey: connID)
        }
    }

    private func receiveHTTPRequest(
        on connection: NWConnection,
        buffer: Data,
        expectedState: String,
        activateAppHandler: @escaping @Sendable () -> Void
    ) {
        if buffer.count >= Self.maxRequestBytes {
            sendResponse(
                on: connection,
                statusLine: "431 Request Header Fields Too Large",
                contentType: "text/plain; charset=utf-8",
                body: "Request Header Fields Too Large"
            ) {
                connection.cancel()
            }
            return
        }
        let remaining = Self.maxRequestBytes - buffer.count
        connection.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if error != nil {
                connection.cancel()
                return
            }

            var updatedBuffer = buffer
            if let data {
                updatedBuffer.append(data)
            }

            // Browser preconnects or stale sockets may close immediately with zero bytes.
            if updatedBuffer.isEmpty && isComplete {
                connection.cancel()
                return
            }

            let hasHeaderTerminator = Self.containsHeaderTerminator(in: updatedBuffer)
            if !hasHeaderTerminator && !isComplete && updatedBuffer.count < Self.maxRequestBytes {
                self.receiveHTTPRequest(
                    on: connection,
                    buffer: updatedBuffer,
                    expectedState: expectedState,
                    activateAppHandler: activateAppHandler
                )
                return
            }

            if !hasHeaderTerminator && updatedBuffer.count >= Self.maxRequestBytes {
                self.sendResponse(
                    on: connection,
                    statusLine: "431 Request Header Fields Too Large",
                    contentType: "text/plain; charset=utf-8",
                    body: "Request Header Fields Too Large"
                ) {
                    connection.cancel()
                }
                return
            }

            let rawHTTP = String(bytes: updatedBuffer, encoding: .utf8) ?? ""
            let requestInfo = Self.requestMethodAndPath(from: rawHTTP)
            guard requestInfo?.path == "/callback" else {
                self.sendResponse(
                    on: connection,
                    statusLine: "404 Not Found",
                    contentType: "text/plain; charset=utf-8",
                    body: "Not Found"
                ) {
                    connection.cancel()
                }
                return
            }
            guard requestInfo?.method == "GET" else {
                self.sendResponse(
                    on: connection,
                    statusLine: "405 Method Not Allowed",
                    contentType: "text/plain; charset=utf-8",
                    body: "Method Not Allowed"
                ) {
                    connection.cancel()
                }
                return
            }

            let shouldProcess = self.lock.withLock { () -> Bool in
                guard !self.isFinished, !self.callbackHandled else { return false }
                self.callbackHandled = true
                return true
            }
            guard shouldProcess else {
                connection.cancel()
                return
            }

            let result = GoogleOAuthClient.parseCallbackRequestLine(rawHTTP, expectedState: expectedState)
            switch result {
            case .success:
                self.log(.info, "OAuth authorization callback received", httpStatus: 200)
                let html = Self.htmlPage(
                    title: "Signed in to Takt",
                    message: "Signed in to Takt. You may close this tab."
                )
                self.sendResponse(
                    on: connection,
                    statusLine: "200 OK",
                    contentType: "text/html; charset=utf-8",
                    body: html
                ) {
                    connection.cancel()
                    activateAppHandler()
                    self.finish(with: result)
                }
            case let .failure(oauthError):
                self.log(.warning, "OAuth authorization callback rejected", httpStatus: 400)
                let message: String
                switch oauthError {
                case .accessDenied:
                    message = "Sign-in was cancelled. You may close this tab."
                case .stateMismatch:
                    message = "Sign-in verification failed. Please retry from Takt."
                default:
                    message = "Sign-in could not be completed. You may close this tab."
                }
                let html = Self.htmlPage(title: "Takt Sign-In", message: message)
                self.sendResponse(
                    on: connection,
                    statusLine: "400 Bad Request",
                    contentType: "text/html; charset=utf-8",
                    body: html
                ) {
                    connection.cancel()
                    activateAppHandler()
                    self.finish(with: result)
                }
            }
        }
    }

    private func sendResponse(
        on connection: NWConnection,
        statusLine: String,
        contentType: String,
        body: String,
        completion: @escaping @Sendable () -> Void
    ) {
        let bodyData = Data(body.utf8)
        let header = [
            "HTTP/1.1 \(statusLine)",
            "Content-Type: \(contentType)",
            "Content-Length: \(bodyData.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var payload = Data(header.utf8)
        payload.append(bodyData)

        connection.send(content: payload, completion: .contentProcessed { _ in
            completion()
        })
    }

    private static func containsHeaderTerminator(in data: Data) -> Bool {
        let crlfTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
        let lfTerminator = Data([0x0A, 0x0A])
        return data.range(of: crlfTerminator) != nil || data.range(of: lfTerminator) != nil
    }

    private static func requestMethodAndPath(from rawHTTP: String) -> (method: String, path: String)? {
        guard let firstLine = rawHTTP.split(whereSeparator: { $0 == "\r" || $0 == "\n" }).first else {
            return nil
        }
        let parts = firstLine.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2 else {
            return nil
        }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        guard let path = GoogleOAuthClient.parseCallbackComponents(fromRequestLine: target)?.path else {
            return nil
        }
        return (method, path)
    }

    private static func htmlPage(title: String, message: String) -> String {
        """
        <!doctype html>
        <html lang="en">
        <head><meta charset="utf-8"><title>\(title)</title></head>
        <body style="font-family: -apple-system, BlinkMacSystemFont, sans-serif; padding: 3rem; text-align: center;">
        <p>\(message)</p>
        </body>
        </html>
        """
    }

    private func log(_ level: RedactedLogLevel, _ message: String, httpStatus: Int? = nil) {
        let sink = lock.withLock { logSink }
        sink?.log(RedactedLogEntry(
            level: level,
            category: .oauth,
            message: message,
            httpStatus: httpStatus
        ))
    }
}
