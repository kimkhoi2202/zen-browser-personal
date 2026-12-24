import Foundation
import Testing
@testable import ZenSync

/// Records shaped exactly like desktop Zen's projections (`ZenSpacesSyncModel.sys.mjs`), plus
/// a field no version of desktop writes today, to prove it survives a round trip.
enum DesktopFixture {
    static let work = "{6a1e9c2f-3d4b-4e5f-8a7b-1c2d3e4f5a6b}"
    static let personal = "{0f9e8d7c-6b5a-4c3d-9e2f-1a0b9c8d7e6f}"
    static let docs = "1700000000001-0b1c2d3e-4f50-4612-8a7b-9c0d1e2f3a4b"
    static let spec = "1700000000002-1c2d3e4f-5061-4723-9b8c-0d1e2f3a4b5c"
    static let mail = "1700000000003-2d3e4f50-6172-4834-ac9d-1e2f3a4b5c6d"
    static let home = "1700000000004-3e4f5061-7283-4945-bdae-2f3a4b5c6d7e"
    static let left = "1700000000005-4f506172-8394-4a56-cebf-3a4b5c6d7e8f"
    static let right = "1700000000006-50617283-94a5-4b67-dfc0-4b5c6d7e8f90"
    static let news = "1700000000007-61728394-a5b6-4c78-e0d1-5c6d7e8f9001"
    static let reading = "1700000000100-42"
    static let split = "1700000000200-7"

    static func tab(
        _ id: String,
        url: String,
        title: String,
        space: String?,
        folder: String? = nil,
        essential: Bool = false,
        pinned: Bool = true,
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var data: [String: Any] = [
            "tabId": id,
            "url": url,
            "title": title,
            "icon": "",
            "containerGuid": NSNull(),
            "essential": essential,
            "pinned": pinned || essential,
            "workspaceUuid": space.map { $0 as Any } ?? NSNull(),
            "folderId": folder.map { $0 as Any } ?? NSNull(),
            "staticLabel": NSNull(),
            "hasStaticIcon": false,
            "defaultContainer": false,
        ]
        data.merge(extra) { $1 }
        return ["id": id, "kind": "tab", "data": data]
    }

    static func space(_ id: String, name: String, children: [String], icon: Any = NSNull()) -> [String: Any] {
        ["id": id, "kind": "space", "data": [
            "uuid": id,
            "name": name,
            "icon": icon,
            "theme": ["type": "gradient", "gradientColors": [["c": [255, 128, 0], "isPrimary": true]], "opacity": 0.4, "texture": 0.25],
            "containerGuid": NSNull(),
            "children": children,
        ] as [String: Any]]
    }

    static var records: [[String: Any]] {
        [
            ["id": "builtin-1", "kind": "container", "data": ["guid": "builtin-1", "name": "Personal", "icon": "fingerprint", "color": "blue"]],
            space(work, name: "Work", children: [docs, reading, split, news], icon: "💼"),
            space(personal, name: "Personal", children: [home]),
            tab(docs, url: "https://docs.example/", title: "Docs", space: work, extra: ["futureField": ["nested": [1, 2.5, true, NSNull()]]]),
            tab(spec, url: "https://spec.example/", title: "Spec", space: work, folder: reading),
            tab(mail, url: "https://mail.example/", title: "Mail", space: nil, essential: true),
            tab(home, url: "https://home.example/", title: "Home", space: personal),
            tab(left, url: "https://left.example/", title: "Left", space: work),
            tab(right, url: "https://right.example/", title: "Right", space: work),
            tab(news, url: "https://news.example/", title: "News", space: work, pinned: false),
            ["id": reading, "kind": "folder", "data": [
                "folderId": reading, "name": "Reading", "icon": NSNull(), "workspaceUuid": work,
                "parentFolderId": NSNull(), "live": NSNull(), "children": [spec],
            ] as [String: Any]],
            ["id": split, "kind": "split", "data": [
                "splitId": split, "gridType": "vsep", "pinned": true, "tabs": [left, right],
                "workspaceUuid": work, "folderId": NSNull(),
            ] as [String: Any]],
            ["id": "layout", "kind": "layout", "data": ["spaces": [work, personal], "essentials": ["default": [mail]]] as [String: Any]],
        ]
    }

