import Foundation

/// Where a Mozilla account lives and which registered client we present ourselves as.
public struct MozillaAccountConfig: Sendable, Equatable {
    public var contentServer: URL
    public var oauthServer: URL
    public var profileServer: URL
    public var tokenServer: URL
    /// The account server, where devices are listed and tabs are sent.
    public var authServer: URL
    public var clientID: String

    public init(
        contentServer: URL,
        oauthServer: URL,
        profileServer: URL,
        tokenServer: URL,
        authServer: URL,
        clientID: String
    ) {
        self.contentServer = contentServer
        self.oauthServer = oauthServer
        self.profileServer = profileServer
        self.tokenServer = tokenServer
        self.authServer = authServer
        self.clientID = clientID
    }

    /// Mozilla only issues sync-capable client IDs to its own products, so a personal build
    /// presents the public ID that Firefox for iOS ships with. That is fine for private use and
    /// is the thing to replace before any public release.
    public static let firefoxIOS = MozillaAccountConfig(
        contentServer: URL(string: "https://accounts.firefox.com")!,
        oauthServer: URL(string: "https://oauth.accounts.firefox.com/v1")!,
        profileServer: URL(string: "https://profile.accounts.firefox.com/v1")!,
        tokenServer: URL(string: "https://token.services.mozilla.com/1.0/sync/1.5")!,
        authServer: URL(string: "https://api.accounts.firefox.com/v1")!,
        clientID: "1b1a3e44c54fbb58"
    )
}

public enum MozillaScope {
    public static let profile = "profile"
    /// Full access to the account's Firefox Sync data, and the scope the decryption key is tied to.
    public static let sync = "https://identity.mozilla.com/apps/oldsync"
}

/// The key material Mozilla hands an approved client for one scope.
public struct ScopedKey: Codable, Sendable, Equatable {
    public var kty: String
    public var scope: String
    /// 64 bytes, base64url: the encryption key followed by the HMAC key.
    public var k: String
    /// Key identifier the token server expects in `X-KeyID`.
    public var kid: String
}

/// Everything that has to survive between launches to keep syncing.
public struct AccountCredentials: Codable, Sendable, Equatable {
    public var refreshToken: String
    public var syncKey: ScopedKey
    public var email: String?
    public var displayName: String?

    public init(refreshToken: String, syncKey: ScopedKey, email: String? = nil, displayName: String? = nil) {
        self.refreshToken = refreshToken
        self.syncKey = syncKey
        self.email = email
        self.displayName = displayName
    }
}
