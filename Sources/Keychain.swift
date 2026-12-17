import Foundation
import Security

// One opt-in, device-local item. Environment and file keys are never copied automatically.
enum GlideKey {
    private static let item: [String: String] = [
        kSecClass as String: kSecClassGenericPassword as String,
        kSecAttrService as String: "local.glide.pilot.openai",
        kSecAttrAccount as String: "OpenAI API key",
    ]
    private static let preference = "usesGlideKeychain"

    static func load() -> String? {
        guard UserDefaults.standard.bool(forKey: preference) else { return nil }
        var query: [String: Any] = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ key: String) throws {
        guard OpenAI.validKey(key) else { throw GlideError("Check the key and remove any spaces.") }
        let data = Data(key.utf8)
        var record: [String: Any] = item
        record[kSecValueData as String] = data
        record[kSecAttrLabel as String] = "Glide · OpenAI API key"
        var status = SecItemAdd(record as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw GlideError("Couldn’t save to Keychain. You can use this key once.") }
        UserDefaults.standard.set(true, forKey: preference)
    }

    static func forget() throws {
        let status = SecItemDelete(item as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw GlideError("Couldn’t remove Glide’s saved key from Keychain.")
        }
        UserDefaults.standard.removeObject(forKey: preference)
    }
}
