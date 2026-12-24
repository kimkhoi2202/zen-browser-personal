import Foundation

/// Everything one sync brings down.
public struct ZenSyncSnapshot: Codable, Sendable, Hashable {
    public var spaces: ZenSpacesSnapshot
    public var devices: [RemoteDevice]
    public var fetchedAt: Date
    /// False when the account has no `spaces` collection at all, which means Spaces sync has
    /// never been switched on in Zen on desktop.
    public var hasSpacesCollection: Bool

    public init(spaces: ZenSpacesSnapshot, devices: [RemoteDevice], fetchedAt: Date, hasSpacesCollection: Bool) {
        self.spaces = spaces
        self.devices = devices
        self.fetchedAt = fetchedAt
        self.hasSpacesCollection = hasSpacesCollection
    }
}

/// Everything one sync brought down, and how the Spaces part went.
public struct ZenSyncResult: Sendable {
    public var snapshot: ZenSyncSnapshot
    /// Nil when the Spaces part failed; `spacesError` says why. The snapshot then holds the
    /// engine's last good copy.
    public var spacesReport: SpacesSyncReport?
    public var spacesError: (any Error)?
}

/// Reads a Mozilla account's synced Zen data. The only thing it writes is the person's
/// sidebar edits, through `SpacesSyncEngine`, to the `spaces` collection.
public struct ZenSyncClient: Sendable {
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

    public func fetch() async throws -> ZenSyncSnapshot {
        let (storage, keys) = try await openStorage()

        async let timestamps = storage.collectionTimestamps()
        async let versions = storage.engineVersions()
        async let spaceRecords = storage.records(in: "spaces", keys: keys)
        async let tabRecords = storage.records(in: "tabs", keys: keys)
        async let clientRecords = storage.records(in: "clients", keys: keys)

        // The Spaces format version is advisory, so failing to read it is not an error.
        let formatVersion = (try? await versions)?["spaces"]
        return try await ZenSyncSnapshot(
            spaces: ZenSpacesAssembler.assemble(records: spaceRecords, formatVersion: formatVersion),
            devices: RemoteDevicesAssembler.assemble(tabRecords: tabRecords, clientRecords: clientRecords),
            fetchedAt: Date(),
            hasSpacesCollection: timestamps["spaces"] != nil
        )
    }

    /// Reads other devices' tabs and syncs Spaces through `engine`, which also uploads the
    /// edits waiting in it. One sign-in to the storage node serves both.
    public func fetch(spaces engine: SpacesSyncEngine) async throws -> ZenSyncResult {
        let (storage, keys) = try await openStorage()

        async let timestamps = storage.collectionTimestamps()
        async let tabRecords = storage.records(in: "tabs", keys: keys)
        async let clientRecords = storage.records(in: "clients", keys: keys)

        var report: SpacesSyncReport?
        var spacesError: (any Error)?
        do {
            report = try await engine.sync(using: SpacesStorageAccess(client: storage, keys: keys))
        } catch {
            spacesError = error
        }
        let spaces: ZenSpacesSnapshot
        if let report { spaces = report.snapshot } else { spaces = await engine.snapshot() }

        let snapshot = try await ZenSyncSnapshot(
            spaces: spaces,
            devices: RemoteDevicesAssembler.assemble(tabRecords: tabRecords, clientRecords: clientRecords),
            fetchedAt: Date(),
            hasSpacesCollection: timestamps["spaces"] != nil
        )
        return ZenSyncResult(snapshot: snapshot, spacesReport: report, spacesError: spacesError)
    }

    /// Signs in to the account's storage node and fetches the keys its collections are locked with.
    func openStorage() async throws -> (SyncStorageClient, CollectionKeys) {
        let accessToken = try await MozillaOAuth.accessToken(
            for: credentials,
            scope: MozillaScope.sync,
            config: config,
            session: session
        )
        let node = try await TokenServer.token(
            accessToken: accessToken,
            keyID: credentials.syncKey.kid,
            config: config,
            session: session
        )
        let storage = SyncStorageClient(token: node, session: session)
        let keys = try await storage.collectionKeys(using: SyncKeyBundle(scopedKey: credentials.syncKey))
        return (storage, keys)
    }
}
