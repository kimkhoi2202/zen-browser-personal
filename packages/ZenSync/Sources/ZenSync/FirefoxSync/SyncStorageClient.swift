import Foundation
import os

/// Names and counts only, never what a record says: enough to tell "nothing was synced" from
/// "something was synced that this app could not read".
private let syncLog = Logger(subsystem: "zen-mobile.sync", category: "storage")

/// What the token server hands back: which storage node holds the account, and a temporary
/// Hawk identity for it.
struct SyncNodeToken: Decodable, Sendable {
    let id: String
    let key: String
    let apiEndpoint: String
    let duration: Int

    private enum CodingKeys: String, CodingKey {
        case id, key, duration
        case apiEndpoint = "api_endpoint"
    }
}

enum TokenServer {
    static func token(
        accessToken: String,
        keyID: String,
        config: MozillaAccountConfig,
        session: URLSession
    ) async throws -> SyncNodeToken {
        var request = URLRequest(url: config.tokenServer)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(keyID, forHTTPHeaderField: "X-KeyID")
        let (data, response) = try await HTTP.send(request, session: session)
        try HTTP.requireSuccess(data, response)
        return try JSONDecoder().decode(SyncNodeToken.self, from: data)
    }
}

/// Access to one account's Firefox Sync storage node.
///
/// Every collection is read here. The only collection ever written is `spaces`, through
/// `SpacesSyncEngine`, and only with `POST`: this type has no way to send `DELETE` or `PUT`,
/// and nothing here can write `meta/global` or `crypto/keys`.
struct SyncStorageClient: Sendable {
    let token: SyncNodeToken
    let session: URLSession
    /// Shared with the caller, so a back-off the server asks for outlives this client.
    var backoff = SyncBackoff()

    struct StoredObject: Decodable {
        let id: String
        let payload: String
        let modified: Double?
    }

    /// Collection name to last-modified time. Also tells us which collections exist at all.
    func collectionTimestamps() async throws -> [String: Double] {
        let (data, response) = try await get("info/collections")
        try HTTP.requireSuccess(data, response)
        let timestamps = try JSONDecoder().decode([String: Double].self, from: data)
        syncLog.info("collections on the account: \(timestamps.keys.sorted().joined(separator: ", "), privacy: .public)")
        return timestamps
    }

    /// The version each engine last wrote with, from the unencrypted `meta/global` record.
    func engineVersions() async throws -> [String: Int] {
        (try await metaGlobal())?.engines.compactMapValues(\.version) ?? [:]
    }

    /// The account's `meta/global` record, or nil when nothing has ever synced. Read only.
    func metaGlobal() async throws -> MetaGlobal? {
        let (data, response) = try await get("storage/meta/global")
        if response.statusCode == 404 { return nil }
        try HTTP.requireSuccess(data, response)
        let object = try JSONDecoder().decode(StoredObject.self, from: data)
        return try JSONDecoder().decode(MetaGlobal.self, from: Data(object.payload.utf8))
    }

    /// What the server accepts in one upload. A server too old to say gets Firefox's defaults.
    func configuration() async throws -> SyncServerLimits {
        let (data, response) = try await get("info/configuration")
        if response.statusCode == 404 { return SyncServerLimits() }
        try check(data, response)
        return (try? JSONDecoder().decode(SyncServerLimits.self, from: data)) ?? SyncServerLimits()
    }

    func collectionKeys(using accountKeys: SyncKeyBundle) async throws -> CollectionKeys {
        let (data, response) = try await get("storage/crypto/keys")
        try HTTP.requireSuccess(data, response)
        let object = try JSONDecoder().decode(StoredObject.self, from: data)
        return try CollectionKeys(cleartext: accountKeys.decrypt(payload: object.payload))
    }

    /// Every record in a collection, decrypted. A collection that does not exist is empty, and a
    /// single unreadable record is skipped rather than failing the whole read.
    func records(in collection: String, keys: CollectionKeys) async throws -> [Data] {
        try await fetch(collection, keys: keys, newer: nil).records.compactMap(\.cleartext)
    }

