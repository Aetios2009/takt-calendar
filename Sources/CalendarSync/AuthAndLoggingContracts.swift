import CalendarCore
import CryptoKit
import Foundation

// MARK: - OAuth Configuration & Tokens

/// Credentials for a Google OAuth 2.0 "Desktop app" client.
/// Never log or print `clientID` or `clientSecret` to console, files, or UI.
public struct GoogleOAuthClientConfig: Codable, Sendable, Equatable {
    public let clientID: String
    public let clientSecret: String
    public let authURI: URL
    public let tokenURI: URL

    public static let defaultAuthURI = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    public static let defaultTokenURI = URL(string: "https://oauth2.googleapis.com/token")!
    public static let defaultRevokeURI = URL(string: "https://oauth2.googleapis.com/revoke")!
    public static let defaultUserInfoURI = URL(string: "https://openidconnect.googleapis.com/v1/userinfo")!

    public static let defaultScopes: [String] = [
        "https://www.googleapis.com/auth/calendar.events",
        "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
        "openid",
        "https://www.googleapis.com/auth/userinfo.email",
        "https://www.googleapis.com/auth/userinfo.profile"
    ]

    public init(
        clientID: String,
        clientSecret: String,
        authURI: URL = defaultAuthURI,
        tokenURI: URL = defaultTokenURI
    ) {
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.authURI = authURI
        self.tokenURI = tokenURI
    }

    /// Standard local path for the user's BYO Desktop client JSON outside the repository.
    public static func defaultLocalSecretsURL(fileManager: FileManager = .default) -> URL {
        let appSupport = (try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )) ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)

        return appSupport
            .appendingPathComponent("Takt/secrets/client_secret.json", isDirectory: false)
    }

    public var redactedSummary: String {
        "client#\(RedactedLogEntry.shortHash(clientID))"
    }
}

/// Persisted OAuth token bundle stored per account inside macOS Keychain.
/// Never include raw token values in logs or UI output.
public struct OAuthTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date
    public var scopes: [String]
    public var clientConfig: GoogleOAuthClientConfig?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Date,
        scopes: [String] = GoogleOAuthClientConfig.defaultScopes,
        clientConfig: GoogleOAuthClientConfig? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.scopes = scopes
        self.clientConfig = clientConfig
    }

    public func isExpired(leeway: TimeInterval = 120, now: Date = Date()) -> Bool {
        let safeLeeway = leeway.isFinite ? max(0, leeway) : 0
        return now.addingTimeInterval(safeLeeway) >= expiresAt
    }
}

public struct GoogleUserInfo: Codable, Sendable, Equatable {
    public let sub: String
    public let email: String
    public let name: String?
    public let picture: URL?

    public init(sub: String, email: String, name: String? = nil, picture: URL? = nil) {
        self.sub = sub
        self.email = email
        self.name = name
        self.picture = picture
    }
}

public enum GoogleOAuthError: LocalizedError, Sendable, Equatable {
    case missingClientConfig
    case invalidClientSecretJSON(String)
    case invalidRedirectURL
    case listenerFailed(String)
    case timeout
    case cancelled
    case stateMismatch
    case accessDenied
    case missingAuthorizationCode
    case tokenRequestFailed(statusCode: Int, errorCode: String?)
    case invalidGrant
    case missingRefreshToken
    case userInfoFailed(statusCode: Int)
    case invalidResponse

    public static func actionableMessage(for errorCode: String?) -> String? {
        guard let normalized = errorCode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return nil
        }
        switch normalized {
        case "invalid_client":
            return "Invalid OAuth client ID or secret. Verify client_secret.json matches a Desktop app client in Google Cloud Console."
        case "redirect_uri_mismatch":
            return "Loopback redirect URI mismatch. Ensure the OAuth client type is 'Desktop app' in Google Cloud Console."
        case "access_denied":
            return "Google sign-in access was denied. Approve the requested permissions to connect."
        case "invalid_grant":
            return "Google session expired or was revoked. Please reconnect your account."
        case "unauthorized_client":
            return "This OAuth client is not authorized for the requested grant type. Check Google Cloud OAuth client settings."
        case "org_internal":
            return "This OAuth app is restricted to users inside its Google Workspace organization."
        case "invalid_scope":
            return "One or more requested Google Calendar scopes are invalid or unavailable."
        case "invalid_request":
            return "Google rejected the OAuth request as malformed. Verify your client configuration and retry."
        case "unsupported_grant_type":
            return "Google rejected the OAuth grant type. Verify your OAuth client configuration."
        case "admin_policy_enforced":
            return "Your Google Workspace administrator blocked access to this OAuth application."
        case "expired_token":
            return "The OAuth authorization code or token expired. Please try signing in again."
        case "temporarily_unavailable", "server_error":
            return "Google OAuth is temporarily unavailable. Please retry shortly."
        case "slow_down":
            return "Google OAuth rate limit reached. Please wait a moment and retry."
        default:
            return nil
        }
    }

    public var errorDescription: String? {
        switch self {
        case .missingClientConfig:
            return "Missing Google OAuth Desktop client configuration."
        case let .invalidClientSecretJSON(reason):
            return "Invalid client_secret.json: \(reason)"
        case .invalidRedirectURL:
            return "Failed to construct loopback redirect URL."
        case let .listenerFailed(reason):
            return "OAuth loopback listener failed: \(reason)"
        case .timeout:
            return "Google sign-in timed out after 180 seconds."
        case .cancelled:
            return "Google sign-in was cancelled."
        case .stateMismatch:
            return "OAuth state verification failed."
        case .accessDenied:
            return "Google sign-in access was denied."
        case .missingAuthorizationCode:
            return "Authorization callback did not include an authorization code."
        case let .tokenRequestFailed(statusCode, errorCode):
            if let errorCode {
                if let guidance = Self.actionableMessage(for: errorCode) {
                    return "OAuth error (HTTP \(statusCode): \(errorCode)). \(guidance)"
                }
                return "OAuth token request failed (HTTP \(statusCode): \(errorCode))."
            }
            return "OAuth token request failed (HTTP \(statusCode))."
        case .invalidGrant:
            return "Google session expired or was revoked (invalid_grant). Please reconnect."
        case .missingRefreshToken:
            return "Google did not return a refresh token. Ensure consent prompt is enabled."
        case let .userInfoFailed(statusCode):
            return "Failed to fetch Google account profile (HTTP \(statusCode))."
        case .invalidResponse:
            return "Received an invalid response from Google OAuth endpoint."
        }
    }
}

