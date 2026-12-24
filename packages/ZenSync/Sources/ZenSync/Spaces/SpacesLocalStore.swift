import Foundation

/// The phone's copy of the `spaces` collection: every record exactly as decrypted, the sync id
/// it belongs to, and the collection time it was read at.
struct SpacesRecordCache: Codable, Sendable, Equatable {
    var syncID: String?
    var formatVersion: Int?
    /// The collection's time at the last read or write. Nil before the first read.
    var collectionModified: Double?
    var records: [String: SpacesRawRecord] = [:]

    static let empty = SpacesRecordCache()
}

/// Files the Spaces engine keeps on the phone. All of them are written with complete file
/// protection and kept out of device backups; none of them is ever uploaded.
struct SpacesLocalStore: Sendable {
    let directory: URL
    /// How many pre-write backups are kept.
    var backupLimit = 20

    private var cacheURL: URL { directory.appendingPathComponent("spaces-records.json") }
    private var pendingURL: URL { directory.appendingPathComponent("spaces-pending-edits.json") }
    var backupsURL: URL { directory.appendingPathComponent("backups", isDirectory: true) }

    func loadCache() -> SpacesRecordCache {
        guard let data = try? Data(contentsOf: cacheURL),
              let cache = try? JSONDecoder().decode(SpacesRecordCache.self, from: data)
        else { return .empty }
        return cache
    }

    func save(_ cache: SpacesRecordCache) throws {
        try write(JSONEncoder().encode(cache), to: cacheURL)
    }

    func loadPending() -> [PendingSpacesEdit] {
        guard let data = try? Data(contentsOf: pendingURL),
              let pending = try? JSONDecoder().decode([PendingSpacesEdit].self, from: data)
        else { return [] }
        return pending
    }

    func save(_ pending: [PendingSpacesEdit]) throws {
        if pending.isEmpty {
            try? FileManager.default.removeItem(at: pendingURL)
        } else {
            try write(JSONEncoder().encode(pending), to: pendingURL)
        }
    }

    /// Keeps what an upload is about to replace: each record's body before and after, so a bad
    /// write can be undone by hand. The oldest backups are deleted past `backupLimit`.
    func backup(before: SpacesRecordSet, changes: SpacesChangeSet, collectionModified: Double?) throws {
        struct Entry: Encodable {
            let id: String
            let before: JSONValue?
            let after: JSONValue?
        }
        struct Backup: Encodable {
            let takenAt: Date
            let collectionModified: Double?
            let records: [Entry]
        }
        let entries = changes.records.keys.sorted().map { id in
            Entry(id: id, before: before.records[id], after: changes.records[id] ?? nil)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(Backup(takenAt: Date(), collectionModified: collectionModified, records: entries))
        let stamp = Int64(Date().timeIntervalSince1970 * 1000)
        try write(data, to: backupsURL.appendingPathComponent("before-\(stamp).json"))
        pruneBackups()
    }

    func backups() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: backupsURL.path)) ?? []
        return names.filter { $0.hasPrefix("before-") && $0.hasSuffix(".json") }
            .sorted { stamp($0) < stamp($1) }
            .map { backupsURL.appendingPathComponent($0) }
    }

    func erase() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func pruneBackups() {
        let all = backups()
        for url in all.dropLast(backupLimit) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func stamp(_ name: String) -> Int64 {
        Int64(name.dropFirst("before-".count).dropLast(".json".count)) ?? 0
    }

    private func write(_ data: Data, to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