    /// The records changed after `newer` (all of them when nil), each with its server time.
    /// Pages are pinned to the first page's time, so a write by another device halfway through
    /// fails the read with `.preconditionFailed` instead of mixing two states.
    func fetch(_ collection: String, keys: CollectionKeys, newer: Double?) async throws -> CollectionFetch {
        let bundle = keys.bundle(for: collection)
        var result = CollectionFetch(records: [], lastModified: 0, exists: true)
        var stored = 0
        var offset: String?
        var pinned: Double?
        repeat {
            var query = [URLQueryItem(name: "full", value: "1")]
            if let newer { query.append(URLQueryItem(name: "newer", value: SyncTime.format(newer))) }
            if let offset { query.append(URLQueryItem(name: "offset", value: offset)) }
            var headers: [String: String] = [:]
            if let pinned { headers["X-If-Unmodified-Since"] = SyncTime.format(pinned) }
            let (data, response) = try await send("GET", "storage/\(collection)", query: query, headers: headers)
            if response.statusCode == 404 {
                syncLog.info("\(collection, privacy: .public): not on the account")
                return CollectionFetch(records: [], lastModified: 0, exists: false)
            }
            try check(data, response)
            let modified = SyncTime.parse(response.value(forHTTPHeaderField: "X-Last-Modified")) ?? 0
            if pinned == nil {
                pinned = modified
                result.lastModified = modified
            }
            for object in try JSONDecoder().decode([StoredObject].self, from: data) {
                stored += 1
                result.records.append(FetchedRecord(
                    id: object.id,
                    cleartext: try? bundle.decrypt(payload: object.payload),
                    modified: object.modified ?? modified
                ))
            }
            offset = response.value(forHTTPHeaderField: "X-Weave-Next-Offset")
        } while offset != nil
        let readable = result.records.filter { $0.cleartext != nil }.count
        syncLog.info("\(collection, privacy: .public): \(stored) stored, \(readable) readable")
        return result
    }

    /// Uploads `records` to `collection` as one atomic batch, split into as many requests as the
    /// server's limits need. Fails with `.preconditionFailed` when anyone else wrote to the
    /// collection after `unmodifiedSince`. Returns the collection's new time.
    func post(
        _ collection: String,
        records: [OutgoingObject],
        unmodifiedSince: Double,
        limits: SyncServerLimits
    ) async throws -> Double {
        let chunks = try Self.chunk(records, limits: limits)
        guard !chunks.isEmpty else { return unmodifiedSince }
        var batchID: String?
        var since = unmodifiedSince
        var lastModified = unmodifiedSince
        for (index, chunk) in chunks.enumerated() {
            let isLast = index == chunks.count - 1
            var query = [URLQueryItem(name: "batch", value: batchID ?? "true")]
            if isLast { query.append(URLQueryItem(name: "commit", value: "true")) }
            let body = try JSONEncoder().encode(chunk)
            let (data, response) = try await send(
                "POST",
                "storage/\(collection)",
                query: query,
                headers: ["X-If-Unmodified-Since": SyncTime.format(since), "Content-Type": "application/json"],
                body: body
            )
            try check(data, response)
            let result = (try? JSONDecoder().decode(PostResult.self, from: data)) ?? PostResult()
            let failed = (result.failed ?? [:]).keys.sorted()
            guard failed.isEmpty else {
                // Before the commit nothing is visible yet, and an uncommitted batch expires on
                // its own, so stopping here leaves the server as it was.
                syncLog.error("\(collection, privacy: .public): server refused \(failed.count) records")
                throw SyncStorageError.recordsRejected(failed)
            }
            if let modified = SyncTime.parse(response.value(forHTTPHeaderField: "X-Last-Modified")) ?? result.modified {
                lastModified = modified
            }
            if let batch = result.batch {
                batchID = batch
            } else if !isLast {
                // A server without batches applied this part already; the next must follow it.
                since = lastModified
            }
        }
        syncLog.info("\(collection, privacy: .public): wrote \(records.count) records in \(chunks.count) requests")
        return lastModified
    }

