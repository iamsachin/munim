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
        guard let kept = read() else { return nil }
        put(kept) { _ in true }
        return kept.server
    }

    /// Puts back what the app itself has lost of its sign-in at this Munim. iOS writes a cookie
    /// to disk a little after it is set, so an app killed within a moment of signing in came up
    /// signed out (found 2026-12-06); what is kept here is written at once. Only what is
    /// missing is put back, and only for the Munim it was kept for.
    static func restore(for server: URL) {
        guard let kept = read(), kept.server == server else { return }
        let held = Set((HTTPCookieStorage.shared.cookies(for: server) ?? []).map(\.name))
        put(kept) { !held.contains($0) }
    }

    /// Puts back the whole of the sign-in that was kept, over what the app holds, and says whether
    /// that was another. For when the server does not know the one it holds: signed in anew and
    /// killed within a moment, an app came up with the cookie of the session before (found
    /// 2026-12-27).
    static func replace(for server: URL) -> Bool {
        guard let kept = read(), kept.server == server else { return false }
        let held = Dictionary((HTTPCookieStorage.shared.cookies(for: server) ?? []).map { ($0.name, $0.value) }) { $1 }
        guard kept.cookies.contains(where: { held[$0.key] != $0.value }) else { return false }
        put(kept) { _ in true }
        return true
    }

    private static func put(_ kept: Kept, which wanted: (String) -> Bool) {
        guard let host = kept.server.host() else { return }
        for (name, value) in kept.cookies where wanted(name) {
            var cookie: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: host, .path: "/"]
            if kept.server.scheme == "https" { cookie[.secure] = "TRUE" }
            if let made = HTTPCookie(properties: cookie) { HTTPCookieStorage.shared.setCookie(made) }
        }
    }
}
