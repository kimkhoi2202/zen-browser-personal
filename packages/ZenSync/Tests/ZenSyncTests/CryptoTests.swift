import CryptoKit
import Foundation
import Testing
@testable import ZenSync

/// Vectors from outside this codebase, so a pass means we interoperate with the real services
/// rather than merely with ourselves.
struct CryptoTests {
    /// Mozilla's own scoped-keys vector (application-services, fxa-client `scoped_keys.rs`).
    @Test func decryptsMozillaScopedKeysBundle() throws {
        let privateKey = try P256.KeyAgreement.PrivateKey(
            rawRepresentation: #require(Data(base64URLEncoded: "UayD4kn_4QHvLvLLSSaANfDUp9AcQndQu_TohQKoyn8"))
        )
        let jwe = "eyJhbGciOiJFQ0RILUVTIiwia2lkIjoiNFBKTTl5dGVGeUtsb21ILWd2UUtyWGZ0a0N3ak9HNHRfTmpYVXhLM1VqSSIsImVwayI6eyJrdHkiOiJFQyIsImNydiI6IlAtMjU2IiwieCI6IlB3eG9Na1RjSVZ2TFlKWU4wM2R0Y3o2TEJrR0FHaU1hZWlNQ3lTZXEzb2MiLCJ5IjoiLUYtTllRRDZwNUdSQ2ZoYm1hN3NvNkhxdExhVlNub012S0pFcjFBeWlaSSJ9LCJlbmMiOiJBMjU2R0NNIn0..b9FPhjjpmAmo_rP8.ur9jTry21Y2trvtcanSFmAtiRfF6s6qqyg6ruRal7PCwa7PxDzAuMN6DZW5BiK8UREOH08-FyRcIgdDOm5Zq8KwVAn56PGfcH30aNDGQNkA_mpfjx5Tj2z8kI6ryLWew4PGZb-PsL1g-_eyXhktq7dAhetjNYttKwSREWQFokv7N3nJGpukBqnwL1ost-MjDXlINZLVJKAiMHDcu-q7Epitwid2c2JVGOSCJjbZ4-zbxVmZ4o9xhFb2lbvdiaMygH6bPlrjEK99uT6XKtaIZmyDwftbD6G3x4On-CqA2TNL6ILRaJMtmyX--ctL0IrngUIHg_F0Wz94v.zBD8NACkUcZTPLH0tceGnA"

        let keys = try JSONDecoder().decode(
            [String: ScopedKey].self,
            from: JWE.decrypt(compact: jwe, privateKey: privateKey)
        )
        let syncKey = try #require(keys[MozillaScope.sync])

        #expect(syncKey.k == "8ek1VNk4sjrNP0DhGC4crzQtwmpoR64zHuFMHb4Tw-exR70Z2SSIfMSrJDTLEZid9lD05-hbA3n2Q4Esjlu1tA")
        #expect(syncKey.kid == "1526414944666-zgTjf5oXmPmBjxwXWFsDWg")
        // And the key is the right size to split into the two Sync keys.
        _ = try SyncKeyBundle(scopedKey: syncKey)
    }