    /// Splits records so no request breaks the server's per-request limits, and refuses an
    /// upload that would break the per-batch ones.
    static func chunk(_ records: [OutgoingObject], limits: SyncServerLimits) throws -> [[OutgoingObject]] {
        var chunks: [[OutgoingObject]] = []
        var current: [OutgoingObject] = []
        var currentBytes = 2 // the array's brackets
        var totalBytes = 0
        for record in records {
            let size = try JSONEncoder().encode(record).count
            guard record.payload.utf8.count <= limits.maxRecordPayloadBytes, size + 2 <= limits.maxPostBytes else {
                throw SyncStorageError.tooLarge(record.id)
            }
            totalBytes += record.payload.utf8.count
            let separator = current.isEmpty ? 0 : 1
            if !current.isEmpty,
               current.count + 1 > limits.maxPostRecords
                || currentBytes + separator + size > min(limits.maxPostBytes, limits.maxRequestBytes) {
                chunks.append(current)
                current = []
                currentBytes = 2
            }
            current.append(record)
            currentBytes += (current.count == 1 ? 0 : 1) + size
        }
        if !current.isEmpty { chunks.append(current) }
        guard records.count <= limits.maxTotalRecords, totalBytes <= limits.maxTotalBytes else {
            throw SyncStorageError.tooLarge("the upload")
        }
        return chunks
    }

    // MARK: Requests

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> (Data, HTTPURLResponse) {
        try await send("GET", path, query: query)
    }

    private func send(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        // Only reads and uploads. Deletions travel as encrypted tombstone records.
        precondition(method == "GET" || method == "POST", "Sync storage is only read and appended to")
        guard var components = URLComponents(string: "\(token.apiEndpoint)/\(path)") else {
            throw ZenSyncError.malformed("the storage node address is invalid")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else {
            throw ZenSyncError.malformed("the storage request address is invalid")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue(
            Hawk.authorizationHeader(id: token.id, key: token.key, method: method, url: url),
            forHTTPHeaderField: "Authorization"
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await HTTP.send(request, session: session)
        backoff.note(response)
        return (data, response)
    }

    /// Turns the statuses a writer must tell apart into typed errors.
    private func check(_ data: Data, _ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 200..<300:
            return
        case 401:
            throw SyncStorageError.unauthorized
        case 409:
            throw SyncStorageError.concurrentWrite
        case 412:
            throw SyncStorageError.preconditionFailed
        case 429, 503:
            let seconds = Double(response.value(forHTTPHeaderField: "Retry-After") ?? "")
                ?? Double(response.value(forHTTPHeaderField: "X-Weave-Backoff") ?? "")
                ?? 60
            throw SyncStorageError.backoff(seconds: seconds)
        default:
            throw SyncStorageError.http(status: response.statusCode)
        }
    }

    private struct PostResult: Decodable {
        var batch: String?
        var modified: Double?
        var failed: [String: JSONValue]?
    }
}

/// One stored object as the server holds it: an id and an encrypted payload.
struct OutgoingObject: Encodable, Sendable, Equatable {
    let id: String
    let payload: String
}

struct FetchedRecord: Sendable {
    let id: String
    /// Nil when the record could not be decrypted.
    let cleartext: Data?
    let modified: Double
}

struct CollectionFetch: Sendable {
    var records: [FetchedRecord]
    /// The collection's time when the read started, for `X-If-Unmodified-Since`.
    var lastModified: Double
    var exists: Bool
}

/// The unencrypted record that says which engines the account syncs and in which format.
struct MetaGlobal: Decodable, Sendable {
    struct Engine: Decodable, Sendable {
        let version: Int?
        let syncID: String?
    }

    let storageVersion: Int?
    let syncID: String?
    let engines: [String: Engine]
    let declined: [String]

    private enum CodingKeys: String, CodingKey {
        case storageVersion, syncID, engines, declined
    }

    init(storageVersion: Int?, syncID: String?, engines: [String: Engine], declined: [String]) {
        self.storageVersion = storageVersion
        self.syncID = syncID
        self.engines = engines
        self.declined = declined
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        storageVersion = try? container.decode(Int.self, forKey: .storageVersion)
        syncID = try? container.decode(String.self, forKey: .syncID)
        engines = (try? container.decode([String: Engine].self, forKey: .engines)) ?? [:]
        declined = (try? container.decode([String].self, forKey: .declined)) ?? []
    }
}

/// The server's upload limits, from `info/configuration`.
public struct SyncServerLimits: Decodable, Sendable, Equatable {
    public var maxPostRecords = 100
    public var maxPostBytes = 2_097_152
    public var maxTotalRecords = 10_000
    public var maxTotalBytes = 104_857_600
    public var maxRecordPayloadBytes = 2_097_152
    public var maxRequestBytes = 2_101_248

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case maxPostRecords = "max_post_records"
        case maxPostBytes = "max_post_bytes"
        case maxTotalRecords = "max_total_records"
        case maxTotalBytes = "max_total_bytes"
        case maxRecordPayloadBytes = "max_record_payload_bytes"
        case maxRequestBytes = "max_request_bytes"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SyncServerLimits()
        func read(_ key: CodingKeys, _ fallback: Int) -> Int {
            (try? container.decode(Int.self, forKey: key)).flatMap { $0 > 0 ? $0 : nil } ?? fallback
        }
        maxPostRecords = read(.maxPostRecords, defaults.maxPostRecords)
        maxPostBytes = read(.maxPostBytes, defaults.maxPostBytes)
        maxTotalRecords = read(.maxTotalRecords, defaults.maxTotalRecords)
        maxTotalBytes = read(.maxTotalBytes, defaults.maxTotalBytes)
        maxRecordPayloadBytes = read(.maxRecordPayloadBytes, defaults.maxRecordPayloadBytes)
        maxRequestBytes = read(.maxRequestBytes, defaults.maxRequestBytes)
    }
}

/// What can go wrong talking to a storage node, in the terms a writer acts on.
public enum SyncStorageError: Error, Equatable, Sendable, LocalizedError {
    /// 412: someone wrote to the collection since we read it.
    case preconditionFailed
    /// 409: another client is writing at this moment.
    case concurrentWrite
    /// 401: the storage token expired. A new one fixes it.
    case unauthorized
    /// 503, 429 or `X-Weave-Backoff`: the server asked for quiet.
    case backoff(seconds: Double)
    /// The server would not store these records.
    case recordsRejected([String])
    case tooLarge(String)
    case http(status: Int)