    static var set: SpacesRecordSet {
        var parsed: [String: JSONValue] = [:]
        for record in records {
            parsed[record["id"] as! String] = try! JSONValue.parse(JSONSerialization.data(withJSONObject: record))
        }
        return SpacesRecordSet(records: parsed)
    }
}

private func edits(_ list: SpacesEdit...) -> [PendingSpacesEdit] {
    list.map { PendingSpacesEdit(edit: $0, baseSyncID: "spaces-sync-id") }
}

// MARK: - Encryption

struct RecordEncryptionTests {
    /// Encrypting Mozilla's vector cleartext with its IV must give Mozilla's ciphertext and HMAC
    /// (application-services, sync15 `key_bundle.rs`), the same vector decryption is tested with.
    @Test func encryptsMozillaSyncRecordVector() throws {
        let bundle = try SyncKeyBundle(
            encryptionKey: #require(Data(base64Encoded: "9K/wLdXdw+nrTtXo4ZpECyHFNr4d7aYHqeg3KW9+m6Q=")),
            hmacKey: #require(Data(base64Encoded: "MMntEfutgLTc8FlTLQFms8/xMPmCldqPlq/QQXEjx70="))
        )
        let cleartext = try #require(Data(base64Encoded: [
            "eyJpZCI6IjVxUnNnWFdSSlpYciIsImhpc3RVcmkiOiJmaWxlOi8vL1VzZXJzL2phc29u",
            "L0xpYnJhcnkvQXBwbGljYXRpb24lMjBTdXBwb3J0L0ZpcmVmb3gvUHJvZmlsZXMva3Nn",
            "ZDd3cGsuTG9jYWxTeW5jU2VydmVyL3dlYXZlL2xvZ3MvIiwidGl0bGUiOiJJbmRleCBv",
            "ZiBmaWxlOi8vL1VzZXJzL2phc29uL0xpYnJhcnkvQXBwbGljYXRpb24gU3VwcG9ydC9G",
            "aXJlZm94L1Byb2ZpbGVzL2tzZ2Q3d3BrLkxvY2FsU3luY1NlcnZlci93ZWF2ZS9sb2dz",
            "LyIsInZpc2l0cyI6W3siZGF0ZSI6MTMxOTE0OTAxMjM3MjQyNSwidHlwZSI6MX1dfQ==",
        ].joined()))
        let sealed = try bundle.seal(cleartext, iv: #require(Data(base64Encoded: "GX8L37AAb2FZJMzIoXlX8w==")))
        #expect(sealed.ciphertext == [
            "NMsdnRulLwQsVcwxKW9XwaUe7ouJk5Wn80QhbD80l0HEcZGCynh45qIbeYBik0lgcHbK",
            "mlIxTJNwU+OeqipN+/j7MqhjKOGIlvbpiPQQLC6/ffF2vbzL0nzMUuSyvaQzyGGkSYM2",
            "xUFt06aNivoQTvU2GgGmUK6MvadoY38hhW2LCMkoZcNfgCqJ26lO1O0sEO6zHsk3IVz6",
            "vsKiJ2Hq6VCo7hu123wNegmujHWQSGyf8JeudZjKzfi0OFRRvvm4QAKyBWf0MgrW1F8S",
            "FDnVfkq8amCB7NhdwhgLWbN+21NitNwWYknoEWe1m6hmGZDgDT32uxzWxCV8QqqrpH/Z",
            "ggViEr9uMgoy4lYaWqP7G5WKvvechc62aqnsNEYhH26A5QgzmlNyvB+KPFvPsYzxDnSC",
            "jOoRSLx7GG86wT59QZw=",
        ].joined())
        #expect(sealed.hmac == "b1e6c18ac30deb70236bc0d65a46f7a4dce3b8b0e02cf92182b914e3afa5eebc")
        #expect(sealed.iv == "GX8L37AAb2FZJMzIoXlX8w==")
    }

    @Test func roundTripsThroughDecryptWithAFreshIV() throws {
        let bundle = try SyncKeyBundle(encryptionKey: Data(repeating: 3, count: 32), hmacKey: Data(repeating: 9, count: 32))
        let cleartext = Data(#"{"id":"x","kind":"tab","data":{"title":"Héllo 💼"}}"#.utf8)
        let first = try bundle.encrypt(cleartext: cleartext)
        let second = try bundle.encrypt(cleartext: cleartext)
        #expect(first != second) // a new IV every time
        #expect(try bundle.decrypt(payload: first) == cleartext)
        let envelope = try #require(JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: String])
        #expect(Set(envelope.keys) == ["ciphertext", "IV", "hmac"])
        #expect(try #require(Data(base64Encoded: envelope["IV"]!)).count == 16)
    }
}

