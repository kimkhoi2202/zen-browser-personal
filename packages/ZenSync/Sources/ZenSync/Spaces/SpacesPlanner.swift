import Foundation

/// A decrypted `spaces` record exactly as the server holds it, unknown fields and all.
public struct SpacesRawRecord: Codable, Sendable, Hashable {
    public var id: String
    /// The whole cleartext: `{"id", "kind", "data"}`.
    public var body: JSONValue
    /// The server's time for the record.
    public var modified: Double

    public init(id: String, body: JSONValue, modified: Double) {
        self.id = id
        self.body = body
        self.modified = modified
    }
}

/// The record kinds desktop Zen writes (`ZenSpacesSyncModel.RECORD_KINDS`).
enum SpacesKind {
    static let container = "container"
    static let space = "space"
    static let tab = "tab"
    static let folder = "folder"
    static let split = "split"
    static let layout = "layout"
    /// `ZenSpacesSyncModel.LAYOUT_RECORD_ID`
    static let layoutID = "layout"
}

/// What an upload would change: new bodies for records, and ids to tombstone.
struct SpacesChangeSet: Sendable, Equatable {
    /// Every record the upload writes, keyed by id. Nil means a tombstone.
    var records: [String: JSONValue?]

    var isEmpty: Bool { records.isEmpty }

    /// The cleartext each record is uploaded as. A tombstone is `{"id", "deleted": true}`, which
    /// is what desktop's `CryptoWrapper` writes and expects.
    func cleartexts() -> [(id: String, body: JSONValue)] {
        records.keys.sorted().map { id in
            (id, records[id]! ?? .object(["id": .string(id), "deleted": .bool(true)]))
        }
    }
}

/// The live records of the collection, keyed by id, with helpers that know how desktop
/// relates them. Tombstoned records are simply absent.
struct SpacesRecordSet: Sendable, Equatable {
    var records: [String: JSONValue]

    init(records: [String: JSONValue]) {
        self.records = records
    }

    init(raw: some Sequence<SpacesRawRecord>) {
        var records: [String: JSONValue] = [:]
        for record in raw where record.body["deleted"]?.bool != true {
            records[record.id] = record.body
        }
        self.records = records
    }

    func kind(_ id: String) -> String? { records[id]?["kind"]?.string }
    func data(_ id: String) -> JSONValue? { records[id]?["data"] }
    func field(_ id: String, _ key: String) -> JSONValue? { records[id]?["data"]?[key] }

    func ids(ofKind kind: String) -> [String] {
        records.keys.filter { self.kind($0) == kind }.sorted()
    }

    /// Changes one field of a record's data and leaves every other field alone.
    mutating func set(_ id: String, _ key: String, _ value: JSONValue) {
        guard var body = records[id], var data = body["data"], data.object != nil else { return }
        data[key] = value
        body["data"] = data
        records[id] = body
    }

    /// What differs from `base`: records added or changed, and records that are gone.
    func changes(from base: SpacesRecordSet) -> SpacesChangeSet {
        var changes: [String: JSONValue?] = [:]
        for (id, body) in records where base.records[id] != body {
            changes[id] = .some(body)
        }
        for id in base.records.keys where records[id] == nil {
            changes[id] = .some(nil)
        }
        return SpacesChangeSet(records: changes)
    }

    // MARK: Containment

    /// Spaces and folders, the records that list children.
    var parents: [String] {
        records.keys.filter { kind($0) == SpacesKind.space || kind($0) == SpacesKind.folder }.sorted()
    }

    func children(_ parentID: String) -> [String] {
        field(parentID, "children")?.strings ?? []
    }

    mutating func setChildren(_ parentID: String, _ children: [String]) {
        set(parentID, "children", .strings(children))
    }

    /// The Space or folder that lists `id` as a child.
    func parent(of id: String) -> String? {
        parents.first { children($0).contains(id) }
    }

    /// Takes `id` out of every children list, which also mends a record desktop listed twice.
    mutating func removeFromParents(_ id: String) {
        for parent in parents where children(parent).contains(id) {
            setChildren(parent, children(parent).filter { $0 != id })
        }
    }

    /// Whether a row sits in the pinned part of a Space. Folders only exist there.
    func isPinnedItem(_ id: String) -> Bool {
        switch kind(id) {
        case SpacesKind.tab: field(id, "pinned")?.bool == true || field(id, "essential")?.bool == true
        case SpacesKind.folder: true
        case SpacesKind.split: field(id, "pinned")?.bool == true
        default: false
        }
    }

