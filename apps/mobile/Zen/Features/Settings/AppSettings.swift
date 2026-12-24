import Foundation
import Observation

enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, brave, kagi, bing, ecosia

    var id: String { rawValue }

    var name: String {
        switch self {
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .brave: "Brave Search"
        case .kagi: "Kagi"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        }
    }

    func searchURL(for query: String) -> URL? {
        switch self {
        case .google: Self.url("https://www.google.com/search", ["q": query])
        case .duckDuckGo: Self.url("https://duckduckgo.com/", ["q": query])
        case .brave: Self.url("https://search.brave.com/search", ["q": query])
        case .kagi: Self.url("https://kagi.com/search", ["q": query])
        case .bing: Self.url("https://www.bing.com/search", ["q": query])
        case .ecosia: Self.url("https://www.ecosia.org/search", ["q": query])
        }
    }

    /// An endpoint answering in the OpenSearch suggestions shape: `["query", ["one", "two"]]`.
    func suggestionsURL(for query: String) -> URL? {
        switch self {
        case .google:
            Self.url(
                "https://suggestqueries.google.com/complete/search",
                ["client": "firefox", "ie": "utf-8", "oe": "utf-8", "q": query]
            )
        case .duckDuckGo: Self.url("https://duckduckgo.com/ac/", ["type": "list", "q": query])
        case .brave: Self.url("https://search.brave.com/api/suggest", ["q": query])
        case .kagi: Self.url("https://kagi.com/api/autosuggest", ["q": query])
        case .bing: Self.url("https://api.bing.com/osjson.aspx", ["query": query])
        case .ecosia: Self.url("https://ac.ecosia.org/autocomplete", ["type": "list", "q": query])
        }
    }

    private static func url(_ base: String, _ parameters: [String: String]) -> URL? {
        guard var components = URLComponents(string: base) else { return nil }
        components.queryItems = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, and servers read a bare "+" as a space ("c++" → "c  ").
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url
    }
}

enum ArchiveInterval: String, CaseIterable, Identifiable {
    case halfDay, day, week, month, never

    var id: String { rawValue }

    var label: String {
        switch self {
        case .halfDay: "After 12 hours"
        case .day: "After 1 day"
        case .week: "After 7 days"
        case .month: "After 30 days"
        case .never: "Never"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .halfDay: 12 * 3600
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        case .month: 30 * 24 * 3600
        case .never: nil
        }
    }
}

/// Preferences, read once at launch so the first frame already shows the saved state.
@MainActor
@Observable
final class AppSettings {
    var searchEngine: SearchEngine {
        didSet { defaults.set(searchEngine.rawValue, forKey: Key.searchEngine) }
    }

    var showsSearchSuggestions: Bool {
        didSet { defaults.set(showsSearchSuggestions, forKey: Key.searchSuggestions) }
    }

    var opensKeyboardOnLaunch: Bool {
        didSet { defaults.set(opensKeyboardOnLaunch, forKey: Key.keyboardOnLaunch) }
    }

    var archiveInterval: ArchiveInterval {
        didSet { defaults.set(archiveInterval.rawValue, forKey: Key.archiveInterval) }
    }

    /// The Space whose colours tint the app. Follows the last Space looked at.
    var currentSpaceID: String? {
        didSet { defaults.set(currentSpaceID, forKey: Key.currentSpace) }
    }

    /// Ads and trackers are stopped before they load.
    var blocksAds: Bool {
        didSet { defaults.set(blocksAds, forKey: Key.blocksAds) }
    }

    /// Cookie-consent banners are hidden where the lists know how.
    var hidesCookieBanners: Bool {
        didSet { defaults.set(hidesCookieBanners, forKey: Key.hidesCookieBanners) }
    }

    /// Sites the person has chosen to see unblocked, by host.
    var unblockedHosts: Set<String> {
        didSet { defaults.set(unblockedHosts.sorted(), forKey: Key.unblockedHosts) }
    }

    var hasDismissedSyncPrompt: Bool {
        didSet { defaults.set(hasDismissedSyncPrompt, forKey: Key.dismissedSyncPrompt) }
    }

    /// Text size in the reader, as a multiple of the default.
    var readerTextScale: Double {
        didSet { defaults.set(readerTextScale, forKey: Key.readerTextScale) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        searchEngine = defaults.string(forKey: Key.searchEngine).flatMap(SearchEngine.init(rawValue:)) ?? .google
        showsSearchSuggestions = defaults.object(forKey: Key.searchSuggestions) as? Bool ?? true
        opensKeyboardOnLaunch = defaults.object(forKey: Key.keyboardOnLaunch) as? Bool ?? false
        archiveInterval = defaults.string(forKey: Key.archiveInterval).flatMap(ArchiveInterval.init(rawValue:)) ?? .day
        currentSpaceID = defaults.string(forKey: Key.currentSpace)
        blocksAds = defaults.object(forKey: Key.blocksAds) as? Bool ?? true
        hidesCookieBanners = defaults.object(forKey: Key.hidesCookieBanners) as? Bool ?? true
        unblockedHosts = Set(defaults.stringArray(forKey: Key.unblockedHosts) ?? [])
        hasDismissedSyncPrompt = defaults.bool(forKey: Key.dismissedSyncPrompt)
        readerTextScale = defaults.object(forKey: Key.readerTextScale) as? Double ?? 1
    }

    private enum Key {
        static let searchEngine = "settings.searchEngine"
        static let searchSuggestions = "settings.searchSuggestions"
        static let keyboardOnLaunch = "settings.keyboardOnLaunch"
        static let archiveInterval = "settings.archiveInterval"
        static let currentSpace = "settings.currentSpace"
        static let blocksAds = "settings.blocksAds"
        static let hidesCookieBanners = "settings.hidesCookieBanners"
        static let unblockedHosts = "settings.unblockedHosts"
        static let dismissedSyncPrompt = "settings.dismissedSyncPrompt"
        static let readerTextScale = "settings.readerTextScale"
    }
}
