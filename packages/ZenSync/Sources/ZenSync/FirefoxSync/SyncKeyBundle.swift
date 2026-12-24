import CommonCrypto
import CryptoKit
import Foundation

/// An encryption key and an HMAC key, the pair every Firefox Sync record is protected with.
public struct SyncKeyBundle: Sendable, Equatable {
    let encryptionKey: Data
    let hmacKey: Data

    public init(encryptionKey: Data, hmacKey: Data) throws {
        guard encryptionKey.count == 32, hmacKey.count == 32 else {
            throw ZenSyncError.malformed("a sync key had the wrong length")
        }
        self.encryptionKey = encryptionKey
        self.hmacKey = hmacKey
    }

    /// The account-level bundle: the scoped key's 64 bytes split down the middle.
    public init(scopedKey: ScopedKey) throws {
        guard let bytes = Data(base64URLEncoded: scopedKey.k), bytes.count == 64 else {
            throw ZenSyncError.malformed("the account sync key is not 64 bytes")
        }
        try self.init(encryptionKey: Data(bytes.prefix(32)), hmacKey: Data(bytes.suffix(32)))
    }

    /// Verifies and decrypts one record envelope (`{"ciphertext","IV","hmac"}` as a JSON string).
    public func decrypt(payload: String) throws -> Data {
        struct Envelope: Decodable {
            let ciphertext: String
            let IV: String
            let hmac: String
        }
        let envelope = try JSONDecoder().decode(Envelope.self, from: Data(payload.utf8))
        return try decrypt(ciphertext: envelope.ciphertext, iv: envelope.IV, hmac: envelope.hmac)
    }

    public func decrypt(ciphertext: String, iv: String, hmac: String) throws -> Data {
        // The HMAC covers the base64 text of the ciphertext, not its decoded bytes.
        guard let expected = Data(hexEncoded: hmac),
              HMAC<SHA256>.isValidAuthenticationCode(
                  expected,
                  authenticating: Data(ciphertext.utf8),
                  using: SymmetricKey(data: hmacKey)
              )
        else { throw ZenSyncError.integrityCheckFailed }

        guard let encrypted = Data(base64Encoded: ciphertext),
              let ivBytes = Data(base64Encoded: iv), ivBytes.count == kCCBlockSizeAES128
        else { throw ZenSyncError.malformed("a record was not valid base64") }

        return try Self.aesCBCDecrypt(encrypted, key: encryptionKey, iv: ivBytes)
    }

    /// Encrypts one record the way every Firefox Sync client does: AES-256-CBC with a fresh
    /// random 16-byte IV, then an HMAC-SHA256 over the base64 text of the ciphertext. Returns
    /// the envelope as the JSON string that goes in a stored object's `payload`.
    public func encrypt(cleartext: Data) throws -> String {
        try encrypt(cleartext: cleartext, iv: .secureRandom(count: kCCBlockSizeAES128))
    }

    func encrypt(cleartext: Data, iv: Data) throws -> String {
        let sealed = try seal(cleartext, iv: iv)
        let envelope = ["ciphertext": sealed.ciphertext, "IV": sealed.iv, "hmac": sealed.hmac]
        let data = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys, .withoutEscapingSlashes])
        guard let payload = String(data: data, encoding: .utf8) else {
            throw ZenSyncError.malformed("an encrypted record could not be encoded")
        }
        return payload
    }

    /// The three envelope fields, for tests and for callers that build the envelope themselves.
    func seal(_ cleartext: Data, iv: Data) throws -> (ciphertext: String, iv: String, hmac: String) {
        guard iv.count == kCCBlockSizeAES128 else {
            throw ZenSyncError.malformed("an IV must be 16 bytes")
        }
        let ciphertext = try Self.aesCBC(CCOperation(kCCEncrypt), cleartext, key: encryptionKey, iv: iv)
            .base64EncodedString()
        let code = HMAC<SHA256>.authenticationCode(for: Data(ciphertext.utf8), using: SymmetricKey(data: hmacKey))
        let hmac = code.map { String(format: "%02x", $0) }.joined()
        return (ciphertext, iv.base64EncodedString(), hmac)
    }

    private static func aesCBCDecrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        try aesCBC(CCOperation(kCCDecrypt), data, key: key, iv: iv)
    }

    private static func aesCBC(_ operation: CCOperation, _ data: Data, key: Data, iv: Data) throws -> Data {
        let capacity = data.count + kCCBlockSizeAES128
        var output = Data(count: capacity)
        var written = 0
        let status = output.withUnsafeMutableBytes { outputBytes in
            data.withUnsafeBytes { dataBytes in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(
                            operation,
                            CCAlgorithm(kCCAlgorithmAES),
                            CCOptions(kCCOptionPKCS7Padding),
                            keyBytes.baseAddress, key.count,
                            ivBytes.baseAddress,
                            dataBytes.baseAddress, data.count,
                            outputBytes.baseAddress, capacity,
                            &written
                        )
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw ZenSyncError.decryptionFailed }
        return output.prefix(written)
    }
}

/// The per-collection keys stored (encrypted) on the server in `crypto/keys`.
public struct CollectionKeys: Sendable, Equatable {
    let fallback: SyncKeyBundle
    let collections: [String: SyncKeyBundle]

    init(cleartext: Data) throws {
        struct Record: Decodable {
            let `default`: [String]
            let collections: [String: [String]]?
        }
        let record = try JSONDecoder().decode(Record.self, from: cleartext)
        fallback = try Self.bundle(from: record.default)
        collections = try (record.collections ?? [:]).mapValues(Self.bundle(from:))
    }

    func bundle(for collection: String) -> SyncKeyBundle {
        collections[collection] ?? fallback
    }

    private static func bundle(from pair: [String]) throws -> SyncKeyBundle {
        guard pair.count == 2,
              let encryptionKey = Data(base64Encoded: pair[0]),
              let hmacKey = Data(base64Encoded: pair[1])
        else { throw ZenSyncError.malformed("the collection keys record is malformed") }
        return try SyncKeyBundle(encryptionKey: encryptionKey, hmacKey: hmacKey)
    }
}