    /// Mozilla's record vector (application-services, sync15 `key_bundle.rs`).
    @Test func decryptsMozillaSyncRecord() throws {
        let bundle = try SyncKeyBundle(
            encryptionKey: #require(Data(base64Encoded: "9K/wLdXdw+nrTtXo4ZpECyHFNr4d7aYHqeg3KW9+m6Q=")),
            hmacKey: #require(Data(base64Encoded: "MMntEfutgLTc8FlTLQFms8/xMPmCldqPlq/QQXEjx70="))
        )
        let ciphertext = [
            "NMsdnRulLwQsVcwxKW9XwaUe7ouJk5Wn80QhbD80l0HEcZGCynh45qIbeYBik0lgcHbK",
            "mlIxTJNwU+OeqipN+/j7MqhjKOGIlvbpiPQQLC6/ffF2vbzL0nzMUuSyvaQzyGGkSYM2",
            "xUFt06aNivoQTvU2GgGmUK6MvadoY38hhW2LCMkoZcNfgCqJ26lO1O0sEO6zHsk3IVz6",
            "vsKiJ2Hq6VCo7hu123wNegmujHWQSGyf8JeudZjKzfi0OFRRvvm4QAKyBWf0MgrW1F8S",
            "FDnVfkq8amCB7NhdwhgLWbN+21NitNwWYknoEWe1m6hmGZDgDT32uxzWxCV8QqqrpH/Z",
            "ggViEr9uMgoy4lYaWqP7G5WKvvechc62aqnsNEYhH26A5QgzmlNyvB+KPFvPsYzxDnSC",
            "jOoRSLx7GG86wT59QZw=",
        ].joined()
        let expected = try #require(Data(base64Encoded: [
            "eyJpZCI6IjVxUnNnWFdSSlpYciIsImhpc3RVcmkiOiJmaWxlOi8vL1VzZXJzL2phc29u",
            "L0xpYnJhcnkvQXBwbGljYXRpb24lMjBTdXBwb3J0L0ZpcmVmb3gvUHJvZmlsZXMva3Nn",
            "ZDd3cGsuTG9jYWxTeW5jU2VydmVyL3dlYXZlL2xvZ3MvIiwidGl0bGUiOiJJbmRleCBv",
            "ZiBmaWxlOi8vL1VzZXJzL2phc29uL0xpYnJhcnkvQXBwbGljYXRpb24gU3VwcG9ydC9G",
            "aXJlZm94L1Byb2ZpbGVzL2tzZ2Q3d3BrLkxvY2FsU3luY1NlcnZlci93ZWF2ZS9sb2dz",
            "LyIsInZpc2l0cyI6W3siZGF0ZSI6MTMxOTE0OTAxMjM3MjQyNSwidHlwZSI6MX1dfQ==",
        ].joined()))

        let cleartext = try bundle.decrypt(
            ciphertext: ciphertext,
            iv: "GX8L37AAb2FZJMzIoXlX8w==",
            hmac: "b1e6c18ac30deb70236bc0d65a46f7a4dce3b8b0e02cf92182b914e3afa5eebc"
        )
        #expect(cleartext == expected)
    }

    @Test func rejectsTamperedRecord() throws {
        let bundle = try SyncKeyBundle(
            encryptionKey: #require(Data(base64Encoded: "9K/wLdXdw+nrTtXo4ZpECyHFNr4d7aYHqeg3KW9+m6Q=")),
            hmacKey: #require(Data(base64Encoded: "MMntEfutgLTc8FlTLQFms8/xMPmCldqPlq/QQXEjx70="))
        )
        #expect(throws: ZenSyncError.integrityCheckFailed) {
            try bundle.decrypt(
                ciphertext: "jOoRSLx7GG86wT59QZw=",
                iv: "GX8L37AAb2FZJMzIoXlX8w==",
                hmac: "b1e6c18ac30deb70236bc0d65a46f7a4dce3b8b0e02cf92182b914e3afa5eebc"
            )
        }
    }

    /// The worked example from RFC 7518, Appendix C.
    @Test func derivesRFC7518ConcatKDFExample() {
        let sharedSecret = Data([
            158, 86, 217, 29, 129, 113, 53, 211, 114, 131, 66, 131, 191, 132, 38, 156,
            251, 49, 110, 163, 218, 128, 106, 72, 246, 218, 167, 121, 140, 254, 144, 196,
        ])
        let key = JWE.concatKDF(
            sharedSecret: sharedSecret,
            algorithmID: "A128GCM",
            partyU: Data("Alice".utf8),
            partyV: Data("Bob".utf8),
            keyBits: 128
        )
        #expect(key.base64URLEncodedString() == "VqqN6vgjbSBcIijNcacQGg")
    }

    /// The example request from the Hawk specification's README.
    @Test func signsHawkSpecificationExample() throws {
        let mac = Hawk.mac(
            key: "werxhqb98rpaxn39848xrunpaw3489ruxnpa98w4rxn",
            method: "GET",
            url: try #require(URL(string: "http://example.com:8000/resource/1?b=1&a=2")),
            timestamp: 1_353_832_234,
            nonce: "j4h3g2",
            ext: "some-app-ext-data"
        )
        #expect(mac == "6R4rV5iE+NPoym+WwjeHzjAGXUtLNIxmo1vpMofpLAE=")
    }
}