    /// Puts `id` after the last pinned row of a Space, where desktop adds a new pinned tab.
    mutating func insertAtPinnedEnd(_ id: String, space spaceID: String) {
        var list = children(spaceID).filter { $0 != id }
        let index = (list.lastIndex(where: isPinnedItem).map { $0 + 1 }) ?? 0
        list.insert(id, at: index)
        setChildren(spaceID, list)
    }

    mutating func append(_ id: String, to parentID: String) {
        setChildren(parentID, children(parentID).filter { $0 != id } + [id])
    }

    /// The split view a tab belongs to, if any.
    func split(containing tabID: String) -> String? {
        ids(ofKind: SpacesKind.split).first { field($0, "tabs")?.strings.contains(tabID) == true }
    }

    /// Everything inside a folder, however deep: by its children lists and by the records that
    /// name it as their folder, so neither a stale list nor a stale reference hides anything.
    func descendants(of folderID: String) -> [String] {
        var found: [String] = []
        var seen: Set<String> = [folderID]
        var queue = [folderID]
        while let current = queue.popLast() {
            var inside = children(current)
            for id in records.keys.sorted() {
                let data = data(id)
                if data?["folderId"]?.string == current || data?["parentFolderId"]?.string == current {
                    inside.append(id)
                }
            }
            if kind(current) == SpacesKind.split {
                inside += field(current, "tabs")?.strings ?? []
            }
            for id in inside where records[id] != nil && seen.insert(id).inserted {
                found.append(id)
                queue.append(id)
            }
        }
        return found
    }

    // MARK: Layout

    /// Essentials by container (`"default"` for none), from the layout record.
    var essentialGroups: [String: [String]] {
        (field(SpacesKind.layoutID, "essentials")?.object ?? [:]).mapValues(\.strings)
    }

    mutating func setEssentialGroups(_ groups: [String: [String]]) {
        guard records[SpacesKind.layoutID] != nil else { return }
        let current = field(SpacesKind.layoutID, "essentials")?.object ?? [:]
        var next = current
        for (key, ids) in groups { next[key] = .strings(ids) }
        // Keep a group desktop wrote even when it empties, as desktop drops empty ones itself.
        for key in current.keys where groups[key] == nil { next[key] = nil }
        set(SpacesKind.layoutID, "essentials", .object(next))
    }

    mutating func removeFromEssentials(_ tabID: String) {
        var groups = essentialGroups
        var changed = false
        for (key, ids) in groups where ids.contains(tabID) {
            let rest = ids.filter { $0 != tabID }
            if rest.isEmpty { groups[key] = nil } else { groups[key] = rest }
            changed = true
        }
        if changed { setEssentialGroups(groups) }
    }
}

/// Why an edit could not be made.
struct SpacesEditFailure: Error, Equatable {
    let reason: String
    init(_ reason: String) { self.reason = reason }
}

/// Turns edits into records against the current server state, one at a time, keeping the
/// ones that still make sense and setting aside the ones that do not.
enum SpacesPlanner {
    struct Outcome {
        var result: SpacesRecordSet
        var applied: [PendingSpacesEdit]
        var dropped: [(PendingSpacesEdit, String)]
    }

    static func apply(_ edits: [PendingSpacesEdit], to base: SpacesRecordSet) -> Outcome {
        var current = base
        var applied: [PendingSpacesEdit] = []
        var dropped: [(PendingSpacesEdit, String)] = []
        for pending in edits {
            var next = current
            do {
                try apply(pending.edit, to: &next)
                try SpacesValidator.check(from: current, to: next)
                current = next
                applied.append(pending)
            } catch let failure as SpacesEditFailure {
                dropped.append((pending, failure.reason))
            } catch {
                dropped.append((pending, "it could not be applied"))
            }
        }
        return Outcome(result: current, applied: applied, dropped: dropped)
    }

    // MARK: One edit