// MARK: - Planning edits

struct SpacesPlannerTests {
    @Test func keepsEveryFieldItDoesNotChange() throws {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.renameTab(tabID: DesktopFixture.docs, label: "Team docs")), to: base)
        let changes = outcome.result.changes(from: base)
        #expect(Array(changes.records.keys) == [DesktopFixture.docs])
        let before = try #require(base.records[DesktopFixture.docs])
        var expected = before
        expected["data"]?["staticLabel"] = .string("Team docs")
        #expect(changes.records[DesktopFixture.docs] == expected)
        // The field from the future is still there, nested values and all.
        #expect(outcome.result.field(DesktopFixture.docs, "futureField") == before["data"]?["futureField"])
        #expect(outcome.result.field(DesktopFixture.docs, "futureField")?["nested"]?.array?.count == 4)
    }

    @Test func jsonValueKeepsTypesExactly() throws {
        let text = #"{"a":1,"b":2.5,"c":true,"d":null,"e":[0,false,"x"],"f":{"g":1700000000123}}"#
        let value = try JSONValue.parse(Data(text.utf8))
        #expect(value["a"] == .int(1))
        #expect(value["b"] == .double(2.5))
        #expect(value["c"] == .bool(true))
        #expect(value["d"] == .null)
        #expect(value["e"] == .array([.int(0), .bool(false), .string("x")]))
        #expect(String(data: try value.serialized(), encoding: .utf8) == text)
    }

    @Test func closingATabWritesATombstoneAndTidiesItsParent() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.closeTab(tabID: DesktopFixture.spec)), to: base)
        let changes = outcome.result.changes(from: base)
        #expect(changes.records[DesktopFixture.spec] == .some(nil))
        #expect(outcome.result.children(DesktopFixture.reading).isEmpty)
        let tombstone = changes.cleartexts().first { $0.id == DesktopFixture.spec }?.body
        #expect(tombstone == .object(["id": .string(DesktopFixture.spec), "deleted": .bool(true)]))
    }

    @Test func closingAnEssentialTakesItOutOfTheLayout() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.closeTab(tabID: DesktopFixture.mail)), to: base)
        #expect(outcome.dropped.isEmpty)
        #expect(outcome.result.essentialGroups["default"] == nil)
        #expect(outcome.result.records["layout"]?["data"]?["spaces"] == base.records["layout"]?["data"]?["spaces"])
    }

    @Test func deletingAFolderClosesWhatIsInside() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.deleteFolder(folderID: DesktopFixture.reading, keepContents: false)), to: base)
        let changes = outcome.result.changes(from: base).records
        #expect(changes[DesktopFixture.reading] == .some(nil))
        #expect(changes[DesktopFixture.spec] == .some(nil))
        #expect(!outcome.result.children(DesktopFixture.work).contains(DesktopFixture.reading))
    }

    @Test func ungroupingAFolderPutsItsTabsWhereItWas() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.deleteFolder(folderID: DesktopFixture.reading, keepContents: true)), to: base)
        #expect(outcome.dropped.isEmpty)
        #expect(outcome.result.children(DesktopFixture.work) == [DesktopFixture.docs, DesktopFixture.spec, DesktopFixture.split, DesktopFixture.news])
        #expect(outcome.result.field(DesktopFixture.spec, "folderId") == .null)
        #expect(outcome.result.records[DesktopFixture.reading] == nil)
    }

    @Test func movesBetweenSpacesFoldersAndEssentials() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(
            .moveToSpace(itemID: DesktopFixture.docs, spaceID: DesktopFixture.personal),
            .moveToFolder(tabID: DesktopFixture.home, folderID: DesktopFixture.reading),
            .setEssential(tabID: DesktopFixture.spec, isEssential: true, spaceID: DesktopFixture.work),
            .setEssential(tabID: DesktopFixture.mail, isEssential: false, spaceID: DesktopFixture.personal)
        ), to: base)
        let set = outcome.result
        #expect(outcome.dropped.isEmpty)
        #expect(set.field(DesktopFixture.docs, "workspaceUuid") == .string(DesktopFixture.personal))
        #expect(set.children(DesktopFixture.personal) == [DesktopFixture.mail, DesktopFixture.docs])
        #expect(set.children(DesktopFixture.reading) == [DesktopFixture.home])
        #expect(set.field(DesktopFixture.home, "folderId") == .string(DesktopFixture.reading))
        #expect(set.field(DesktopFixture.home, "workspaceUuid") == .string(DesktopFixture.work))
        #expect(set.field(DesktopFixture.spec, "essential") == .bool(true))
        #expect(set.field(DesktopFixture.spec, "workspaceUuid") == .null)
        #expect(set.field(DesktopFixture.spec, "folderId") == .null)
        #expect(set.essentialGroups["default"] == [DesktopFixture.spec])
        #expect(set.field(DesktopFixture.mail, "essential") == .bool(false))
        #expect(set.field(DesktopFixture.mail, "workspaceUuid") == .string(DesktopFixture.personal))
    }

    @Test func movingAFolderToAnotherSpaceTakesItsTabs() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(.moveToSpace(itemID: DesktopFixture.reading, spaceID: DesktopFixture.personal)), to: base)
        #expect(outcome.dropped.isEmpty)
        #expect(outcome.result.field(DesktopFixture.reading, "workspaceUuid") == .string(DesktopFixture.personal))
        #expect(outcome.result.field(DesktopFixture.spec, "workspaceUuid") == .string(DesktopFixture.personal))
        #expect(outcome.result.field(DesktopFixture.spec, "folderId") == .string(DesktopFixture.reading))
    }

    @Test func reordersPinnedRowsWithoutDisturbingOpenTabs() {
        let base = DesktopFixture.set
        let outcome = SpacesPlanner.apply(edits(
            .movePinned(itemID: DesktopFixture.split, parentID: DesktopFixture.work, afterID: nil),
            .movePinned(itemID: DesktopFixture.docs, parentID: DesktopFixture.work, afterID: DesktopFixture.reading)
        ), to: base)
        #expect(outcome.result.children(DesktopFixture.work) == [DesktopFixture.split, DesktopFixture.reading, DesktopFixture.docs, DesktopFixture.news])
    }

    @Test func newTabsAndFoldersLookLikeDesktopMadeThem() throws {
        let base = DesktopFixture.set
        let tabID = SpacesEdit.newTabID()
        let folderID = SpacesEdit.newFolderID()
        let outcome = SpacesPlanner.apply(edits(
            .createFolder(folderID: folderID, name: "Inbox", spaceID: DesktopFixture.work),
            .createPinnedTab(tabID: tabID, url: "https://zen-browser.app/", title: "Zen", spaceID: DesktopFixture.work, folderID: folderID)
        ), to: base)
        #expect(outcome.dropped.isEmpty)
        let tab = try #require(outcome.result.data(tabID)?.object)
        #expect(Set(tab.keys) == [
            "tabId", "url", "title", "icon", "containerGuid", "essential", "pinned", "workspaceUuid",
            "folderId", "staticLabel", "hasStaticIcon", "defaultContainer",
        ])
        #expect(tab["folderId"] == .string(folderID))
        let folder = try #require(outcome.result.data(folderID)?.object)
        #expect(Set(folder.keys) == ["folderId", "name", "icon", "workspaceUuid", "parentFolderId", "live", "children"])
        #expect(folder["children"] == .strings([tabID]))
        // After the last pinned row, before the open tab.
        #expect(outcome.result.children(DesktopFixture.work) == [DesktopFixture.docs, DesktopFixture.reading, DesktopFixture.split, folderID, DesktopFixture.news])
        #expect(tabID.range(of: #"^\d{13}-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"#, options: .regularExpression) != nil)
        #expect(folderID.range(of: #"^\d{13}-\d{1,3}$"#, options: .regularExpression) != nil)
    }

    @Test func dropsEditsWhoseSubjectIsGoneOrWrong() {
        var base = DesktopFixture.set
        base.records[DesktopFixture.home] = nil // closed on the computer
        base.setChildren(DesktopFixture.personal, [])
        let outcome = SpacesPlanner.apply(edits(
            .renameTab(tabID: DesktopFixture.home, label: "Mine"),
            .moveToSpace(itemID: DesktopFixture.left, spaceID: DesktopFixture.personal),
            .moveToFolder(tabID: DesktopFixture.news, folderID: DesktopFixture.reading),
            .createPinnedTab(tabID: "1-a", url: "javascript:alert(1)", title: "", spaceID: DesktopFixture.work, folderID: nil),
            .renameSpace(spaceID: DesktopFixture.work, name: "Work stuff")
        ), to: base)
        #expect(outcome.applied.map(\.edit) == [.renameSpace(spaceID: DesktopFixture.work, name: "Work stuff")])
        #expect(outcome.dropped.count == 4)
        #expect(outcome.dropped[1].1 == "it is part of a split view")
        #expect(outcome.dropped[2].1 == "only pinned tabs can move")
    }

    @Test func validatorRefusesDanglingReferencesAndLoops() {
        let base = DesktopFixture.set
        var dangling = base
        dangling.set(DesktopFixture.docs, "folderId", .string("no-such-folder"))
        #expect(throws: SpacesEditFailure.self) { try SpacesValidator.check(from: base, to: dangling) }

        var loop = base
        loop.records["f2"] = .object(["id": .string("f2"), "kind": .string("folder"), "data": .object([
            "folderId": .string("f2"), "name": .string("Inner"), "workspaceUuid": .string(DesktopFixture.work),
            "parentFolderId": .string(DesktopFixture.reading), "children": .array([]),
        ])])
        var cyclic = loop
        cyclic.set(DesktopFixture.reading, "parentFolderId", .string("f2"))
        #expect(throws: SpacesEditFailure.self) { try SpacesValidator.check(from: loop, to: cyclic) }

        var orphaning = base
        orphaning.records[DesktopFixture.reading] = nil // its tab still names it
        #expect(throws: SpacesEditFailure.self) { try SpacesValidator.check(from: base, to: orphaning) }
    }
}

