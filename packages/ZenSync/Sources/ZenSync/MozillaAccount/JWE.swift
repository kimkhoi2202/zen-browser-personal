import CryptoKit
import Foundation

/// The one JWE shape Mozilla accounts use to deliver scoped keys: ECDH-ES on P-256 with A256GCM.
enum JWE {
    private struct Header: Decodable {
        struct EphemeralKey: Decodable {
            let crv: String
            let x: String
            let y: String
        }

        let alg: String
        let enc: String
        let epk: EphemeralKey?
        let apu: String?
        let apv: String?
    }

    static func decrypt(compact: String, privateKey: P256.KeyAgreement.PrivateKey) throws -> Data {
        let parts = compact.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5,
              let headerData = Data(base64URLEncoded: parts[0]),
              let nonce = Data(base64URLEncoded: parts[2]),
              let ciphertext = Data(base64URLEncoded: parts[3]),
              let tag = Data(base64URLEncoded: parts[4])
        else {
            throw ZenSyncError.malformed("the key bundle is not a five-part JWE")
        }

        let header = try JSONDecoder().decode(Header.self, from: headerData)
        guard header.alg == "ECDH-ES", header.enc == "A256GCM", parts[1].isEmpty,
              let ephemeral = header.epk, ephemeral.crv == "P-256",
              let x = Data(base64URLEncoded: ephemeral.x),
              let y = Data(base64URLEncoded: ephemeral.y)
        else {
            throw ZenSyncError.malformed("the key bundle uses an unsupported encryption")
        }

        let peer = try P256.KeyAgreement.PublicKey(rawRepresentation: leftPad(x, to: 32) + leftPad(y, to: 32))
        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: peer)
        let key = concatKDF(
            sharedSecret: sharedSecret.withUnsafeBytes { Data($0) },
            algorithmID: header.enc,
            partyU: header.apu.flatMap { Data(base64URLEncoded: $0) } ?? Data(),
            partyV: header.apv.flatMap { Data(base64URLEncoded: $0) } ?? Data(),
            keyBits: 256
        )

        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: ciphertext, tag: tag)
            // The protected header is authenticated exactly as it was sent, not re-encoded.
            return try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: Data(parts[0].utf8))
        } catch {
            throw ZenSyncError.decryptionFailed
        }
    }

    /// Concat KDF from NIST SP 800-56A as profiled by RFC 7518 §4.6. One SHA-256 round covers
    /// every key size we use.
    static func concatKDF(sharedSecret: Data, algorithmID: String, partyU: Data, partyV: Data, keyBits: Int) -> Data {
        precondition(keyBits <= 256, "A single SHA-256 round yields at most 256 bits")
        var input = Data.bigEndian(1)
        input += sharedSecret
        let algorithm = Data(algorithmID.utf8)
        input += Data.bigEndian(UInt32(algorithm.count)) + algorithm
        input += Data.bigEndian(UInt32(partyU.count)) + partyU
        input += Data.bigEndian(UInt32(partyV.count)) + partyV
        input += Data.bigEndian(UInt32(keyBits))
        return Data(SHA256.hash(data: input)).prefix(keyBits / 8)
    }

    private static func leftPad(_ data: Data, to length: Int) -> Data {
        data.count >= length ? data : Data(repeating: 0, count: length - data.count) + data
    }
}