    static func apply(_ edit: SpacesEdit, to set: inout SpacesRecordSet) throws {
        switch edit {
        case .renameSpace(let spaceID, let name):
            try require(set, spaceID, SpacesKind.space, "the Space")
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw SpacesEditFailure("a Space needs a name") }
            set.set(spaceID, "name", .string(name))

        case .setSpaceIcon(let spaceID, let icon):
            try require(set, spaceID, SpacesKind.space, "the Space")
            let icon = icon?.trimmingCharacters(in: .whitespacesAndNewlines)
            set.set(spaceID, "icon", icon.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null)

        case .moveSpace(let spaceID, let afterSpaceID):
            try require(set, spaceID, SpacesKind.space, "the Space")
            guard set.records[SpacesKind.layoutID] != nil else {
                throw SpacesEditFailure("your computer has not synced its Space order yet")
            }
            var order = set.field(SpacesKind.layoutID, "spaces")?.strings ?? []
            try reorder(&order, moving: spaceID, after: afterSpaceID)
            set.set(SpacesKind.layoutID, "spaces", .strings(order))

        case .renameTab(let tabID, let label):
            try require(set, tabID, SpacesKind.tab, "the tab")
            let label = label?.trimmingCharacters(in: .whitespacesAndNewlines)
            // Desktop clears its own label with `zenStaticLabel = undefined`; null is how its
            // projection writes that (`ZenSpacesSyncModel.#projectTabs`).
            set.set(tabID, "staticLabel", label.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null)

        case .renameFolder(let folderID, let name):
            try require(set, folderID, SpacesKind.folder, "the folder")
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            // Desktop ignores an empty name (`#applyFolders`: `data.name && ...`).
            guard !name.isEmpty else { throw SpacesEditFailure("a folder needs a name") }
            set.set(folderID, "name", .string(name))

        case .movePinned(let itemID, let parentID, let afterID):
            guard set.records[itemID] != nil else { throw SpacesEditFailure("it was closed on another device") }
            guard set.parent(of: itemID) == parentID else {
                throw SpacesEditFailure("it was moved on another device")
            }
            guard set.isPinnedItem(itemID) else { throw SpacesEditFailure("only pinned tabs can be reordered") }
            var list = set.children(parentID)
            try reorder(&list, moving: itemID, after: afterID)
            set.setChildren(parentID, list)

        case .moveEssential(let tabID, let afterID):
            try require(set, tabID, SpacesKind.tab, "the Essential")
            var groups = set.essentialGroups
            guard let key = groups.first(where: { $0.value.contains(tabID) })?.key else {
                throw SpacesEditFailure("it is no longer an Essential")
            }
            var list = groups[key] ?? []
            try reorder(&list, moving: tabID, after: afterID)
            groups[key] = list
            set.setEssentialGroups(groups)

        case .moveToSpace(let itemID, let spaceID):
            try require(set, spaceID, SpacesKind.space, "the Space")
            switch set.kind(itemID) {
            case SpacesKind.tab:
                try requireMovableTab(set, itemID)
                set.set(itemID, "workspaceUuid", .string(spaceID))
                set.set(itemID, "folderId", .null)
            case SpacesKind.folder:
                set.set(itemID, "workspaceUuid", .string(spaceID))
                set.set(itemID, "parentFolderId", .null)
                // Desktop moves a folder's contents with it (`changeFolderToSpace`) and then
                // projects each of them in the new Space, so say so in their records too.
                for inner in set.descendants(of: itemID) where set.data(inner)?["workspaceUuid"] != nil {
                    if set.field(inner, "essential")?.bool == true { continue }
                    set.set(inner, "workspaceUuid", .string(spaceID))
                }
            case nil:
                throw SpacesEditFailure("it was closed on another device")
            default:
                throw SpacesEditFailure("only pinned tabs and folders can move between Spaces")
            }
            set.removeFromParents(itemID)
            set.insertAtPinnedEnd(itemID, space: spaceID)

        case .moveToFolder(let tabID, let folderID):
            try requireMovableTab(set, tabID)
            try require(set, folderID, SpacesKind.folder, "the folder")
            // A live folder's tabs come from its feed on the computer.
            guard set.field(folderID, "live")?.object == nil else {
                throw SpacesEditFailure("live folders fill themselves")
            }
            guard let spaceID = set.field(folderID, "workspaceUuid")?.string, set.kind(spaceID) == SpacesKind.space else {
                throw SpacesEditFailure("the folder has no Space")
            }
            set.set(tabID, "folderId", .string(folderID))
            set.set(tabID, "workspaceUuid", .string(spaceID))
            set.removeFromParents(tabID)
            set.append(tabID, to: folderID)

        case .setEssential(let tabID, let isEssential, let spaceID):
            try require(set, tabID, SpacesKind.tab, "the tab")
            if let split = set.split(containing: tabID), set.records[split] != nil {
                throw SpacesEditFailure("it is part of a split view")
            }
            let isEssentialNow = set.field(tabID, "essential")?.bool == true
            guard isEssential != isEssentialNow else { return }
            if isEssential {
                // What desktop projects for an Essential (`#projectTabs`): pinned, in no Space and
                // no folder, listed under its container in the layout.
                set.set(tabID, "essential", .bool(true))
                set.set(tabID, "pinned", .bool(true))
                set.set(tabID, "workspaceUuid", .null)
                set.set(tabID, "folderId", .null)
                set.removeFromParents(tabID)
                let key = set.field(tabID, "containerGuid")?.string ?? "default"
                var groups = set.essentialGroups
                groups[key, default: []].removeAll { $0 == tabID }
                groups[key, default: []].append(tabID)
                set.setEssentialGroups(groups)
            } else {
                try require(set, spaceID, SpacesKind.space, "the Space")
                // Desktop keeps it pinned and puts it first in the Space
                // (`removeEssentials(tab, false)` prepends it to the pinned tabs).
                set.set(tabID, "essential", .bool(false))
                set.set(tabID, "pinned", .bool(true))
                set.set(tabID, "workspaceUuid", .string(spaceID))
                set.set(tabID, "folderId", .null)
                set.removeFromEssentials(tabID)
                set.removeFromParents(tabID)
                set.setChildren(spaceID, [tabID] + set.children(spaceID))
            }

        case .createPinnedTab(let tabID, let url, let title, let spaceID, let folderID):
            guard set.records[tabID] == nil else { return } // already uploaded
            try require(set, spaceID, SpacesKind.space, "the Space")
            guard let address = URL(string: url), let scheme = address.scheme?.lowercased(),
                  scheme == "http" || scheme == "https"
            else { throw SpacesEditFailure("only web addresses can be pinned") }
            var spaceForTab = spaceID
            if let folderID {
                try require(set, folderID, SpacesKind.folder, "the folder")
                guard set.field(folderID, "live")?.object == nil else {
                    throw SpacesEditFailure("live folders fill themselves")
                }
                spaceForTab = set.field(folderID, "workspaceUuid")?.string ?? spaceID
            }
            // A tab opened in a Space takes the Space's container, as on desktop.
            let container = set.field(spaceForTab, "containerGuid")?.string
            // Exactly the fields desktop projects for a pinned tab (`#projectTabs`), so desktop
            // reproduces the record as sent and has no reason to upload its own version.
            set.records[tabID] = .object([
                "id": .string(tabID),
                "kind": .string(SpacesKind.tab),
                "data": .object([
                    "tabId": .string(tabID),
                    "url": .string(url),
                    "title": .string(title),
                    "icon": .string(""),
                    "containerGuid": .optional(container),
                    "essential": .bool(false),
                    "pinned": .bool(true),
                    "workspaceUuid": .string(spaceForTab),
                    "folderId": .optional(folderID),
                    "staticLabel": .null,
                    "hasStaticIcon": .bool(false),
                    "defaultContainer": .bool(container != nil),
                ]),
            ])
            if let folderID {
                set.append(tabID, to: folderID)
            } else {
                set.insertAtPinnedEnd(tabID, space: spaceID)
            }

        case .createFolder(let folderID, let name, let spaceID):
            guard set.records[folderID] == nil else { return }
            try require(set, spaceID, SpacesKind.space, "the Space")
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw SpacesEditFailure("a folder needs a name") }
            // The fields of desktop's folder projection (`#projectFolders`).
            set.records[folderID] = .object([
                "id": .string(folderID),
                "kind": .string(SpacesKind.folder),
                "data": .object([
                    "folderId": .string(folderID),
                    "name": .string(name),
                    "icon": .null,
                    "workspaceUuid": .string(spaceID),
                    "parentFolderId": .null,
                    "live": .null,
                    "children": .array([]),
                ]),
            ])
            set.insertAtPinnedEnd(folderID, space: spaceID)

