import Foundation
import Security

/// What "Save to Munim" in another app's share sheet needs, to save a page as the owner: which
/// Munim, and the sign-in the app holds there. A share extension is a separate program that
/// cannot see the app's cookies, so the app leaves them here, in the keychain, in a group that
/// only the app and its extension can read (their shared `keychain-access-groups` entitlement).
/// They never leave the phone, and go when the owner signs out or names another server.
enum Handoff {
    struct Kept: Codable, Equatable {
        var server: URL
        /// The server's cookies by name: the session, and the token Django asks for with a change.
        var cookies: [String: String]
    }

    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "munim.handoff", kSecAttrAccount: "session"]
    }

    /// Keeps the sign-in for the extension, in place of whatever was kept before.
    static func keep(_ kept: Kept) {
        guard let data = try? JSONEncoder().encode(kept) else { return }
        clear()
        // Readable once the phone has been unlocked since it started, and never copied off it.
        let whole = item.merging([kSecValueData: data, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        SecItemAdd(whole as CFDictionary, nil)
    }

    static func read() -> Kept? {
        var found: CFTypeRef?
        let wanted = item.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Kept.self, from: data)
    }

    static func clear() {
        SecItemDelete(item as CFDictionary)
    }

    /// Puts the sign-in that was kept where this program's calls find it, and says which Munim.
    static func take() -> URL? {
        guard let kept = read(), let host = kept.server.host() else { return nil }
        for (name, value) in kept.cookies {
            var cookie: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: host, .path: "/"]
            if kept.server.scheme == "https" { cookie[.secure] = "TRUE" }
            if let made = HTTPCookie(properties: cookie) { HTTPCookieStorage.shared.setCookie(made) }
        }
        return kept.server
    }
}