    public var errorDescription: String? {
        switch self {
        case .preconditionFailed: "Your sidebar changed on another device while saving."
        case .concurrentWrite: "Another device was saving at the same time."
        case .unauthorized: "The sync server sign-in expired."
        case .backoff: "The sync server is busy. Your change is kept and saved later."
        case .recordsRejected: "The sync server refused part of the change."
        case .tooLarge: "The change is larger than the sync server accepts."
        case .http(let status): "The sync server answered with status \(status)."
        }
    }
}

/// Remembers the longest back-off any response asked for. A reference, shared by every copy
/// of the client, so a header seen on a read still holds for the write that follows.
final class SyncBackoff: @unchecked Sendable {
    private let lock = NSLock()
    private var until: Date?

    var retryAt: Date? {
        lock.withLock { until.flatMap { $0 > Date() ? $0 : nil } }
    }

    func note(_ response: HTTPURLResponse) {
        let header = response.value(forHTTPHeaderField: "X-Weave-Backoff")
            ?? (response.statusCode == 503 ? response.value(forHTTPHeaderField: "Retry-After") : nil)
        guard let header, let seconds = Double(header), seconds > 0 else { return }
        note(seconds: seconds)
    }

    func note(seconds: Double) {
        let next = Date().addingTimeInterval(seconds)
        lock.withLock {
            if until.map({ next > $0 }) ?? true { until = next }
        }
    }
}

/// Sync times are seconds with two decimals, and travel as text.
enum SyncTime {
    static func format(_ time: Double) -> String {
        String(format: "%.2f", time)
    }

    static func parse(_ text: String?) -> Double? {
        text.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    }
}
