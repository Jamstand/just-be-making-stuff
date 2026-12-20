import Foundation
import CryptoKit
import CommonCrypto

/// All encryption happens on the device. The server only ever sees ciphertext and
/// an "authKey" derived from the password, never the password itself.
enum KCrypto {
    static let iterations: UInt32 = 200_000

    /// Splits one PBKDF2 output into a login key (sent to the server) and a
    /// key-encryption key (never leaves the phone).
    static func derive(password: String, email: String) -> (authKey: String, kek: SymmetricKey) {
        let salt = Array(SHA256.hash(data: Data(("keepsake-v1:" + email.trimmingCharacters(in: .whitespaces).lowercased()).utf8)))
        var out = [UInt8](repeating: 0, count: 64)
        _ = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            password, password.utf8.count,
            salt, salt.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            iterations,
            &out, out.count)
        let authKey = out[0..<32].map { String(format: "%02x", $0) }.joined()
        let kek = SymmetricKey(data: Data(out[32..<64]))
        return (authKey, kek)
    }

    static func seal(_ data: Data, _ key: SymmetricKey) throws -> Data {
        guard let combined = try AES.GCM.seal(data, using: key).combined else { throw KError("Encryption failed") }
        return combined
    }

    static func open(_ data: Data, _ key: SymmetricKey) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key)
    }
}

struct KError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
