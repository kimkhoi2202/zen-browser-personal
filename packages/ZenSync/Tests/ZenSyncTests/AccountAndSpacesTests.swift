import Foundation
import Testing
@testable import ZenSync

struct SignInTests {
    @Test func signInAddressCarriesWhatMozillaExpects() throws {
        let pending = try MozillaOAuth.begin()
        let components = try #require(URLComponents(url: pending.url, resolvingAgainstBaseURL: false))
        let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        #expect(components.host == "accounts.firefox.com")
        #expect(components.path == "/authorization")
        #expect(query["client_id"] == "1b1a3e44c54fbb58")
        #expect(query["context"] == "oauth_webchannel_v1")
        #expect(query["code_challenge_method"] == "S256")
        #expect(query["code_challenge"]?.count == 43)
        #expect(query["state"] == pending.state)
        #expect(query["scope"] == "profile https://identity.mozilla.com/apps/oldsync")
        // A web-channel sign-in must not name a redirect, or the page tries to navigate to it.
        #expect(query["redirect_uri"] == nil)

        let encodedKey = try #require(query["keys_jwk"])
        let jwk = try JSONDecoder().decode(
            [String: String].self,
            from: #require(Data(base64URLEncoded: encodedKey))
        )
        #expect(jwk["kty"] == "EC")
        #expect(jwk["crv"] == "P-256")
    }

    @Test func readsSignInPageMessages() {
        let status: [String: Any] = [
            "type": "WebChannelMessageToChrome",
            "detail": ["id": "account_updates", "message": ["command": "fxaccounts:fxa_status", "messageId": "7"]],
        ]
        #expect(AccountWebChannel.command(fromMessageBody: status) == .status(messageID: 7))

        let signedIn: [String: Any] = [
            "detail": ["message": [
                "command": "fxaccounts:oauth_login",
                "messageId": 9,
                "data": ["code": "abc", "state": "xyz", "action": "signin"],
            ]],
        ]
        #expect(AccountWebChannel.command(fromMessageBody: signedIn) == .signedIn(code: "abc", state: "xyz"))
        #expect(AccountWebChannel.command(fromMessageBody: "not a message") == nil)
    }

    @Test func answersStatusQuestionWithMatchingID() throws {
        let script = try #require(AccountWebChannel.replyScript(for: .status(messageID: 7)))
        #expect(script.contains("messageId: 7"))
        #expect(script.contains("WebChannelMessageToContent"))
        #expect(AccountWebChannel.replyScript(for: .signedIn(code: "a", state: "b")) == nil)
    }
}

