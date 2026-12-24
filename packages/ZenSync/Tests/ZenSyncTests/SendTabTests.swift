import CommonCrypto
import CryptoKit
import Foundation
import Testing
@testable import ZenSync

struct SendTabTests {
    /// RFC 8291 section 5, with the sender key and salt from the example fixed.
    @Test func encryptsTheWebPushSpecificationExample() throws {
        let plaintext = Data("When I grow up, I want to be a watermelon".utf8)
        let sender = try P256.KeyAgreement.PrivateKey(
            rawRepresentation: try #require(Data(base64URLEncoded: "yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw"))
        )
        let message = try WebPushEncryption.encrypt(
            plaintext,
            receiverPublicKey: try #require(Data(base64URLEncoded:
                "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4")),
            authSecret: try #require(Data(base64URLEncoded: "BTBZMqHH6r4Tts7J_aSIgg")),
            senderKey: sender,
            salt: try #require(Data(base64URLEncoded: "DGv6ra1nlYgDCS1FRnbzlw"))
        )
        #expect(message.base64URLEncodedString() ==
            "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27ml"
            + "mlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPT"
            + "pK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN")
    }

    /// A browser's Send Tab keys are a sync-style envelope locked with the account key.
    @Test func readsABrowsersSendTabKeys() throws {
        let accountKey = Data((0..<64).map { UInt8($0) })
        let syncKey = ScopedKey(kty: "oct", scope: MozillaScope.sync, k: accountKey.base64URLEncodedString(), kid: "1-AAAA")
        let receiver = P256.KeyAgreement.PrivateKey()
        let secret = Data((0..<16).map { UInt8(200 - $0) })
        let cleartext = try JSONSerialization.data(withJSONObject: [
            "publicKey": receiver.publicKey.x963Representation.base64URLEncodedString(),
            "authSecret": secret.base64URLEncodedString(),
        ])

        let iv = Data(repeating: 7, count: 16)
        let ciphertext = try aesCBCEncrypt(cleartext, key: accountKey.prefix(32), iv: iv).base64EncodedString()
        let hmac = HMAC<SHA256>.authenticationCode(for: Data(ciphertext.utf8), using: SymmetricKey(data: accountKey.suffix(32)))
        let envelope = try JSONSerialization.data(withJSONObject: [
            "kid": "00",
            "IV": iv.base64EncodedString(),
            "hmac": Data(hmac).map { String(format: "%02x", $0) }.joined(),
            "ciphertext": ciphertext,
        ])

        let keys = try SendTabKeys(encrypted: String(decoding: envelope, as: UTF8.self), syncKey: syncKey)
        #expect(keys.publicKey == receiver.publicKey.x963Representation)
        #expect(keys.authSecret == secret)
    }

    @Test func refusesKeysLockedWithAnotherAccount() throws {
        let syncKey = ScopedKey(kty: "oct", scope: MozillaScope.sync, k: Data(repeating: 1, count: 64).base64URLEncodedString(), kid: "1-AAAA")
        let envelope = #"{"kid":"00","IV":"BwcHBwcHBwcHBwcHBwcHBw==","hmac":"00","ciphertext":"AAAA"}"#
        #expect(throws: ZenSyncError.integrityCheckFailed) {
            try SendTabKeys(encrypted: envelope, syncKey: syncKey)
        }
    }

    private func aesCBCEncrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        var output = Data(count: data.count + kCCBlockSizeAES128)
        let capacity = output.count
        var written = 0
        let status = output.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                key.withUnsafeBytes { keyBytes in
                    iv.withUnsafeBytes { ivBytes in
                        CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                keyBytes.baseAddress, key.count, ivBytes.baseAddress,
                                input.baseAddress, data.count, out.baseAddress, capacity, &written)
                    }
                }
            }
        }
        #expect(status == kCCSuccess)
        return output.prefix(written)
    }
}