// MARK: - Syncing against a server

@Suite struct SpacesSyncEngineTests {
    private func makeEngine(_ server: FakeSyncServer, opens: OpenCounter = OpenCounter()) -> (SpacesSyncEngine, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-\(UUID().uuidString)")
        let engine = SpacesSyncEngine(directory: directory) {
            let count = opens.increment()
            return server.access(tokenID: "token-\(count)")
        }
        return (engine, directory)
    }

    private func seededServer() throws -> FakeSyncServer {
        let server = try FakeSyncServer()
        server.seed(DesktopFixture.records)
        return server
    }

    @Test func readsThenWritesOnlyTheChangedRecord() async throws {
        let server = try seededServer()
        let (engine, directory) = makeEngine(server)
        _ = try await engine.sync()
        let readTime = server.collectionModified

        try await engine.enqueue(.renameSpace(spaceID: DesktopFixture.work, name: "Deep work"))
        let report = try await engine.sync()

        #expect(report.uploadedRecords == 1)
        #expect(report.pendingEdits == 0)
        let posts = server.posts
        #expect(posts.count == 1)
        #expect(posts.first?.query["batch"] == "true")
        #expect(posts.first?.query["commit"] == "true")
        #expect(posts.first?.headers["X-If-Unmodified-Since"] == SyncTime.format(readTime))
        let space = try #require(server.record(DesktopFixture.work))
        let data = try #require(space["data"] as? [String: Any])
        #expect(data["name"] as? String == "Deep work")
        #expect(data["icon"] as? String == "💼")
        #expect((data["theme"] as? [String: Any])?["texture"] as? Double == 0.25)
        #expect(report.snapshot.spaces.first?.name == "Deep work")
        // Never anything but reads and appends, and only ever to the spaces collection.
        #expect(server.allRequests.allSatisfy { $0.method == "GET" || $0.method == "POST" })
        #expect(posts.allSatisfy { $0.path.hasSuffix("/storage/spaces") })
        // The version it replaced is kept on the phone.
        let backups = SpacesLocalStore(directory: directory).backups()
        #expect(backups.count == 1)
        let backup = try String(contentsOf: #require(backups.first), encoding: .utf8)
        #expect(backup.contains("\"name\" : \"Work\""))
    }

    @Test func rebasesOntoWhatAnotherDeviceWroteFirst() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.renameTab(tabID: DesktopFixture.docs, label: "Team docs"))

