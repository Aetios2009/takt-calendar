import Foundation
import Security

public enum KeychainError: LocalizedError, Sendable, Equatable {
    case unhandledError(status: OSStatus)
    case unexpectedData
    case invalidAccountID

    public var errorDescription: String? {
        switch self {
        case let .unhandledError(status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))."
        case .unexpectedData:
            return "Keychain returned unexpected token data."
        case .invalidAccountID:
            return "Keychain account identifier could not be parsed."
        }
    }
}

public final class KeychainStore: KeychainStoreProtocol, Sendable {
    public static let defaultService = "com.aetios2009.takt.oauth"

    private let service: String

    public init(service: String = KeychainStore.defaultService) {
        self.service = service
    }

    public func saveTokens(_ tokens: OAuthTokens, for accountID: UUID) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(tokens)

        let query = baseQuery(for: accountID)
        var addQuery = query
        addQuery[kSecValueData as String] = data

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return
        }

        guard addStatus == errSecDuplicateItem else {
            throw KeychainError.unhandledError(status: addStatus)
        }

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        guard updateStatus == errSecSuccess else {
            throw KeychainError.unhandledError(status: updateStatus)
        }
    }

    public func loadTokens(for accountID: UUID) throws -> OAuthTokens? {
        var query = baseQuery(for: accountID)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledError(status: status)
        }
        guard let data = result as? Data else {
            throw KeychainError.unexpectedData
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(OAuthTokens.self, from: data)
    }

    public func deleteTokens(for accountID: UUID) throws {
        let query = baseQuery(for: accountID)
        let status = SecItemDelete(query as CFDictionary)

        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainError.unhandledError(status: status)
    }

    public func listAccountIDs() throws -> [UUID] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: kCFBooleanTrue as Any
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess else {
            throw KeychainError.unhandledError(status: status)
        }
        guard let items = result as? [[String: Any]] else {
            throw KeychainError.unexpectedData
        }

        return items.compactMap { item in
            guard let accountString = item[kSecAttrAccount as String] as? String else {
                return nil
            }
            return UUID(uuidString: accountString)
        }
    }

    private func baseQuery(for accountID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString
        ]
    }
}

public final class InMemoryKeychainStore: KeychainStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: OAuthTokens] = [:]

    public init(initialTokens: [UUID: OAuthTokens] = [:]) {
        self.storage = initialTokens
    }

    public func saveTokens(_ tokens: OAuthTokens, for accountID: UUID) throws {
        lock.withLock {
            storage[accountID] = tokens
        }
    }

    public func loadTokens(for accountID: UUID) throws -> OAuthTokens? {
        lock.withLock {
            storage[accountID]
        }
    }

    public func deleteTokens(for accountID: UUID) throws {
        _ = lock.withLock {
            storage.removeValue(forKey: accountID)
        }
    }

    public func listAccountIDs() throws -> [UUID] {
        lock.withLock {
            storage.keys.sorted { $0.uuidString < $1.uuidString }
        }
    }
}
