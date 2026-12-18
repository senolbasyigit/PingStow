import CryptoKit
import Foundation
import Security

/// Master key kept in the Keychain, readable after the first unlock so that
/// automations can save while the phone is locked. It never leaves the device.
public struct KeychainMasterKeyStore: MasterKeyStore {
    let service: String
    let account: String

    public init(service: String = "com.persistsoft.pingstow", account: String = "pingstow.archive.1") {
        self.service = service
        self.account = account
    }

    private var base: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    public func masterKey() throws -> SymmetricKey {
        var query = base
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecSuccess, let data = found as? Data, data.count == 32 { return SymmetricKey(data: data) }
        guard status == errSecItemNotFound else { throw ArchiveError.keychain(status) }
        let key = SymmetricKey(size: .bits256)
        var add = base
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        if added == errSecDuplicateItem { return try masterKey() }
        guard added == errSecSuccess else { throw ArchiveError.keychain(added) }
        return key
    }
}

/// Fixed key for tests and previews. Never use it for real data.
public struct EphemeralMasterKeyStore: MasterKeyStore {
    let key: SymmetricKey
    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) { self.key = key }
    public func masterKey() throws -> SymmetricKey { key }
}
