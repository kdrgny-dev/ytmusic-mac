import Foundation
import Security

/// The Last.fm session key, kept in the Keychain.
///
/// It grants write access to the user's account until they revoke it, so it is a
/// credential — UserDefaults would put it in a world-readable plist. The username
/// alongside it is not secret but lives here too, so connecting and disconnecting
/// is one atomic thing rather than two stores that can disagree.
struct LastfmSession: Equatable {
    let username: String
    let key: String
}

enum LastfmSessionStore {
    private static let service = "com.kdrgny.ytmusicmac.lastfm"
    private static let account = "session"

    static func load() -> LastfmSession? {
        var query: [String: Any] = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let joined = String(data: data, encoding: .utf8) else { return nil }
        // "username\nkey" — the username can't contain a newline, Last.fm
        // usernames are alphanumerics, - and _.
        let parts = joined.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty else { return nil }
        return LastfmSession(username: String(parts[0]), key: String(parts[1]))
    }

    static func save(_ session: LastfmSession) {
        let data = Data("\(session.username)\n\(session.key)".utf8)
        // Replace rather than add: SecItemAdd fails with errSecDuplicateItem if
        // a session is already stored, which is exactly the reconnect case.
        SecItemDelete(baseQuery as CFDictionary)
        var attributes: [String: Any] = baseQuery
        attributes[kSecValueData as String] = data
        // The scrobbler drains the queue at launch, before the user unlocks
        // anything, so the item has to be readable while the screen is locked.
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess {
            NSLog("[lastfm] keychain write failed: \(status)")
        }
    }

    static func clear() {
        SecItemDelete(baseQuery as CFDictionary)
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }
}
