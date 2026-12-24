import Foundation
import os

/// Names, counts and outcomes only. Never a title, address or key.
private let spacesLog = Logger(subsystem: "zen-mobile.sync", category: "spaces")

/// A signed-in storage node and the keys its collections are locked with.
struct SpacesStorageAccess: Sendable {
    var client: SyncStorageClient
    let keys: CollectionKeys
}

/// The outcome of one sync of the `spaces` collection.
public struct SpacesSyncReport: Sendable {
    /// What to show: the server's state with any edits still waiting laid over it.
    public var snapshot: ZenSpacesSnapshot
    public var applied: [SpacesEdit]
    public var dropped: [DroppedSpacesEdit]
    /// Records written, tombstones included.
    public var uploadedRecords: Int
    /// Edits still waiting for a later sync.
    public var pendingEdits: Int
}

/// A record an upload would send, before encryption. What `dryRun()` returns.
public struct SpacesOutgoingRecord: Sendable, Hashable {
    public var id: String
    /// `{"id", "kind", "data"}`, or `{"id", "deleted": true}` for a tombstone.
    public var cleartext: JSONValue
    public var isTombstone: Bool { cleartext["deleted"]?.bool == true }
}

/// Why the phone would not write to the account at all.
public enum SpacesWriteRefusal: Error, Equatable, Sendable, LocalizedError {
    /// `meta/global` lists no Spaces engine, or the account declined it.
    case spacesSyncOff
    /// Desktop writes a Spaces format this app does not know.
    case unsupportedFormat(Int?)
    /// The account's storage format is not Firefox Sync's current one.
    case unsupportedStorage(Int?)
    /// Another device kept changing the sidebar while this one tried to save.
    case keptConflicting

    public var errorDescription: String? {
        switch self {
        case .spacesSyncOff:
            "Spaces sync is off on your computer, so changes made here cannot reach it."
        case .unsupportedFormat:
            "Zen on your computer uses a newer Spaces format. Update this app to edit your sidebar."
        case .unsupportedStorage:
            "Your account's sync storage is in a format this app does not write to."
        case .keptConflicting:
            "Your sidebar kept changing on another device. Your change is kept and tried again later."
        }
    }
}

