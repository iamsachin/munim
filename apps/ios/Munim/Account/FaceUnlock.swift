import Foundation
import LocalAuthentication
import Security

/// Unlocking with Face ID, on a Munim whose sessions lock (owner's request, approved 2026-12-25).
/// The server only opens a locked session for the passphrase, so the one last typed and accepted
/// is kept in this iPhone's keychain: never copied off it, given back only after Face ID says it
/// is the owner, and lost by itself if the faces enrolled change. It goes when the owner signs
/// out or names another server, and when the server no longer takes it.
enum FaceUnlock {
    private static var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "munim.unlock", kSecAttrAccount: "passphrase"]
    }

    /// "Face ID", or "Touch ID" on an iPhone with a button. Nil if this iPhone has neither set up.
    static var name: String? {
        let asked = LAContext()
        guard asked.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        return asked.biometryType == .touchID ? "Touch ID" : "Face ID"
    }

    /// Whether a passphrase is kept, asked without asking the owner anything.
    static var kept: Bool {
        let silent = LAContext()
        silent.interactionNotAllowed = true
        let status = SecItemCopyMatching(item.merging([kSecUseAuthenticationContext: silent]) { $1 } as CFDictionary, nil)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    /// Keeps the passphrase the server has just accepted, in place of the one before.
    static func keep(_ passphrase: String) {
        clear()
        guard name != nil,
              let owner = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .biometryCurrentSet, nil)
        else { return }
        SecItemAdd(item.merging([kSecValueData: Data(passphrase.utf8), kSecAttrAccessControl: owner]) { $1 } as CFDictionary, nil)
    }

    /// The passphrase, once the owner has been recognised. Nil if they were not, or cancelled.
    static func read() async -> String? {
        let asked = LAContext()
        asked.localizedFallbackTitle = ""
        guard (try? await asked.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock Munim")) == true else { return nil }
        var found: CFTypeRef?
        let wanted = item.merging([kSecReturnData: true, kSecUseAuthenticationContext: asked]) { $1 }
        guard SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear() {
        SecItemDelete(item as CFDictionary)
    }
}
