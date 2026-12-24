import Foundation
import Observation
import UIKit
import WebKit

struct ArchivedTab: Codable, Identifiable, Hashable {
    var id: UUID
    var url: URL
    var title: String
    var archivedAt: Date
}

/// What a tab needs from the rest of the app to load a page.
@MainActor
struct BrowsingServices {
    let blocker: ContentBlocker
    let downloads: DownloadStore
    let settings: AppSettings
}

/// The open tabs, which one is showing, and the tabs that aged out into the archive.
@MainActor
@Observable
final class TabStore {
    private(set) var tabs: [BrowserTab] = []
    private(set) var activeID: UUID?
    private(set) var archived: [ArchivedTab] = []
    /// Tabs loading out of sight while the deck is open, so the ones the person is likely to
    /// choose are already drawn when the deck zooms into them.
    private(set) var warmIDs: [UUID] = []

    /// Called when the reader scrolls: true to tuck the bar away, false to bring it back.
    @ObservationIgnored var onChromeRequest: ((Bool) -> Void)?
    @ObservationIgnored var services: BrowsingServices?

    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private let snapshotsDirectory: URL
    /// The next tab's web view, made during a quiet moment.
    @ObservationIgnored private var spare: WKWebView?
    @ObservationIgnored private var spareTask: Task<Void, Never>?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    /// Writes happen in order, off the main thread.
    @ObservationIgnored private let writer = DispatchQueue(label: "zen.tabs.write", qos: .utility)
    /// Web views are the expensive part of a tab. Keep the most recent few alive.
    private let liveWebViewLimit = 8
    private let archiveLimit = 200

    init() {
        let fileManager = FileManager.default
        let support = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        let caches = (try? fileManager.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        stateURL = support.appendingPathComponent("tabs.json")
        snapshotsDirectory = caches.appendingPathComponent("tab-snapshots", isDirectory: true)
        try? fileManager.createDirectory(at: snapshotsDirectory, withIntermediateDirectories: true)
    }

    var active: BrowserTab? {
        tabs.first { $0.id == activeID }
    }

    var warmTabs: [BrowserTab] {
        warmIDs.compactMap { id in tabs.first { $0.id == id } }
    }

    // MARK: Getting pages ready ahead of time

    /// Starts loading `tab` out of sight. Returns whether it had to make a web view.
    @discardableResult
    func warm(_ tab: BrowserTab) -> Bool {
        guard tab.id != activeID, !warmIDs.contains(tab.id) else { return false }
        let isNew = tab.webView == nil
        tab.materialize()
        warmIDs.append(tab.id)
        // A handful at most: each one is a live page.
        if warmIDs.count > 4 { warmIDs.removeFirst(warmIDs.count - 4) }
        trimLiveWebViews()
        return isNew
    }

    /// The deck has closed: the warmed pages leave the screen but stay loaded.
    func coolDown() {
        guard !warmIDs.isEmpty else { return }
        warmIDs.removeAll()
    }

    /// Makes the next tab's web view once the app has a quiet moment.
    func prepareSpare(after delay: Duration = .milliseconds(400)) {
        guard spare == nil, spareTask == nil else { return }
        spareTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            self.spareTask = nil
            if self.spare == nil { self.spare = BrowserTab.makeWebView(isPrivate: false) }
        }
    }

    func takeSpare() -> WKWebView? {
        guard let view = spare else { return nil }
        spare = nil
        // The one after it, made once this tab has settled.
        prepareSpare(after: .seconds(2))
        return view
    }

    /// The tabs to draw in the bar's little stack: most recently used last, at most three.
    var recentTabs: [BrowserTab] {
        Array(tabs.sorted { $0.lastUsed < $1.lastUsed }.suffix(3))
    }

    // MARK: Opening and closing

