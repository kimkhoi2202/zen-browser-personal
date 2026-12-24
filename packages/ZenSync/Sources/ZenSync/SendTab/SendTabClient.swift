import Foundation

/// Another browser on the account that accepts tabs.
public struct SendTabTarget: Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var isMobile: Bool
    public var lastUsed: Date?
    /// The browser's Send Tab keys, locked with the account's sync key.
    let encryptedKeys: String
}

/// Firefox's Send Tab: the computer is handed a page and opens it.
///
/// This is the one thing the app sends to the account. It goes through the account server's
/// command queue, the same way Firefox for iOS sends a tab, and never touches synced data,
/// so the Spaces on the computer cannot be changed by it.
public struct SendTabClient: Sendable {
    static let command = "https://identity.mozilla.com/cmd/open-uri"

    public let credentials: AccountCredentials
    public var config: MozillaAccountConfig
    private let session: URLSession

    public init(
        credentials: AccountCredentials,
        config: MozillaAccountConfig = .firefoxIOS,
        session: URLSession = .shared
    ) {
        self.credentials = credentials
        self.config = config
        self.session = session
    }

    /// Browsers that can be sent a tab, the most recently used first.
    public func targets() async throws -> [SendTabTarget] {
        try await devices().compactMap { device in
            guard device.isCurrentDevice != true,
                  let keys = device.availableCommands?[Self.command]
            else { return nil }
            return SendTabTarget(
                id: device.id,
                name: device.name ?? "Another browser",
                isMobile: device.type == "mobile" || device.type == "tablet",
                lastUsed: device.lastAccessTime.map { Date(timeIntervalSince1970: $0 / 1000) },
                encryptedKeys: keys
            )
        }
        .sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
    }

    /// Sends one page. `deviceName` is how this phone is listed on the computer, which shows
    /// it as the sender.
    public func send(url: URL, title: String, to target: SendTabTarget, deviceName: String) async throws {
        try await registerIfNeeded(name: deviceName)

        let keys = try SendTabKeys(encrypted: target.encryptedKeys, syncKey: credentials.syncKey)
        let message: [String: Any] = [
            "flowID": Self.telemetryID(),
            "streamID": Self.telemetryID(),
            "entries": [["title": title, "url": url.absoluteString, "private": false]],
        ]
        let encrypted = try WebPushEncryption.encrypt(
            JSONSerialization.data(withJSONObject: message),
            receiverPublicKey: keys.publicKey,
            authSecret: keys.authSecret
        )
        _ = try await request(
            "account/devices/invoke_command",
            method: "POST",
            body: [
                "command": Self.command,
                "target": target.id,
                "payload": ["encrypted": encrypted.base64URLEncodedString()],
            ]
        )
    }

    // MARK: Account server

    /// Lists this phone among the account's devices, once, so the computer can say who sent
    /// the tab. The listing goes away with the sign-in.
    private func registerIfNeeded(name: String) async throws {
        guard try await !devices().contains(where: { $0.isCurrentDevice == true }) else { return }
        _ = try await request("account/device", method: "POST", body: ["name": name, "type": "mobile"])
    }

    private func devices() async throws -> [Device] {
        let data = try await request("account/devices", method: "GET", body: nil)
        return try JSONDecoder().decode([Device].self, from: data)
    }

    /// The account server's device routes accept the refresh token itself as a bearer token.
    private func request(_ path: String, method: String, body: [String: Any]?) async throws -> Data {
        var request = URLRequest(url: config.authServer.appendingPathComponent(path))
        request.httpMethod = method
        request.setValue("Bearer \(credentials.refreshToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await HTTP.send(request, session: session)
        try HTTP.requireSuccess(data, response)
        return data
    }

    private static func telemetryID() -> String {
        Data.secureRandom(count: 16).map { String(format: "%02x", $0) }.joined()
    }

    private struct Device: Decodable {
        let id: String
        let name: String?
        let type: String?
        let isCurrentDevice: Bool?
        let lastAccessTime: Double?
        let availableCommands: [String: String]?
    }
}

/// The public key and secret a browser publishes for receiving tabs.
struct SendTabKeys {
    let publicKey: Data
    let authSecret: Data

    /// `encrypted` is the JSON the browser lists under the Send Tab command: a sync-style
    /// envelope locked with the account's sync key.
    init(encrypted: String, syncKey: ScopedKey) throws {
        let bundle = try SyncKeyBundle(scopedKey: syncKey)
        let cleartext = try bundle.decrypt(payload: encrypted)
        struct Keys: Decodable {
            let publicKey: String
            let authSecret: String
        }
        let keys = try JSONDecoder().decode(Keys.self, from: cleartext)
        guard let publicKey = Data(base64URLEncoded: keys.publicKey), publicKey.count == 65,
              let authSecret = Data(base64URLEncoded: keys.authSecret), authSecret.count == 16
        else { throw ZenSyncError.malformed("the computer's Send Tab keys are malformed") }
        self.publicKey = publicKey
        self.authSecret = authSecret
    }
}