/// Reads the `spaces` collection and writes the person's sidebar edits to it.
///
/// Every write follows the same steps, and refuses rather than guesses at each one:
/// 1. `meta/global` must list the Spaces engine at the format version this app knows (3),
///    under the sync id the edits were made against. It is only read, never written.
/// 2. The records changed since the last read are fetched and merged into the local copy.
/// 3. The waiting edits are replayed on top of that, one by one. An edit whose subject has
///    gone, or that would leave a reference dangling, is dropped and reported.
/// 4. The records that changed are encrypted and posted as one batch with
///    `X-If-Unmodified-Since`. If another device wrote first (412), back to step 2.
/// 5. Each record's previous version is kept in a local backup before it is replaced.
///
/// A record is only ever changed in the fields an edit names; everything else desktop wrote,
/// including fields this app does not know, goes back exactly as it came.
public actor SpacesSyncEngine {
    typealias Opener = @Sendable () async throws -> SpacesStorageAccess

    /// The Spaces format version this engine reads and writes (`ZenSpacesSyncEngine.version`).
    public static let formatVersion = 3
    /// Firefox Sync's storage format (`meta/global` `storageVersion`).
    static let storageVersion = 5

    private let store: SpacesLocalStore
    private let opener: Opener
    private let backoff = SyncBackoff()
    private var cache: SpacesRecordCache
    private var pending: [PendingSpacesEdit]
    private var limits: SyncServerLimits?
    private var inFlight: Task<SpacesSyncReport, Error>?
    /// How many times one sync reads and tries again after another device wrote first.
    var maxAttempts = 4

    /// - Parameter directory: where the engine keeps its files, inside Application Support.
    public init(
        directory: URL,
        credentials: AccountCredentials,
        config: MozillaAccountConfig = .firefoxIOS,
        session: URLSession = .shared
    ) {
        let client = ZenSyncClient(credentials: credentials, config: config, session: session)
        self.init(directory: directory) {
            let (storage, keys) = try await client.openStorage()
            return SpacesStorageAccess(client: storage, keys: keys)
        }
    }

    init(directory: URL, opener: @escaping Opener) {
        store = SpacesLocalStore(directory: directory)
        self.opener = opener
        cache = store.loadCache()
        pending = store.loadPending()
    }

    // MARK: What the phone shows

    /// The server's state as last read, with the waiting edits laid over it.
    public func snapshot() -> ZenSpacesSnapshot {
        assemble(SpacesPlanner.apply(pending, to: baseSet).result)
    }

    /// The server's state as last read, without the waiting edits.
    public func serverSnapshot() -> ZenSpacesSnapshot {
        assemble(baseSet)
    }

    /// Whether there is a local copy to show at all.
    public var hasRecords: Bool { !cache.records.isEmpty }

    public var pendingEdits: [PendingSpacesEdit] { pending }

    // MARK: Editing

    /// Queues an edit, saves the queue, and returns the sidebar as it will look once uploaded.
    /// An edit that cannot apply to what the phone holds now is refused at once.
    @discardableResult
    public func enqueue(_ edit: SpacesEdit) throws -> ZenSpacesSnapshot {
        let entry = PendingSpacesEdit(edit: edit, baseSyncID: cache.syncID)
        var preview = SpacesPlanner.apply(pending, to: baseSet).result
        let before = preview
        do {
            try SpacesPlanner.apply(edit, to: &preview)
            try SpacesValidator.check(from: before, to: preview)
        } catch let failure as SpacesEditFailure {
            throw SpacesEditRejected(reason: failure.reason)
        }
        pending.append(entry)
        try store.save(pending)
        spacesLog.info("queued \(edit.summary, privacy: .public); \(self.pending.count) waiting")
        return assemble(preview)
    }

    /// Forgets every waiting edit, and returns the server's state.
    @discardableResult
    public func discardPendingEdits() -> ZenSpacesSnapshot {
        pending = []
        try? store.save(pending)
        return serverSnapshot()
    }

    /// Deletes the local copy, the queue and the backups, for signing out.
    public func eraseLocalData() {
        pending = []
        cache = .empty
        store.erase()
    }

    // MARK: Syncing

    /// Reads what changed and uploads the waiting edits.
    public func sync() async throws -> SpacesSyncReport {
        try await run { try await self.perform(access: nil, dryRun: false).report }
    }

    /// Reads what changed and returns the records an upload would send, without sending them
    /// or touching the queue.
    public func dryRun() async throws -> [SpacesOutgoingRecord] {
        try await perform(access: nil, dryRun: true).outgoing
    }

    /// The same sync, on storage the caller already opened.
    func sync(using access: SpacesStorageAccess) async throws -> SpacesSyncReport {
        try await run { try await self.perform(access: access, dryRun: false).report }
    }

    /// One sync at a time: a second caller waits for the first one's result.
    private func run(_ body: @escaping @Sendable () async throws -> SpacesSyncReport) async throws -> SpacesSyncReport {
        if let inFlight { return try await inFlight.value }
        let task = Task { try await body() }
        inFlight = task
        defer { inFlight = nil }
        return try await task.value
    }

    private func perform(
        access given: SpacesStorageAccess?,
        dryRun: Bool
    ) async throws -> (report: SpacesSyncReport, outgoing: [SpacesOutgoingRecord]) {
        if let retryAt = backoff.retryAt {
            throw SyncStorageError.backoff(seconds: retryAt.timeIntervalSinceNow)
        }
        var access: SpacesStorageAccess
        if let given { access = given } else { access = try await opener() }
        access.client.backoff = backoff
        var reopened = false
        var attempt = 0

        while true {
            attempt += 1
            do {
                return try await attemptSync(access: access, dryRun: dryRun)
            } catch SyncStorageError.unauthorized where !reopened {
                // The storage token ran out. A fresh one is all it takes, once.
                reopened = true
                access = try await opener()
                access.client.backoff = backoff
                attempt -= 1
            } catch SyncStorageError.preconditionFailed where attempt < maxAttempts {
                // Another device wrote in between. Read what it wrote and replay on top.
                spacesLog.info("another device wrote first; reading again (attempt \(attempt))")
            } catch SyncStorageError.concurrentWrite where attempt < maxAttempts {
                try await Task.sleep(for: .seconds(Double(attempt)))
            } catch SyncStorageError.preconditionFailed, SyncStorageError.concurrentWrite {
                throw SpacesWriteRefusal.keptConflicting
            } catch SyncStorageError.backoff(let seconds) {
                backoff.note(seconds: seconds)
                throw SyncStorageError.backoff(seconds: seconds)
            }
        }
    }

    private func attemptSync(
        access: SpacesStorageAccess,
        dryRun: Bool
    ) async throws -> (report: SpacesSyncReport, outgoing: [SpacesOutgoingRecord]) {
        let client = access.client
        let meta = try await client.metaGlobal()
        let engine = meta?.engines["spaces"]

        // A new sync id means the collection was reset elsewhere: the local copy is void.
        if cache.syncID != engine?.syncID {
            if cache.syncID != nil { spacesLog.info("Spaces sync id changed; reading everything again") }
            cache = SpacesRecordCache(syncID: engine?.syncID, formatVersion: engine?.version)
        }
        cache.formatVersion = engine?.version

        try await refresh(client: client, keys: access.keys)

        let edits = pending
        guard !edits.isEmpty else {
            if !dryRun { try store.save(cache) }
            return (report(applied: [], dropped: [], uploaded: 0), [])
        }

        // The gate. Every edit is refused when the account's format is not the known one.
        var refusal: SpacesWriteRefusal?
        if engine == nil || meta?.declined.contains("spaces") == true {
            refusal = .spacesSyncOff
        } else if engine?.version != Self.formatVersion {
            refusal = .unsupportedFormat(engine?.version)
        } else if meta?.storageVersion != Self.storageVersion {
            refusal = .unsupportedStorage(meta?.storageVersion)
        }
        if let refusal {
            if !dryRun {
                spacesLog.error("refusing to write Spaces: \(String(describing: refusal), privacy: .public)")
                finish(removing: edits.map(\.id))
                try store.save(cache)
            }
            throw refusal
        }

        // Edits made against another sync id belong to data that no longer exists.
        let current = edits.filter { $0.baseSyncID == cache.syncID }
        var dropped = edits.filter { $0.baseSyncID != cache.syncID }
            .map { ($0, "your Spaces were reset on another device") }

        let base = baseSet
        let outcome = SpacesPlanner.apply(current, to: base)
        dropped += outcome.dropped
        let changes = outcome.result.changes(from: base)
        let outgoing = changes.cleartexts().map { SpacesOutgoingRecord(id: $0.id, cleartext: $0.body) }

        if dryRun {
            return (report(applied: outcome.applied.map(\.edit), dropped: dropped, uploaded: 0), outgoing)
        }

        var uploaded = 0
        if !changes.isEmpty {
            let bundle = access.keys.bundle(for: "spaces")
            let objects = try outgoing.map { record in
                OutgoingObject(id: record.id, payload: try bundle.encrypt(cleartext: record.cleartext.serialized()))
            }
            if limits == nil { limits = try await client.configuration() }
            try store.backup(before: base, changes: changes, collectionModified: cache.collectionModified)
            let modified = try await client.post(
                "spaces",
                records: objects,
                unmodifiedSince: cache.collectionModified ?? 0,
                limits: limits ?? SyncServerLimits()
            )
            for (id, body) in changes.records {
                if let body {
                    cache.records[id] = SpacesRawRecord(id: id, body: body, modified: modified)
                } else {
                    cache.records[id] = nil
                }
            }
            cache.collectionModified = modified
            uploaded = objects.count
        }

        for (edit, reason) in dropped {
            spacesLog.info("dropped \(edit.edit.summary, privacy: .public): \(reason, privacy: .public)")
        }
        spacesLog.info("uploaded \(uploaded) Spaces records for \(outcome.applied.count) edits")
        finish(removing: (outcome.applied + dropped.map(\.0)).map(\.id))
        try store.save(cache)
        return (report(applied: outcome.applied.map(\.edit), dropped: dropped, uploaded: uploaded), [])
    }

    /// Fetches the records changed since the last read and merges them into the local copy.
    private func refresh(client: SyncStorageClient, keys: CollectionKeys) async throws {
        let known = cache.collectionModified
        var fetched = try await client.fetch("spaces", keys: keys, newer: known)
        if !fetched.exists || (known != nil && fetched.lastModified < known!) {
            // The collection went away or went back in time: it was wiped. Start over.
            cache.records = [:]
            if fetched.exists, known != nil {
                fetched = try await client.fetch("spaces", keys: keys, newer: nil)
            }
        } else if known == nil {
            cache.records = [:]
        }
        var merged = 0
        for record in fetched.records {
            guard let cleartext = record.cleartext,
                  let body = try? JSONValue.parse(cleartext),
                  body["id"]?.string == record.id
            else { continue }
            merged += 1
            if body["deleted"]?.bool == true {
                cache.records[record.id] = nil
            } else {
                cache.records[record.id] = SpacesRawRecord(id: record.id, body: body, modified: record.modified)
            }
        }
        cache.collectionModified = fetched.exists ? fetched.lastModified : 0
        spacesLog.info("read \(merged) changed Spaces records; \(self.cache.records.count) held")
    }

    private func finish(removing ids: [UUID]) {
        let done = Set(ids)
        pending.removeAll { done.contains($0.id) }
        try? store.save(pending)
    }

    // MARK: Helpers

    private var baseSet: SpacesRecordSet {
        SpacesRecordSet(raw: cache.records.values)
    }

    private func assemble(_ set: SpacesRecordSet) -> ZenSpacesSnapshot {
        ZenSpacesAssembler.assemble(raw: set.records.keys.sorted().compactMap { set.records[$0] }, formatVersion: cache.formatVersion)
    }

    private func report(applied: [SpacesEdit], dropped: [(PendingSpacesEdit, String)], uploaded: Int) -> SpacesSyncReport {
        SpacesSyncReport(
            snapshot: snapshot(),
            applied: applied,
            dropped: dropped.map { DroppedSpacesEdit(edit: $0.0.edit, reason: $0.1) },
            uploadedRecords: uploaded,
            pendingEdits: pending.count
        )
    }

    /// For tests: the local copy of one record.
    func cachedRecord(_ id: String) -> JSONValue? { cache.records[id]?.body }
    func cachedSyncID() -> String? { cache.syncID }
}

/// An edit refused before it was queued, because it cannot apply to what the phone holds.
public struct SpacesEditRejected: Error, Equatable, Sendable, LocalizedError {
    public let reason: String
    public var errorDescription: String? { "That can’t be changed: \(reason)." }
}