    @discardableResult
    func open(_ url: URL, activate: Bool = true, isPrivate: Bool = false) -> BrowserTab {
        let tab = BrowserTab(url: url, isPrivate: isPrivate)
        tab.store = self
        // A new tab lands beside the one it came from, as it does on desktop.
        if let index = tabs.firstIndex(where: { $0.id == activeID }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        if activate {
            self.activate(tab)
        } else {
            persist()
        }
        return tab
    }

    func activate(_ tab: BrowserTab) {
        activeID = tab.id
        tab.lastUsed = .now
        tab.materialize()
        trimLiveWebViews()
        persist()
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.discardWebView()
        tabs.remove(at: index)
        try? FileManager.default.removeItem(at: snapshotURL(for: tab.id))
        forgetPrivateSessionIfUnused()
        if activeID == tab.id {
            // Fall to the neighbour that slides into the gap.
            let neighbour = tabs.indices.contains(index) ? tabs[index] : tabs.last
            activeID = neighbour?.id
            neighbour?.lastUsed = .now
        }
        persist()
    }

    /// Removes a tab that became a download before it showed anything, and returns to the tab
    /// it was opened from.
    func closeDownloadTab(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasActive = activeID == tab.id
        tab.discardWebView()
        tabs.remove(at: index)
        forgetPrivateSessionIfUnused()
        if wasActive {
            // New tabs open beside the one they came from.
            if let opener = index > 0 ? tabs[index - 1] : tabs.first {
                activate(opener)
            } else {
                activeID = nil
            }
        }
        persist()
    }

    func closeAll() {
        for tab in tabs {
            tab.discardWebView()
            try? FileManager.default.removeItem(at: snapshotURL(for: tab.id))
        }
        tabs.removeAll()
        activeID = nil
        forgetPrivateSessionIfUnused()
        persist()
    }

    func closePrivateTabs() {
        for tab in tabs.filter(\.isPrivate) { close(tab) }
    }

    func setPinned(_ isPinned: Bool, for tab: BrowserTab) {
        tab.isPinned = isPinned
        persist()
    }

    /// Every page already open picks up a change to the blocking settings. Only the page on
    /// screen is loaded again; the others follow the new rules from their next load.
    func applyBlockingSettings(reloadsLoadedPage: Bool) {
        for tab in tabs where tab.webView != nil {
            tab.applyBlockingSettings(reload: reloadsLoadedPage && tab.id == activeID && tab.hasPage)
        }
    }

    private func forgetPrivateSessionIfUnused() {
        if !tabs.contains(where: \.isPrivate) { PrivateBrowsing.reset() }
    }

    func requestChrome(hidden: Bool) {
        onChromeRequest?(hidden)
    }

    // MARK: Archive

    /// Moves tabs nobody has looked at for `interval` into the archive. The tab on screen stays.
    func archiveInactive(olderThan interval: TimeInterval?) {
        guard let interval else { return }
        let cutoff = Date.now.addingTimeInterval(-interval)
        let stale = tabs.filter { $0.id != activeID && !$0.isPinned && !$0.isPrivate && $0.lastUsed < cutoff }
        guard !stale.isEmpty else { return }
        for tab in stale {
            if let url = tab.url {
                archived.insert(ArchivedTab(id: tab.id, url: url, title: tab.displayTitle, archivedAt: .now), at: 0)
            }
            tab.discardWebView()
            try? FileManager.default.removeItem(at: snapshotURL(for: tab.id))
        }
        let staleIDs = Set(stale.map(\.id))
        tabs.removeAll { staleIDs.contains($0.id) }
        archived = Array(archived.prefix(archiveLimit))
        persist()
    }

    func restore(_ item: ArchivedTab) {
        archived.removeAll { $0.id == item.id }
        open(item.url)
    }

    func clearArchive() {
        archived.removeAll()
        persist()
    }

    // MARK: Pictures for the overview

    func saveSnapshot(_ image: UIImage, for id: UUID) {
        let url = snapshotURL(for: id)
        Task.detached(priority: .utility) {
            try? image.jpegData(compressionQuality: 0.72)?.write(to: url, options: .atomic)
        }
    }

    func loadSnapshot(for id: UUID) async -> UIImage? {
        let url = snapshotURL(for: id)
        return await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url) else { return nil as UIImage? }
            // Decoded here, off the main thread. Left to itself, UIKit decodes a JPEG the first
            // time it is drawn, on the main thread, in the middle of the deck's zoom.
            return UIImage(data: data, scale: 3)?.preparingForDisplay()
        }.value
    }

    /// Drops the pictures the overview loaded, keeping the few the bar's little stack shows.
    func releaseSnapshots() {
        let kept = Set(recentTabs.map(\.id))
        for tab in tabs where !kept.contains(tab.id) {
            tab.snapshot = nil
        }
    }

    private func snapshotURL(for id: UUID) -> URL {
        snapshotsDirectory.appendingPathComponent("\(id.uuidString).jpg")
    }

    private func trimLiveWebViews() {
        let live = tabs.filter { $0.webView != nil }.sorted { $0.lastUsed > $1.lastUsed }
        for tab in live.dropFirst(liveWebViewLimit) where tab.id != activeID && !warmIDs.contains(tab.id) {
            tab.discardWebView()
            tab.snapshot = nil // back to the copy on disk; the overview reloads it on demand
        }
    }

    // MARK: Persistence

    private struct StoredTab: Codable {
        var id: UUID
        var url: URL
        var title: String
        var lastUsed: Date
        var isPinned: Bool?
    }

    private struct StoredState: Codable {
        var tabs: [StoredTab]
        var activeID: UUID?
        var archived: [ArchivedTab]
    }

    /// Saves the tabs a moment from now, once a burst of changes (a page loading, a tab
    /// switching) has passed, and off the main thread.
    func persist() {
        pendingWrite?.cancel()
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    /// Saves the tabs now. `waits` blocks until the file is written, for when the app may be
    /// suspended straight after.
    func persistNow(waits: Bool = false) {
        pendingWrite?.cancel()
        pendingWrite = nil
        let state = StoredState(
            // Private tabs are never written down.
            tabs: tabs.filter { !$0.isPrivate }.compactMap { tab in
                tab.url.map {
                    StoredTab(id: tab.id, url: $0, title: tab.title, lastUsed: tab.lastUsed, isPinned: tab.isPinned ? true : nil)
                }
            },
            activeID: active?.isPrivate == true ? nil : activeID,
            archived: archived
        )
        guard let data = try? JSONEncoder().encode(state) else { return }
        let url = stateURL
        if waits {
            writer.sync { _ = try? data.write(to: url, options: .atomic) }
        } else {
            writer.async { _ = try? data.write(to: url, options: .atomic) }
        }
    }

    func restoreSession() {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(StoredState.self, from: data)
        else { return }
        tabs = state.tabs.map { stored in
            let tab = BrowserTab(
                id: stored.id, url: stored.url, title: stored.title, lastUsed: stored.lastUsed,
                isPinned: stored.isPinned ?? false
            )
            tab.store = self
            return tab
        }
        archived = state.archived
        activeID = tabs.contains { $0.id == state.activeID } ? state.activeID : tabs.last?.id

        // The bar's little stack shows these pictures from the first moment.
        for tab in recentTabs {
            Task {
                let picture = await loadSnapshot(for: tab.id)
                if tab.snapshot == nil { tab.snapshot = picture }
            }
        }
    }
}
