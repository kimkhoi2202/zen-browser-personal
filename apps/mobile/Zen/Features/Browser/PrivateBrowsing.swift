import WebKit

/// The one data store every private tab shares, so signing in on one private tab carries to
/// the next, as people expect. It lives in memory only, and is thrown away as soon as the last
/// private tab closes.
@MainActor
enum PrivateBrowsing {
    private static var store: WKWebsiteDataStore?

    static var dataStore: WKWebsiteDataStore {
        if let store { return store }
        let fresh = WKWebsiteDataStore.nonPersistent()
        store = fresh
        return fresh
    }

    /// Forgets everything private tabs did. Called when none are left.
    static func reset() {
        store = nil
    }
}