// MARK: - Auth & Storage Protocols

public protocol KeychainStoreProtocol: Sendable {
    func saveTokens(_ tokens: OAuthTokens, for accountID: UUID) throws
    func loadTokens(for accountID: UUID) throws -> OAuthTokens?
    func deleteTokens(for accountID: UUID) throws
    func listAccountIDs() throws -> [UUID]
}

public protocol GoogleOAuthClientProtocol: Sendable {
    func signIn(
        config: GoogleOAuthClientConfig,
        timeoutSeconds: TimeInterval
    ) async throws -> (tokens: OAuthTokens, userInfo: GoogleUserInfo)
    func cancelSignIn() async
    func refreshTokens(
        existingTokens: OAuthTokens,
        config: GoogleOAuthClientConfig
    ) async throws -> OAuthTokens
    func fetchUserInfo(accessToken: String) async throws -> GoogleUserInfo
    func revokeToken(_ token: String) async
}

// MARK: - Network Monitoring

public struct NetworkPathState: Sendable, Equatable {
    public let isSatisfied: Bool
    public let isConstrained: Bool
    public let isExpensive: Bool

    public init(isSatisfied: Bool, isConstrained: Bool = false, isExpensive: Bool = false) {
        self.isSatisfied = isSatisfied
        self.isConstrained = isConstrained
        self.isExpensive = isExpensive
    }

    public static let offline = NetworkPathState(isSatisfied: false)
    public static let online = NetworkPathState(isSatisfied: true)
}

public protocol NetworkPathMonitoring: Sendable {
    var currentState: NetworkPathState { get }
    func stateUpdates() -> AsyncStream<NetworkPathState>
}

// MARK: - Redacted Diagnostics

public enum RedactedLogLevel: String, Sendable, Codable, CaseIterable {
    case debug
    case info
    case warning
    case error
}

public enum RedactedLogCategory: String, Sendable, Codable, CaseIterable {
    case lifecycle
    case oauth
    case sync
    case storage
    case network
    case mutation
    case conflict
}

/// Safe-by-construction diagnostic log record.
/// Never place tokens, client secrets, emails, titles, notes, or locations into `message` or `metadata`.
public struct RedactedLogEntry: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let level: RedactedLogLevel
    public let category: RedactedLogCategory
    public let message: String
    public let accountTag: String?
    public let httpStatus: Int?
    public let metadata: [String: String]

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        level: RedactedLogLevel = .info,
        category: RedactedLogCategory,
        message: String,
        accountTag: String? = nil,
        httpStatus: Int? = nil,
        metadata: [String: String] = [:]
    ) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.category = category
        self.message = message
        self.accountTag = accountTag
        self.httpStatus = httpStatus
        self.metadata = metadata
    }

    public static func shortHash(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.prefix(3).map { String(format: "%02x", $0) }.joined()
    }

    public static func accountTag(_ id: UUID) -> String {
        "acct#\(shortHash(id.uuidString))"
    }

    public static func calendarTag(_ id: UUID) -> String {
        "cal#\(shortHash(id.uuidString))"
    }

    public static func eventTag(_ id: UUID) -> String {
        "evt#\(shortHash(id.uuidString))"
    }

    public var formattedLine: String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var parts: [String] = [
            formatter.string(from: timestamp),
            "[\(level.rawValue.uppercased())]",
            "[\(category.rawValue)]"
        ]
        if let accountTag {
            parts.append(accountTag)
        }
        if let httpStatus {
            parts.append("HTTP=\(httpStatus)")
        }
        parts.append(message)
        if !metadata.isEmpty {
            let pairs = metadata.keys.sorted().map { "\($0)=\(metadata[$0] ?? "")" }.joined(separator: " ")
            parts.append("(\(pairs))")
        }
        return parts.joined(separator: " ")
    }
}