        // The computer changes the same tab's address between our read and our write.
        server.beforePost = { server, index in
            guard index == 0 else { return }
            server.seed([DesktopFixture.tab(DesktopFixture.docs, url: "https://docs.example/v2", title: "Docs v2", space: DesktopFixture.work)])
        }
        let report = try await engine.sync()

        #expect(server.posts.count == 2) // one refused with 412, one after reading again
        #expect(report.applied.count == 1)
        let data = try #require(server.record(DesktopFixture.docs)?["data"] as? [String: Any])
        #expect(data["url"] as? String == "https://docs.example/v2")
        #expect(data["staticLabel"] as? String == "Team docs")
    }

    @Test func dropsAnEditWhoseTabWasClosedMeanwhile() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.renameTab(tabID: DesktopFixture.home, label: "Mine"))
        server.seed([["id": DesktopFixture.home, "deleted": true]])

        let report = try await engine.sync()

        #expect(report.applied.isEmpty)
        #expect(report.dropped.map(\.edit) == [.renameTab(tabID: DesktopFixture.home, label: "Mine")])
        #expect(report.dropped.first?.reason == "the tab was removed on another device")
        #expect(server.posts.isEmpty)
        #expect(report.pendingEdits == 0)
    }

    @Test func splitsLargeUploadsIntoOneBatch() async throws {
        let server = try seededServer()
        server.configuration = ["max_post_records": 2, "max_post_bytes": 1_048_576]
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        for index in 0..<5 {
            try await engine.enqueue(.createPinnedTab(
                tabID: "1700000001000-\(index)",
                url: "https://example.com/\(index)",
                title: "Page \(index)",
                spaceID: DesktopFixture.personal,
                folderID: nil
            ))
        }
        let report = try await engine.sync()

        // Five tabs and the Space that lists them: six records, two per request.
        #expect(report.uploadedRecords == 6)
        let posts = server.posts
        #expect(posts.count == 3)
        #expect(posts.map { $0.query["batch"] } == ["true", "batch-1", "batch-1"])
        #expect(posts.map { $0.query["commit"] } == [nil, nil, "true"])
        #expect(server.record("1700000001000-4") != nil)
        let children = (server.record(DesktopFixture.personal)?["data"] as? [String: Any])?["children"] as? [String]
        #expect(children?.count == 6)
    }

    @Test func refusesAnUnknownFormatVersion() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.renameSpace(spaceID: DesktopFixture.work, name: "New"))
        server.meta["engines"] = ["spaces": ["version": 4, "syncID": "spaces-sync-id"]]

        await #expect(throws: SpacesWriteRefusal.unsupportedFormat(4)) { try await engine.sync() }
        #expect(server.posts.isEmpty)
        #expect(await engine.pendingEdits.isEmpty)
        #expect(await engine.snapshot().spaces.first?.name == "Work")
    }

    @Test func refusesWhenSpacesSyncIsOff() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.renameSpace(spaceID: DesktopFixture.work, name: "New"))
        server.meta["declined"] = ["spaces"]

        await #expect(throws: SpacesWriteRefusal.spacesSyncOff) { try await engine.sync() }
        #expect(server.posts.isEmpty)
    }

    @Test func dropsEditsMadeBeforeAReset() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        #expect(await engine.cachedSyncID() == "spaces-sync-id")
        try await engine.enqueue(.renameSpace(spaceID: DesktopFixture.work, name: "New"))
        server.meta["engines"] = ["spaces": ["version": 3, "syncID": "after-reset"]]

        let report = try await engine.sync()

        #expect(server.posts.isEmpty)
        #expect(report.dropped.first?.reason == "your Spaces were reset on another device")
        #expect(await engine.cachedSyncID() == "after-reset")
        // Everything was read again under the new id.
        #expect(server.allRequests.last { $0.path.hasSuffix("/storage/spaces") }?.query["newer"] == nil)
    }

    @Test func getsANewTokenOnceWhenTheOldOneExpires() async throws {
        let server = try seededServer()
        let opens = OpenCounter()
        let (engine, _) = makeEngine(server, opens: opens)
        _ = try await engine.sync()
        try await engine.enqueue(.renameFolder(folderID: DesktopFixture.reading, name: "Later"))
        server.postOverride = { $0 == 0 ? FakeSyncServer.Response(status: 401) : nil }

        _ = try await engine.sync()

        #expect(opens.value == 3) // first sync, second sync, and the refresh
        #expect((server.record(DesktopFixture.reading)?["data"] as? [String: Any])?["name"] as? String == "Later")
    }

    @Test func keepsEditsWhenTheServerAsksToBackOff() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.renameFolder(folderID: DesktopFixture.reading, name: "Later"))
        server.postOverride = { _ in FakeSyncServer.Response(status: 503, headers: ["Retry-After": "120"]) }

        await #expect(throws: SyncStorageError.backoff(seconds: 120)) { try await engine.sync() }
        #expect(await engine.pendingEdits.count == 1)
        // And it stays quiet until then, without asking the server.
        let before = server.allRequests.count
        await #expect(throws: SyncStorageError.self) { try await engine.sync() }
        #expect(server.allRequests.count == before)
    }

    @Test func keepsEditsAcrossLaunches() async throws {
        let server = try seededServer()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spaces-\(UUID().uuidString)")
        let first = SpacesSyncEngine(directory: directory) { server.access() }
        _ = try await first.sync()
        try await first.enqueue(.setSpaceIcon(spaceID: DesktopFixture.personal, icon: "🏠"))

        let second = SpacesSyncEngine(directory: directory) { server.access() }
        #expect(await second.pendingEdits.count == 1)
        #expect(await second.snapshot().spaces.last?.icon == "🏠")
        _ = try await second.sync()
        #expect((server.record(DesktopFixture.personal)?["data"] as? [String: Any])?["icon"] as? String == "🏠")
    }

    @Test func dryRunShowsTheRecordsWithoutSendingThem() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        try await engine.enqueue(.closeTab(tabID: DesktopFixture.spec))

        let outgoing = try await engine.dryRun()

        #expect(Set(outgoing.map(\.id)) == [DesktopFixture.spec, DesktopFixture.reading])
        #expect(outgoing.first { $0.id == DesktopFixture.spec }?.isTombstone == true)
        #expect(server.posts.isEmpty)
        #expect(await engine.pendingEdits.count == 1)
    }

    @Test func refusesAnEditThatCannotApplyBeforeQueueingIt() async throws {
        let server = try seededServer()
        let (engine, _) = makeEngine(server)
        _ = try await engine.sync()
        await #expect(throws: SpacesEditRejected.self) {
            try await engine.enqueue(.renameSpace(spaceID: "{missing}", name: "X"))
        }
        #expect(await engine.pendingEdits.isEmpty)
    }
}

final class OpenCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() -> Int { lock.withLock { count += 1; return count } }
}

struct UploadChunkingTests {
    @Test func respectsRecordAndByteLimits() throws {
        var limits = SyncServerLimits()
        limits.maxPostRecords = 3
        limits.maxPostBytes = 200
        let records = (0..<7).map { OutgoingObject(id: "r\($0)", payload: String(repeating: "x", count: 40)) }
        let chunks = try SyncStorageClient.chunk(records, limits: limits)
        #expect(chunks.allSatisfy { $0.count <= 3 })
        #expect(chunks.allSatisfy { (try? JSONEncoder().encode($0).count) ?? .max <= 200 })
        #expect(chunks.flatMap { $0 } == records)

        limits.maxRecordPayloadBytes = 10
        #expect(throws: SyncStorageError.tooLarge("r0")) { try SyncStorageClient.chunk(records, limits: limits) }
    }
}
