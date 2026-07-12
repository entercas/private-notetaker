import CryptoKit
import Foundation
import Security

// Holds the AES-GCM master key for the encrypted session store. The key is
// generated once on first run and lives only in the Keychain, restricted to
// this device (kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly), so store
// files are useless without it — including in backups.
enum KeychainKeyStore {
    enum KeyStoreError: LocalizedError {
        case unexpectedStatus(OSStatus)
        case invalidKeyData

        var errorDescription: String? {
            switch self {
            case let .unexpectedStatus(status):
                return "Keychain error (\(status))."
            case .invalidKeyData:
                return "Stored encryption key is invalid."
            }
        }
    }

    private static let service = "com.rahultn.privatenotetaker"
    private static let account = "session-store-master-key"

    static func loadOrCreateKey() throws -> SymmetricKey {
        do {
            return try loadOrCreateKey(useDataProtectionKeychain: true)
        } catch KeyStoreError.unexpectedStatus(errSecMissingEntitlement) {
            #if os(macOS)
            // Ad-hoc "Sign to Run Locally" dev builds have no application
            // identifier entitlement, which the data protection keychain
            // requires. Fall back to the login keychain: it is encrypted at
            // rest and unlocked at login, an acceptable dev-build equivalent
            // of "after first unlock".
            return try loadOrCreateKey(useDataProtectionKeychain: false)
            #else
            throw KeyStoreError.unexpectedStatus(errSecMissingEntitlement)
            #endif
        }
    }

    private static func loadOrCreateKey(useDataProtectionKeychain: Bool) throws -> SymmetricKey {
        var query = baseQuery(useDataProtectionKeychain: useDataProtectionKeychain)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, data.count == SymmetricKeySize.bits256.bitCount / 8 else {
                throw KeyStoreError.invalidKeyData
            }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            break
        default:
            throw KeyStoreError.unexpectedStatus(status)
        }

        let key = SymmetricKey(size: .bits256)
        var attributes = baseQuery(useDataProtectionKeychain: useDataProtectionKeychain)
        attributes[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        if useDataProtectionKeychain {
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }

        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeyStoreError.unexpectedStatus(addStatus)
        }
        return key
    }

    private static func baseQuery(useDataProtectionKeychain: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
        if useDataProtectionKeychain {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        #endif
        return query
    }
}
