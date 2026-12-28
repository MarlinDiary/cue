import Foundation
import Security

/// The user's own OpenAI API key, typed into Settings and kept in their iCloud Keychain, so that typed on one of their
/// devices, the others have it too (user, 2026-11-20, of the Mac: "怎么key没有icloud同步到mini"). It is only ever sent
/// to OpenAI. Drawing pictures uses it today; other AI features can use the same key later.
///
/// The app was app.cue.Cue until its identifier had to change for iCloud (2026-10-08: that one belongs to another
/// developer); it shares the old app's keychain group (`keychain-access-groups` in Cue.entitlements), so a key saved
/// there is found here without being typed again.
nonisolated enum APIKeyStore {
    private static let service = "app.cue.openai"

    /// The key wherever it is: in iCloud Keychain, or on this device alone, where it was kept before it was synced.
    private static var query: [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: service,
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
        ]
        #if os(macOS)
        // The Mac's keychain that iCloud Keychain belongs to, as the phone's does.
        query[kSecUseDataProtectionKeychain] = true
        #endif
        return query
    }

    static var hasOpenAIKey: Bool { openAIKey != nil }

    static var openAIKey: String? {
        var lookup = query
        lookup[kSecReturnData] = true
        lookup[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else { return nil }
        return key
    }

    /// Saves the key to iCloud Keychain, or removes it, from every device, when it is empty.
    static func setOpenAIKey(_ key: String) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query as CFDictionary)
        guard !key.isEmpty else { return }
        add(key)
    }

    /// A key kept on this device alone, as keys were until 2026-11-20, goes up to iCloud Keychain for the user's
    /// other devices; the device's own copy is let go only once iCloud's is saved. If iCloud Keychain already has one,
    /// typed on another device, that one is the key from now on.
    static func moveToICloudKeychain() {
        var deviceOnly = query
        deviceOnly[kSecAttrSynchronizable] = false
        var lookup = deviceOnly
        lookup[kSecReturnData] = true
        lookup[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &result) == errSecSuccess, let data = result as? Data,
              let key = String(data: data, encoding: .utf8) else { return }
        var synced = query
        synced[kSecAttrSynchronizable] = true
        if SecItemCopyMatching(synced as CFDictionary, nil) != errSecSuccess, !key.isEmpty {
            guard add(key) == errSecSuccess, SecItemCopyMatching(synced as CFDictionary, nil) == errSecSuccess else {
                return
            }
        }
        SecItemDelete(deviceOnly as CFDictionary)
    }

    @discardableResult
    private static func add(_ key: String) -> OSStatus {
        var item = query
        item[kSecAttrSynchronizable] = true
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        item[kSecValueData] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil)
    }
}

/// What can go wrong when asking OpenAI, with the user's key or through Cue's server.
nonisolated enum OpenAIError: LocalizedError {
    case missingKey
    case server(String)
    /// The service is busy or down for a moment: worth asking again shortly (`Error.isPassing`).
    case busy(String)

    var errorDescription: String? {
        switch self {
        case .missingKey: "Add an OpenAI API key in Settings."
        case .server(let message), .busy(let message): message
        }
    }

    /// What a reply that isn't an answer comes to: its status, what it says under "error", and what to say when it says
    /// nothing.
    static func refusal(_ status: Int, _ error: [String: Any]?, or silent: String) -> OpenAIError {
        let message = error?["message"] as? String ?? silent
        let code = error?["code"] as? String
        return status >= 500 || code == "rate_limit_exceeded" || code == "server_error" ? .busy(message) : .server(message)
    }
}