public protocol RedactedLogSink: Sendable {
    func log(_ entry: RedactedLogEntry)
}

// MARK: - Two-Way Sync, Recurrence & Conflict Types

public enum RecurrenceEditScope: String, Sendable, Codable, CaseIterable {
    case this
    case thisAndFollowing
    case all

    public var displayName: String {
        switch self {
        case .this: return "This event"
        case .thisAndFollowing: return "This and following"
        case .all: return "All events"
        }
    }
}

public enum GoogleSendUpdates: String, Sendable, Codable, CaseIterable {
    case none
    case all
    case externalOnly
}

public struct PendingMutationPayload: Codable, Sendable, Equatable {
    public var calendarID: UUID
    public var remoteID: String?
    public var expectedETag: String?
    public var forceOverwrite: Bool
    public var sendUpdates: GoogleSendUpdates
    public var recurrenceScope: RecurrenceEditScope
    public var splitStartDate: Date?
    public var occurrenceOriginalStart: Date?
    public var eventSnapshot: Event?
    public var attendees: [EventAttendee]?
    public var requestGoogleMeet: Bool

    public init(
        calendarID: UUID,
        remoteID: String? = nil,
        expectedETag: String? = nil,
        forceOverwrite: Bool = false,
        sendUpdates: GoogleSendUpdates = .none,
        recurrenceScope: RecurrenceEditScope = .all,
        splitStartDate: Date? = nil,
        occurrenceOriginalStart: Date? = nil,
        eventSnapshot: Event? = nil,
        attendees: [EventAttendee]? = nil,
        requestGoogleMeet: Bool = false
    ) {
        self.calendarID = calendarID
        self.remoteID = remoteID
        self.expectedETag = expectedETag
        self.forceOverwrite = forceOverwrite
        self.sendUpdates = sendUpdates
        self.recurrenceScope = recurrenceScope
        self.splitStartDate = splitStartDate
        self.occurrenceOriginalStart = occurrenceOriginalStart
        self.eventSnapshot = eventSnapshot
        self.attendees = attendees
        self.requestGoogleMeet = requestGoogleMeet
    }
}

public struct SyncConflict: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let accountID: UUID
    public let calendarID: UUID
    public let eventID: UUID
    public let remoteID: String
    public let eventTitle: String
    public let serverETag: String?
    public let localSnapshot: Event?
    public let sendUpdates: GoogleSendUpdates
    public let detectedAt: Date

    public init(
        id: UUID = UUID(),
        accountID: UUID,
        calendarID: UUID,
        eventID: UUID,
        remoteID: String,
        eventTitle: String,
        serverETag: String?,
        localSnapshot: Event?,
        sendUpdates: GoogleSendUpdates = .none,
        detectedAt: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.calendarID = calendarID
        self.eventID = eventID
        self.remoteID = remoteID
        self.eventTitle = eventTitle
        self.serverETag = serverETag
        self.localSnapshot = localSnapshot
        self.sendUpdates = sendUpdates
        self.detectedAt = detectedAt
    }
}

public struct AccountSyncState: Identifiable, Sendable, Equatable {
    public var id: UUID { accountID }
    public let accountID: UUID
    public var isSyncing: Bool
    public var needsReauth: Bool
    public var lastSuccessfulSync: Date?
    public var backoffSeconds: TimeInterval?
    public var lastErrorSummary: String?
    public var pendingMutationCount: Int

    public init(
        accountID: UUID,
        isSyncing: Bool = false,
        needsReauth: Bool = false,
        lastSuccessfulSync: Date? = nil,
        backoffSeconds: TimeInterval? = nil,
        lastErrorSummary: String? = nil,
        pendingMutationCount: Int = 0
    ) {
        self.accountID = accountID
        self.isSyncing = isSyncing
        self.needsReauth = needsReauth
        self.lastSuccessfulSync = lastSuccessfulSync
        self.backoffSeconds = backoffSeconds
        self.lastErrorSummary = lastErrorSummary
        self.pendingMutationCount = pendingMutationCount
    }
}

public struct SyncResult: Sendable, Equatable {
    public var calendarsSynced: Int
    public var eventsUpserted: Int
    public var eventsDeleted: Int
    public var fullResyncsTriggered: Int
    public var mutationsFlushed: Int
    public var conflictsDetected: [SyncConflict]
    public var needsReauth: Bool

    public init(
        calendarsSynced: Int = 0,
        eventsUpserted: Int = 0,
        eventsDeleted: Int = 0,
        fullResyncsTriggered: Int = 0,
        mutationsFlushed: Int = 0,
        conflictsDetected: [SyncConflict] = [],
        needsReauth: Bool = false
    ) {
        self.calendarsSynced = calendarsSynced
        self.eventsUpserted = eventsUpserted
        self.eventsDeleted = eventsDeleted
        self.fullResyncsTriggered = fullResyncsTriggered
        self.mutationsFlushed = mutationsFlushed
        self.conflictsDetected = conflictsDetected
        self.needsReauth = needsReauth
    }
}
