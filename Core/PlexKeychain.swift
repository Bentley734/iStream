import Foundation
import Security

protocol PlexCredentialStore: AnyObject {
    func contains(_ account: String) throws -> Bool
    func value(for account: String) throws -> String?
    func setValue(_ value: String, for account: String) throws
    func removeValue(for account: String) throws
    func removeValues(withPrefix prefix: String) throws
}

extension PlexCredentialStore {
    func contains(_ account: String) throws -> Bool { try value(for: account) != nil }
}

final class PlexKeychainStore: PlexCredentialStore {
    private let service = "net.bentley734.istream.plex"

    func contains(_ account: String) throws -> Bool {
        var query = baseQuery(account: account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        let status = SecItemCopyMatching(query as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        guard status == errSecSuccess else { throw PlexFailure("Keychain could not check the Plex account.") }
        return true
    }

    func value(for account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw PlexFailure("The Plex credential could not be read from Keychain.")
        }
        return value
    }

    func setValue(_ value: String, for account: String) throws {
        guard let data = value.data(using: .utf8) else {
            throw PlexFailure("The Plex credential is invalid.")
        }
        let query = baseQuery(account: account)
        let attributes = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw PlexFailure("The Plex credential could not be updated in Keychain.")
        }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
            throw PlexFailure("The Plex credential could not be saved in Keychain.")
        }
    }

    func removeValue(for account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PlexFailure("The Plex credential could not be removed from Keychain.")
        }
    }

    func removeValues(withPrefix prefix: String) throws {
        var query = baseQuery(account: nil)
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess else {
            throw PlexFailure("The Plex credentials could not be listed in Keychain.")
        }
        for attributes in result as? [[String: Any]] ?? [] {
            guard let account = attributes[kSecAttrAccount as String] as? String,
                  account.hasPrefix(prefix) else { continue }
            try removeValue(for: account)
        }
    }

    private func baseQuery(account: String?) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        if let account = account { query[kSecAttrAccount as String] = account }
        return query
    }
}

private struct PlexConnectionRecord: Equatable {
    let url: URL
    let local: Bool
    let relay: Bool

    var rank: Int {
        if relay { return 2 }
        return local ? 0 : 1
    }
}
