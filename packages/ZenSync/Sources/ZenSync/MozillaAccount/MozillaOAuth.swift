import CryptoKit
import Foundation

/// A sign-in that has been started but not finished. Keep it until the sign-in page reports back.
public struct PendingSignIn: Sendable {
    /// The Mozilla account page to show the user.
    public let url: URL
    public let state: String
    let codeVerifier: String
    let privateKey: Data
}

/// The OAuth flow Firefox clients use: PKCE for the code, plus an ephemeral key the account
/// server encrypts the Sync key to, so the key never travels in the clear.
public enum MozillaOAuth {
    public static func begin(
        config: MozillaAccountConfig = .firefoxIOS,
        entrypoint: String = "zen_mobile"
    ) throws -> PendingSignIn {
        let state = Data.secureRandom(count: 16).base64URLEncodedString()
        let codeVerifier = Data.secureRandom(count: 32).base64URLEncodedString()
        let challenge = Data(SHA256.hash(data: Data(codeVerifier.utf8))).base64URLEncodedString()

        let key = P256.KeyAgreement.PrivateKey()
        let publicPoint = key.publicKey.rawRepresentation
        let jwk = [
            "crv": "P-256",
            "kty": "EC",
            "x": publicPoint.prefix(32).base64URLEncodedString(),
            "y": publicPoint.suffix(32).base64URLEncodedString(),
        ]
        let keysJWK = try JSONSerialization.data(withJSONObject: jwk, options: [.sortedKeys]).base64URLEncodedString()

        guard var components = URLComponents(
            url: config.contentServer.appendingPathComponent("authorization"),
            resolvingAgainstBaseURL: false
        ) else {
            throw ZenSyncError.malformed("the account server address is invalid")
        }
        components.queryItems = [
            URLQueryItem(name: "action", value: "email"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "entrypoint", value: entrypoint),
            URLQueryItem(name: "service", value: "sync"),
            URLQueryItem(name: "client_id", value: config.clientID),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "keys_jwk", value: keysJWK),
            URLQueryItem(name: "scope", value: "\(MozillaScope.profile) \(MozillaScope.sync)"),
            // Tells the page to hand the result to the embedding browser instead of redirecting.
            URLQueryItem(name: "context", value: "oauth_webchannel_v1"),
        ]
        guard let url = components.url else {
            throw ZenSyncError.malformed("the sign-in address could not be built")
        }
        return PendingSignIn(url: url, state: state, codeVerifier: codeVerifier, privateKey: key.rawRepresentation)
    }

    public static func complete(
        _ pending: PendingSignIn,
        code: String,
        state: String,
        config: MozillaAccountConfig = .firefoxIOS,
        session: URLSession = .shared
    ) async throws -> AccountCredentials {
        guard state == pending.state else { throw ZenSyncError.stateMismatch }

        let data = try await HTTP.postJSON(
            config.oauthServer.appendingPathComponent("token"),
            body: [
                "grant_type": "authorization_code",
                "client_id": config.clientID,
                "code": code,
                "code_verifier": pending.codeVerifier,
            ],
            session: session
        )
        let response = try JSONDecoder().decode(TokenResponse.self, from: data)
        guard let refreshToken = response.refresh_token, let keysJWE = response.keys_jwe else {
            throw ZenSyncError.missingSyncKey
        }

        let privateKey = try P256.KeyAgreement.PrivateKey(rawRepresentation: pending.privateKey)
        let keys = try JSONDecoder().decode(
            [String: ScopedKey].self,
            from: JWE.decrypt(compact: keysJWE, privateKey: privateKey)
        )
        guard let syncKey = keys[MozillaScope.sync] else { throw ZenSyncError.missingSyncKey }

        var credentials = AccountCredentials(refreshToken: refreshToken, syncKey: syncKey)
        // The name is only for showing who is signed in; failing to read it must not fail the sign-in.
        if let profile = try? await profile(accessToken: response.access_token, config: config, session: session) {
            credentials.email = profile.email
            credentials.displayName = profile.displayName
        }
        return credentials
    }

    /// A short-lived token for one scope, minted from the stored refresh token.
    public static func accessToken(
        for credentials: AccountCredentials,
        scope: String,
        config: MozillaAccountConfig = .firefoxIOS,
        session: URLSession = .shared
    ) async throws -> String {
        do {
            let data = try await HTTP.postJSON(
                config.oauthServer.appendingPathComponent("token"),
                body: [
                    "grant_type": "refresh_token",
                    "client_id": config.clientID,
                    "refresh_token": credentials.refreshToken,
                    "scope": scope,
                ],
                session: session
            )
            return try JSONDecoder().decode(TokenResponse.self, from: data).access_token
        } catch ZenSyncError.http(let status, _) where status == 400 || status == 401 {
            // A revoked or unknown refresh token comes back as 400 invalid_token.
            throw ZenSyncError.authenticationExpired
        }
    }

    /// Tells Mozilla to forget this device's sign-in. Failing is harmless: the local copy is
    /// deleted either way.
    public static func revoke(
        _ credentials: AccountCredentials,
        config: MozillaAccountConfig = .firefoxIOS,
        session: URLSession = .shared
    ) async {
        _ = try? await HTTP.postJSON(
            config.oauthServer.appendingPathComponent("destroy"),
            body: ["refresh_token": credentials.refreshToken],
            session: session
        )
    }

    private static func profile(
        accessToken: String,
        config: MozillaAccountConfig,
        session: URLSession
    ) async throws -> Profile {
        var request = URLRequest(url: config.profileServer.appendingPathComponent("profile"))
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await HTTP.send(request, session: session)
        try HTTP.requireSuccess(data, response)
        return try JSONDecoder().decode(Profile.self, from: data)
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let keys_jwe: String?
    }

    private struct Profile: Decodable {
        let email: String?
        let displayName: String?
    }
}
