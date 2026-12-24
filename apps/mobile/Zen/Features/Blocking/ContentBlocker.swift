import Foundation
import Observation
import WebKit

/// Ad, tracker and cookie-banner blocking, done by WebKit itself.
///
/// The rules are the public EasyList family, converted to WebKit's content-blocker format when
/// the app is built (`scripts/update-blocklists.sh`). WebKit compiles each list once and keeps
/// the result on disk; after that, blocking costs nothing per page and no page content ever
/// passes through this app's code.
@MainActor
@Observable
final class ContentBlocker {
    enum List: String, CaseIterable {
        /// EasyList and AdGuard's mobile ads list.
        case ads
        /// EasyPrivacy.
        case privacy
        /// EasyList Cookie List.
        case cookies
    }

    enum Status: Equatable {
        case preparing
        case ready
        case failed(String)
    }

    private(set) var status: Status = .preparing
    /// When the bundled lists were built, and how many rules each holds.
    private(set) var manifest: Manifest?

    @ObservationIgnored private var compiled: [List: WKContentRuleList] = [:]
    @ObservationIgnored private var hasStarted = false
    /// Called once the lists are usable, so pages already open can take them.
    @ObservationIgnored var onReady: (() -> Void)?

    struct Manifest: Decodable {
        var version: String
        var builtAt: String
        var rules: [String: Int]

        var totalRules: Int { rules.values.reduce(0, +) }
    }

    /// Loads the compiled lists, compiling any that are new. The first run takes a few
    /// seconds, off the main thread, and pages opened meanwhile simply load unblocked.
    func prepare() async {
        guard !hasStarted else { return }
        hasStarted = true

        guard let manifestURL = Bundle.main.url(forResource: "manifest", withExtension: "json", subdirectory: "Blocklists"),
              let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data)
        else {
            status = .failed("The block lists are missing from this build.")
            return
        }
        self.manifest = manifest

        guard let store = WKContentRuleListStore.default() else {
            status = .failed("WebKit’s rule store is unavailable.")
            return
        }
        do {
            for list in List.allCases {
                let identifier = "zen.\(list.rawValue).\(manifest.version)"
                if let existing = try? await store.contentRuleList(forIdentifier: identifier) {
                    compiled[list] = existing
                    continue
                }
                guard let url = Bundle.main.url(forResource: list.rawValue, withExtension: "json", subdirectory: "Blocklists") else {
                    continue
                }
                let rules = try await Task.detached(priority: .utility) {
                    try String(contentsOf: url, encoding: .utf8)
                }.value
                compiled[list] = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: rules)
            }
            // Lists compiled for an earlier build are dead weight.
            let current = Set(List.allCases.map { "zen.\($0.rawValue).\(manifest.version)" })
            for identifier in await store.availableIdentifiers() ?? [] where identifier.hasPrefix("zen.") && !current.contains(identifier) {
                try? await store.removeContentRuleList(forIdentifier: identifier)
            }
            status = .ready
            onReady?()
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// Makes a page's blocking match the settings for the site it is about to show.
    func configure(_ controller: WKUserContentController, host: String?, settings: AppSettings) {
        controller.removeAllContentRuleLists()
        guard settings.blocksAds, !isUnblocked(host, in: settings) else { return }
        for list in [List.ads, .privacy] {
            if let rules = compiled[list] { controller.add(rules) }
        }
        if settings.hidesCookieBanners, let rules = compiled[.cookies] {
            controller.add(rules)
        }
    }

    /// Names the rules `configure` would give a page on `host`, so a page that already has them
    /// is left alone.
    func signature(host: String?, settings: AppSettings) -> String {
        guard settings.blocksAds, !isUnblocked(host, in: settings) else { return "off" }
        return "on.\(compiled.count).\(settings.hidesCookieBanners)"
    }

    func isUnblocked(_ host: String?, in settings: AppSettings) -> Bool {
        guard let host = host?.lowercased() else { return false }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return settings.unblockedHosts.contains(bare)
    }

    func setBlocking(_ isOn: Bool, forHost host: String, in settings: AppSettings) {
        let lowered = host.lowercased()
        let bare = lowered.hasPrefix("www.") ? String(lowered.dropFirst(4)) : lowered
        if isOn {
            settings.unblockedHosts.remove(bare)
        } else {
            settings.unblockedHosts.insert(bare)
        }
    }
}
