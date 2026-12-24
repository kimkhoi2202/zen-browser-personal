import CryptoKit
import Foundation

/// Message encryption for Web Push (RFC 8291, `aes128gcm`), which Firefox's Send Tab uses to
/// lock a tab to the one browser it is sent to.
enum WebPushEncryption {
    /// Record size written in the header. One record holds any tab this app sends.
    static let recordSize: UInt32 = 4096

    /// - Parameters:
    ///   - receiverPublicKey: The receiving browser's P-256 key, uncompressed (65 bytes).
    ///   - authSecret: The receiving browser's 16-byte authentication secret.
    ///   - senderKey: Fixed only in tests; a fresh key is made for every message otherwise.
    ///   - salt: Fixed only in tests; 16 random bytes otherwise.
    static func encrypt(
        _ plaintext: Data,
        receiverPublicKey: Data,
        authSecret: Data,
        senderKey: P256.KeyAgreement.PrivateKey = .init(),
        salt: Data = .secureRandom(count: 16)
    ) throws -> Data {
        guard authSecret.count == 16, salt.count == 16 else {
            throw ZenSyncError.malformed("a Send Tab key had the wrong length")
        }
        // Everything has to fit one record: the content, its one-byte delimiter and the tag.
        guard plaintext.count + 1 + 16 <= Int(recordSize) else {
            throw ZenSyncError.malformed("the tab is too large to send")
        }
        let receiver = try P256.KeyAgreement.PublicKey(x963Representation: receiverPublicKey)
        let senderPublic = senderKey.publicKey.x963Representation
        let shared = try senderKey.sharedSecretFromKeyAgreement(with: receiver)

        // RFC 8291 section 3.4: mix the authentication secret and both public keys in first.
        var keyInfo = Data("WebPush: info".utf8)
        keyInfo.append(0)
        keyInfo.append(receiverPublicKey)
        keyInfo.append(senderPublic)
        let inputKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: authSecret,
            sharedInfo: keyInfo,
            outputByteCount: 32
        )

        // RFC 8188 section 2.2 and 2.3: the content key and nonce for the single record.
        let contentKey = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: salt,
            info: Data("Content-Encoding: aes128gcm\u{0}".utf8),
            outputByteCount: 16
        )
        let nonce = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: salt,
            info: Data("Content-Encoding: nonce\u{0}".utf8),
            outputByteCount: 12
        ).withUnsafeBytes { Data($0) }

        var record = plaintext
        record.append(0x02) // the last (and only) record
        let sealed = try AES.GCM.seal(record, using: contentKey, nonce: AES.GCM.Nonce(data: nonce))

        var message = salt
        message.append(.bigEndian(recordSize))
        message.append(UInt8(senderPublic.count))
        message.append(senderPublic)
        message.append(sealed.ciphertext)
        message.append(sealed.tag)
        return message
    }
}