        case .closeTab(let tabID):
            guard set.records[tabID] != nil else { return } // already closed elsewhere
            guard set.kind(tabID) == SpacesKind.tab else { throw SpacesEditFailure("it is not a tab") }
            if let split = set.split(containing: tabID), set.records[split] != nil {
                throw SpacesEditFailure("it is part of a split view")
            }
            set.removeFromParents(tabID)
            set.removeFromEssentials(tabID)
            set.records[tabID] = nil

        case .deleteFolder(let folderID, let keepContents):
            guard set.records[folderID] != nil else { return }
            guard set.kind(folderID) == SpacesKind.folder else { throw SpacesEditFailure("it is not a folder") }
            let parentFolder = set.field(folderID, "parentFolderId")?.string
            let holder = set.parent(of: folderID)
            if keepContents {
                // Like desktop's Unpack: what was inside takes the folder's place.
                let inside = set.children(folderID).filter { set.records[$0] != nil }
                for item in inside {
                    switch set.kind(item) {
                    case SpacesKind.tab, SpacesKind.split:
                        set.set(item, "folderId", .optional(parentFolder))
                    case SpacesKind.folder:
                        set.set(item, "parentFolderId", .optional(parentFolder))
                    default:
                        break
                    }
                }
                // Anything that named the folder without being listed moves up as well.
                for id in set.records.keys.sorted() where !inside.contains(id) {
                    if set.field(id, "folderId")?.string == folderID { set.set(id, "folderId", .optional(parentFolder)) }
                    if set.field(id, "parentFolderId")?.string == folderID {
                        set.set(id, "parentFolderId", .optional(parentFolder))
                    }
                }
                if let holder {
                    var list = set.children(holder)
                    if let index = list.firstIndex(of: folderID) {
                        list.replaceSubrange(index...index, with: inside)
                    }
                    set.setChildren(holder, list)
                } else if let spaceID = set.field(folderID, "workspaceUuid")?.string, set.kind(spaceID) == SpacesKind.space {
                    // A folder no list mentioned: its contents go to the end of its Space.
                    for item in inside { set.insertAtPinnedEnd(item, space: spaceID) }
                }
            } else {
                // Desktop closes everything inside a deleted folder (`ZenFolder.delete`), so the
                // records go too rather than leaving it to desktop to notice.
                for inner in set.descendants(of: folderID) {
                    set.removeFromEssentials(inner)
                    set.records[inner] = nil
                }
            }
            set.removeFromParents(folderID)
            set.records[folderID] = nil
        }
    }

    // MARK: Helpers

    private static func require(_ set: SpacesRecordSet, _ id: String, _ kind: String, _ name: String) throws {
        guard set.records[id] != nil else { throw SpacesEditFailure("\(name) was removed on another device") }
        guard set.kind(id) == kind else { throw SpacesEditFailure("\(name) is not what it was") }
    }

    /// A tab that can change place: pinned, not an Essential, not part of a split view.
    private static func requireMovableTab(_ set: SpacesRecordSet, _ tabID: String) throws {
        try require(set, tabID, SpacesKind.tab, "the tab")
        guard set.field(tabID, "essential")?.bool != true else {
            throw SpacesEditFailure("it is an Essential")
        }
        // Desktop ignores records for unpinned tabs unless it syncs them (`pinned: false`).
        guard set.field(tabID, "pinned")?.bool == true else {
            throw SpacesEditFailure("only pinned tabs can move")
        }
        if let split = set.split(containing: tabID), set.records[split] != nil {
            throw SpacesEditFailure("it is part of a split view")
        }
    }

    /// Moves `id` to just after `anchor`, or first when `anchor` is nil.
    private static func reorder(_ list: inout [String], moving id: String, after anchor: String?) throws {
        guard list.contains(id) else { throw SpacesEditFailure("it was moved on another device") }
        if anchor == id { return }
        var rest = list.filter { $0 != id }
        if let anchor {
            guard let index = rest.firstIndex(of: anchor) else {
                throw SpacesEditFailure("the tab it was placed beside was moved on another device")
            }
            rest.insert(id, at: index + 1)
        } else {
            rest.insert(id, at: 0)
        }
        list = rest
    }
}

