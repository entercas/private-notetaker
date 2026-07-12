import CryptoKit
import Foundation

/// AES-GCM encryption for store files, keyed from the Keychain. CryptoKit
/// only — no custom crypto.
struct SessionCrypto {
    private let key: SymmetricKey

    init() throws {
        key = try KeychainKeyStore.loadOrCreateKey()
    }

    func seal(_ plaintext: Data) throws -> Data {
        guard let combined = try AES.GCM.seal(plaintext, using: key).combined else {
            throw CryptoKitError.incorrectParameterSize
        }
        return combined
    }

    func open(_ sealed: Data) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
    }
}
