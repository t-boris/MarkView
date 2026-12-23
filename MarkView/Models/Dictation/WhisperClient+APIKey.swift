import Foundation
import Security
#if canImport(MarkViewCore)
import MarkViewCore
#endif

/// The OpenAI API key of dictation, kept in the Keychain.
extension WhisperClient {
    private nonisolated static let keychainService = "com.markview.dde.openai"
    private nonisolated static let keychainAccount = "apikey"

    /// Reads the OpenAI API key from Keychain, migrating any legacy UserDefaults entry on first access (AR-10).
    nonisolated static func loadAPIKey() -> String? {
        if let legacy = Settings.standard.stored(Setting.legacyOpenAIKey), !legacy.isEmpty {
            if saveAPIKeyToKeychain(legacy) {
                Settings.standard.remove(Setting.legacyOpenAIKey)
            }
            return legacy
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            return nil
        }
        return key
    }

    /// Saves the OpenAI API key to Keychain and removes any plaintext copy from UserDefaults only on success (AR-10, FU-09).
    nonisolated static func saveAPIKey(_ key: String) {
        if saveAPIKeyToKeychain(key) {
            Settings.standard.remove(Setting.legacyOpenAIKey)
        }
    }

    private nonisolated static func saveAPIKeyToKeychain(_ key: String) -> Bool {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        if key.isEmpty {
            let status = SecItemDelete(baseQuery as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let attributes: [String: Any] = [
            kSecValueData as String: Data(key.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        guard updateStatus == errSecItemNotFound else {
            return false
        }
        var addQuery = baseQuery
        for (k, v) in attributes {
            addQuery[k] = v
        }
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    var hasAPIKey: Bool {
        guard let key = Self.loadAPIKey() else { return false }
        return !key.isEmpty
    }

    var apiKey: String? {
        Self.loadAPIKey()
    }
}