/// Checks a planned change before it leaves the phone. Only what the change itself touched is
/// judged: desktop can list children it never wrote a record for (a pinned tab on a blank
/// page), and that is not this upload's business.
enum SpacesValidator {
    static func check(from before: SpacesRecordSet, to after: SpacesRecordSet) throws {
        let changes = after.changes(from: before).records
        var placedSomewhere: Set<String> = []

        for (id, body) in changes {
            guard let body else { continue }
            let old = before.records[id]
            let kind = body["kind"]?.string
            guard body["id"]?.string == id else { throw SpacesEditFailure("a record's id did not match") }
            guard let data = body["data"], data.object != nil else {
                throw SpacesEditFailure("a record had no data")
            }
            func changed(_ key: String) -> JSONValue? {
                let value = data[key]
                return value == old?["data"]?[key] ? nil : value
            }
            func requireRef(_ key: String, _ refKind: String) throws {
                guard let value = changed(key), let target = value.string else { return }
                guard target != id, after.kind(target) == refKind else {
                    throw SpacesEditFailure("it would point at something that does not exist")
                }
            }
            switch kind {
            case SpacesKind.tab:
                try requireRef("workspaceUuid", SpacesKind.space)
                try requireRef("folderId", SpacesKind.folder)
                if data["essential"]?.bool == true,
                   data["workspaceUuid"]?.string != nil || data["folderId"]?.string != nil {
                    throw SpacesEditFailure("an Essential cannot sit in a Space or folder")
                }
                guard let url = data["url"]?.string, !url.isEmpty, url != "about:blank" else {
                    throw SpacesEditFailure("a tab needs an address")
                }
            case SpacesKind.folder:
                try requireRef("workspaceUuid", SpacesKind.space)
                try requireRef("parentFolderId", SpacesKind.folder)
            case SpacesKind.split:
                try requireRef("workspaceUuid", SpacesKind.space)
                try requireRef("folderId", SpacesKind.folder)
            case SpacesKind.space, SpacesKind.layout:
                break
            default:
                guard old != nil else { throw SpacesEditFailure("unknown kind of record") }
            }

            // Anything newly listed as a child, Space or Essential must exist.
            var lists: [(new: [String], old: [String])] = [
                (data["children"]?.strings ?? [], old?["data"]?["children"]?.strings ?? []),
            ]
            if kind == SpacesKind.layout {
                lists.append((data["spaces"]?.strings ?? [], old?["data"]?["spaces"]?.strings ?? []))
                let groups = data["essentials"]?.object ?? [:]
                let oldGroups = old?["data"]?["essentials"]?.object ?? [:]
                for (key, ids) in groups {
                    lists.append((ids.strings, oldGroups[key]?.strings ?? []))
                }
            }
            for (new, previous) in lists {
                // Desktop's own duplicates are left alone; this change must not add any.
                guard new.count - Set(new).count <= previous.count - Set(previous).count else {
                    throw SpacesEditFailure("something would be listed twice")
                }
                for added in Set(new).subtracting(previous) {
                    guard after.records[added] != nil, added != id else {
                        throw SpacesEditFailure("it would list something that does not exist")
                    }
                    if kind != SpacesKind.layout { placedSomewhere.insert(added) }
                }
            }
        }

        // A moved row sits in exactly one place.
        for id in placedSomewhere {
            let holders = after.parents.filter { after.children($0).contains(id) }
            guard holders.count == 1 else { throw SpacesEditFailure("it would appear in two places") }
        }

        // Nothing left behind points at a record this change removes.
        let removed = Set(changes.compactMap { $0.value == nil ? $0.key : nil })
        if !removed.isEmpty {
            for body in after.records.values {
                let data = body["data"]
                var references = data?["children"]?.strings ?? []
                references += data?["tabs"]?.strings ?? []
                references += data?["spaces"]?.strings ?? []
                references += (data?["essentials"]?.object ?? [:]).values.flatMap(\.strings)
                references += ["workspaceUuid", "folderId", "parentFolderId"].compactMap { data?[$0]?.string }
                if references.contains(where: removed.contains) {
                    throw SpacesEditFailure("something else still refers to what was removed")
                }
            }
        }

        // Folders must not end up inside themselves. A loop desktop already had is not this
        // change's doing and does not block it.
        if changes.keys.contains(where: { after.kind($0) == SpacesKind.folder || before.kind($0) == SpacesKind.folder }) {
            for folder in after.ids(ofKind: SpacesKind.folder) where after.isInsideItself(folder) {
                guard before.records[folder] != nil, before.isInsideItself(folder) else {
                    throw SpacesEditFailure("a folder would end up inside itself")
                }
            }
        }
    }
}

private extension SpacesRecordSet {
    /// Whether a folder reaches itself through its parent chain or its children lists.
    func isInsideItself(_ folder: String) -> Bool {
        var seen: Set<String> = [folder]
        var current = field(folder, "parentFolderId")?.string
        while let parent = current {
            guard seen.insert(parent).inserted else { return true }
            current = field(parent, "parentFolderId")?.string
        }
        var found: Set<String> = []
        var queue = children(folder)
        while let next = queue.popLast() {
            if next == folder { return true }
            guard found.insert(next).inserted else { continue }
            queue += children(next)
        }
        return false
    }
}
