import Foundation
import Security
import TorrentKit

enum Keychain {
    // Retain the original account so existing installations can open their first profile.
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.torrent.mac.qbittorrent",
         kSecAttrAccount as String: "connection"]
    }

    private static func check(_ status: OSStatus) throws {
        if status != errSecSuccess {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "\(status)"
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: L("Связка ключей macOS. ") + message])
        }
    }

    static func load() throws -> ServerBook {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return ServerBook() }
        try check(status)
        guard let data = item as? Data else { throw ClientError.key }
        return try ServerBook.decode(data)
    }

    static func save(_ book: ServerBook) throws {
        if book.profiles.isEmpty { try forget(); return }
        let value = try JSONEncoder().encode(book)
        let attributes: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrLabel as String: L("Bitwing — серверы qBittorrent"),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemAdd(query.merging(attributes) { _, rhs in rhs } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, attributes as CFDictionary))
        } else {
            try check(status)
        }
    }

    private static let tmdbService = "local.torrent.mac.tmdb"

    private static var tmdbQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: tmdbService,
         kSecAttrAccount as String: "read-access"]
    }

    static func tmdbToken() throws -> String? {
        var request = tmdbQuery
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { throw TMDBError.token }
        return value
    }

    static func setTMDBToken(_ token: String?) throws {
        guard let token else {
            let status = SecItemDelete(tmdbQuery as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrLabel as String: "Bitwing — TMDB",
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let status = SecItemAdd(tmdbQuery.merging(attributes) { _, rhs in rhs } as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(tmdbQuery as CFDictionary, attributes as CFDictionary))
        } else {
            try check(status)
        }
    }

    private static func forget() throws {
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