struct SpacesAssemblyTests {
    private func record(_ kind: String, _ data: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "kind": kind, "data": data])
    }

    private func tab(_ id: String, _ host: String, pinned: Bool = false, essential: Bool = false, space: String? = "work") -> Data {
        record("tab", [
            "tabId": id,
            "url": "https://\(host)/",
            "title": host,
            "pinned": pinned || essential,
            "essential": essential,
            "workspaceUuid": essential ? NSNull() : (space ?? NSNull()) as Any,
        ])
    }

    @Test func buildsTheSidebarInDesktopOrder() {
        let records = [
            tab("mail", "mail.example", essential: true),
            tab("docs", "docs.example", pinned: true),
            tab("spec", "spec.example", pinned: true),
            tab("news", "news.example"),
            tab("home", "home.example", pinned: true, space: "personal"),
            record("folder", ["folderId": "f1", "name": "Reading", "children": ["spec"]]),
            record("space", [
                "uuid": "work", "name": "Work", "icon": "💼",
                "theme": ["type": "gradient", "gradientColors": [["c": [255, 128, 0]], ["c": "#336699"]], "opacity": 0.4, "texture": 0.2],
                "children": ["docs", "f1", "news"],
            ]),
            record("space", ["uuid": "personal", "name": "Personal", "children": ["home"]]),
            record("layout", ["spaces": ["personal", "work"], "essentials": ["default": ["mail"]]]),
            // Things a reader must ignore without failing.
            record("container", ["guid": "builtin-1", "name": "Personal"]),
            record("something-new", ["x": 1]),
            try! JSONSerialization.data(withJSONObject: ["id": "gone", "deleted": true]),
        ]

        let snapshot = ZenSpacesAssembler.assemble(records: records, formatVersion: 3)

        #expect(snapshot.spaces.map(\.name) == ["Personal", "Work"])
        let work = snapshot.spaces[1]
        #expect(work.emoji == "💼")
        #expect(work.essentials.map(\.id) == ["mail"])
        #expect(work.pinned.map(\.id) == ["docs", "f1"])
        #expect(work.tabs.map(\.id) == ["news"])
        guard case .folder(let folder) = work.pinned[1] else {
            Issue.record("The second pinned row should be the folder")
            return
        }
        #expect(folder.children.map(\.id) == ["spec"])
        #expect(work.theme?.colors == [
            ZenRGB(red: 1, green: 128.0 / 255, blue: 0),
            ZenRGB(red: 0x33 / 255.0, green: 0x66 / 255.0, blue: 0x99 / 255.0),
        ])
        #expect(work.theme?.opacity == 0.4)
        // No colour is marked primary, so Zen takes the middle one. It was typed in by hand,
        // which Zen answers with the system's accent.
        #expect(work.theme?.dominant == nil)
        #expect(Set(snapshot.allTabs.map(\.id)) == ["mail", "docs", "spec", "news", "home"])
    }

    @Test func takesASpacesAccentFromItsPrimaryColour() {
        let records = [
            record("space", [
                "uuid": "s", "name": "Space",
                "theme": [
                    "gradientColors": [["c": [10, 20, 30]], ["c": [51, 102, 153], "isPrimary": true], ["c": [200, 0, 0]]],
                    "opacity": 0.5,
                ],
            ]),
            record("space", [
                "uuid": "t", "name": "Other",
                "theme": ["gradientColors": [["c": [10, 20, 30]], ["c": [0, 255, 0]], ["c": [200, 0, 0]]]],
            ]),
        ]
        let spaces = ZenSpacesAssembler.assemble(records: records, formatVersion: 3).spaces
        let byName = Dictionary(uniqueKeysWithValues: spaces.map { ($0.name, $0) })
        #expect(byName["Space"]?.theme?.dominant == ZenRGB(red: 0.2, green: 0.4, blue: 0.6))
        // Without a primary colour it is the middle one.
        #expect(byName["Other"]?.theme?.dominant == ZenRGB(red: 0, green: 1, blue: 0))
    }

    @Test func skipsAddressesAPhoneCannotOpen() {
        let records = [
            record("tab", ["tabId": "a", "url": "about:config", "title": "Config", "workspaceUuid": "s"]),
            record("tab", ["tabId": "b", "url": "https://example.com/", "title": "Example", "workspaceUuid": "s"]),
            record("space", ["uuid": "s", "name": "Space", "children": ["a", "b"]]),
        ]
        let snapshot = ZenSpacesAssembler.assemble(records: records)
        #expect(snapshot.spaces.first?.tabs.map(\.id) == ["b"])
    }

    @Test func survivesFoldersThatContainEachOther() {
        let records = [
            record("folder", ["folderId": "a", "name": "A", "children": ["b"]]),
            record("folder", ["folderId": "b", "name": "B", "children": ["a"]]),
            record("space", ["uuid": "s", "name": "Space", "children": ["a"]]),
        ]
        let snapshot = ZenSpacesAssembler.assemble(records: records)
        #expect(snapshot.spaces.first?.pinned.count == 1)
    }

    @Test func readsOtherDevicesTabs() {
        let tabs = try! JSONSerialization.data(withJSONObject: [
            "id": "client-1",
            "tabs": [
                ["title": "Zen", "urlHistory": ["https://zen-browser.app/"], "lastUsed": 1_760_000_000],
                ["title": "Settings", "urlHistory": ["about:preferences"]],
            ],
        ])
        let clients = try! JSONSerialization.data(withJSONObject: ["id": "client-1", "name": "Desk Mac", "type": "desktop"])

        let devices = RemoteDevicesAssembler.assemble(tabRecords: [tabs], clientRecords: [clients])

        #expect(devices.map(\.name) == ["Desk Mac"])
        #expect(devices.first?.tabs.map(\.title) == ["Zen"])
        #expect(devices.first?.isMobile == false)
    }
}
