import SwiftUI
import UIKit
import ZenDesign
import ZenSync

/// A short message that appears above the bar and leaves by itself.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    var symbol: String
    var text: String
    /// Where tapping it goes, when there is somewhere to go.
    var opens: AppModel.Sheet?
}

/// What is on screen and how it got there. Every open, close and reveal goes through here, so
/// each one has exactly one animation and overlays can never disagree about who is showing.
@MainActor
@Observable
final class AppModel {
    enum SearchMode: Equatable {
        /// Whatever is typed opens beside the current page.
        case newTab
        /// Editing the address of the page on screen.
        case currentTab
    }

    enum Sheet: String, Identifiable {
        case spaces, settings, siteSettings, downloads
        var id: String { rawValue }
    }

    let settings = AppSettings()
    let tabs = TabStore()
    let account = AccountStore()
    let downloads = DownloadStore()
    let blocker = ContentBlocker()

    private(set) var search: SearchMode?
    private(set) var isMenuOpen = false
    private(set) var isChromeHidden = false
    /// The last tab sent to the computer and how it went, for the Spaces view to show.
    private(set) var sendStatus: SendStatus?
    var sheet: Sheet?
    /// The article the reader is showing.
    var reader: ReaderArticle?
    /// While on, tabs opened from the search sheet are private. Never saved: every launch
    /// starts with it off.
    var opensPrivateTabs = false
    private(set) var notice: Notice?

    /// The tab deck stays in the tree while it zooms out, then leaves it.
    private(set) var isOverviewMounted = false
    /// 0 is "zoomed into the card that is the current page", 1 is the deck at rest.
    private(set) var overviewProgress: Double = 0
    private(set) var overviewAnchor = UnitPoint(x: 0.5, y: 0.4)
    /// How much the deck is enlarged at progress 0, so the card being zoomed covers the screen.
    private(set) var overviewZoom: CGFloat = 1 / TabDeckLayout.cardScale
    /// The zoom onto the card in focus, for closing onto it from anywhere.
    private var overviewRestingZoom: TabDeckLayout.Zoom?
    /// The tab the deck is closing onto. The deck glides to that card as it zooms in.
    private(set) var overviewTarget: UUID?

    /// The bar wears the deck's controls from the moment the deck opens until it starts to
    /// close, so they change with the zoom and not after it.
    var showsDeckControls: Bool { isOverviewMounted && overviewTarget == nil }

    /// How far the page menu's address capsule travels from the bar's control line to where it
    /// rests, so the bar's controls can ride up with it. Set by the menu as it measures itself.
    @ObservationIgnored var menuRise: CGFloat = 0

    @ObservationIgnored var onStatusBarChange: (() -> Void)?
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var noticeTimer: Task<Void, Never>?
    @ObservationIgnored private var warming: Task<Void, Never>?

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        tabs.services = BrowsingServices(blocker: blocker, downloads: downloads, settings: settings)
        tabs.onChromeRequest = { [weak self] hidden in self?.setChromeHidden(hidden) }
        tabs.restoreSession()
        tabs.archiveInactive(olderThan: settings.archiveInterval.seconds)

        blocker.onReady = { [weak self] in self?.tabs.applyBlockingSettings(reloadsLoadedPage: true) }
        Task { await blocker.prepare() }
        downloads.onEvent = { [weak self] event in self?.report(event) }

        // Part of the first frame, so it is simply there: launch is not a moment to animate.
        if settings.opensKeyboardOnLaunch { search = .newTab }
        // The first new tab should not pay for building its web view.
        tabs.prepareSpare(after: .seconds(1))
    }

    func didBecomeActive() {
        tabs.archiveInactive(olderThan: settings.archiveInterval.seconds)
        // No sync here: the account is only read while the Spaces view is open.
    }

    func willResignActive() {
        tabs.active?.captureSnapshot()
        tabs.persistNow(waits: true)
    }

    // MARK: Spaces

    var spaces: [ZenSpace] { account.snapshot?.spaces.spaces ?? [] }

    var currentSpace: ZenSpace? {
        spaces.first { $0.id == settings.currentSpaceID } ?? spaces.first
    }

    /// The colours the chrome wears: the current Space's, as on desktop. Before there is a
    /// Space, it is what Zen paints in a window that has none.
    var gradient: ZenGradient {
        guard let space = currentSpace else { return .blank }
        return ZenGradient(space.theme)
    }

    // MARK: Status bar

    /// Light text over a dark page, dark over a light one. The deck uses the system's choice.
    /// Light or dark to match the page, for the glass that sits on it (the bar, the page menu),
    /// as Arc Search does: dark glass on a dark page even with the phone in light mode. Nil
    /// before the page has a colour of its own.
    var pageColorScheme: ColorScheme? {
        guard let brightness = tabs.active?.topBrightness else { return nil }
        return brightness < 0.55 ? .dark : .light
    }

    var statusBarStyle: UIStatusBarStyle {
        guard !isOverviewMounted, let brightness = tabs.active?.topBrightness else { return .default }
        return brightness < 0.55 ? .lightContent : .darkContent
    }

    // MARK: Search

    func presentSearch(_ mode: SearchMode) {
        guard search == nil else { return }
        zenAnimate(ZenMotion.ontoKeyboard) {
            isMenuOpen = false
            search = mode
        }
        // Typing takes a while; the tab it opens gets a web view made in the meantime.
        if mode == .newTab { tabs.prepareSpare() }
    }

    /// - Parameter velocity: for a flick, finger speed divided by the distance left to travel.
    func dismissSearch(velocity: Double = 0) {
        guard search != nil else { return }
        // Let go of the keyboard first so it leaves together with the sheet.
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        zenAnimate(velocity > 0 ? ZenMotion.fling(velocity: velocity) : ZenMotion.withKeyboard) {
            search = nil
        }
    }

    /// Goes to what was typed: an address if it reads like one, otherwise a search.
    func submit(_ text: String) {
        guard let url = URLResolver.destination(for: text, engine: settings.searchEngine) else { return }
        navigate(to: url)
    }

    /// Follows the sheet's mode: a new tab, or the current one.
    func navigate(to url: URL) {
        if search == .currentTab, let tab = tabs.active {
            tab.load(url)
        } else {
            tabs.active?.captureSnapshot()
            tabs.open(url, isPrivate: opensPrivateTabs)
        }
        showActivePage()
    }

    func switchTo(_ tab: BrowserTab) {
        tabs.active?.captureSnapshot()
        tabs.activate(tab)
        showActivePage()
    }

    /// Opens a link that came from outside the page: a synced tab, another device, another app.
    func open(_ url: URL) {
        if let existing = tabs.tabs.first(where: { !$0.isPrivate && $0.url == url }) {
            tabs.activate(existing)
        } else {
            tabs.active?.captureSnapshot()
            tabs.open(url)
        }
        // Whatever asked is covering the screen and on its way out, so the deck behind it
        // needs no zoom of its own.
        sheet = nil
        isChromeHidden = false
        isOverviewMounted = false
        overviewProgress = 0
        dismissSearch()
    }

    /// Puts away whatever is over the page, so the tab just chosen is what is on screen.
    private func showActivePage() {
        isChromeHidden = false
        dismissSearch()
        if isOverviewMounted { closeOverview() }
    }

    // MARK: Page menu

    func toggleMenu() {
        isMenuOpen ? closeMenu() : openMenu()
    }

    func openMenu() {
        guard !isMenuOpen, tabs.active != nil else { return }
        ZenHaptics.tap()
        zenAnimate(ZenMotion.sheetOpen) { isMenuOpen = true }
    }

    func closeMenu() {
        guard isMenuOpen else { return }
        zenAnimate(ZenMotion.sheetClose) { isMenuOpen = false }
    }

    // MARK: Tab deck

    func openOverview() {
        guard !isOverviewMounted else { return }
        ZenHaptics.tap()
        let mount: @MainActor @Sendable () -> Void = { [self] in
            isChromeHidden = false
            isMenuOpen = false
            overviewProgress = 0
            overviewTarget = nil
            isOverviewMounted = true
        }
        // The card must show the page exactly as it is now, or the zoom would jump. A replica
        // of the screen is ready at once; WebKit's own picture takes a moment longer, so it is
        // taken alongside for the card to keep, instead of holding the deck back for it.
        guard let tab = tabs.active else { return mount() }
        if let replica = tab.makeReplica() {
            tab.replica = replica
            mount()
            tab.captureSnapshot()
        } else {
            tab.captureSnapshot(completion: mount)
        }
    }

    /// The deck is laid out and invisible; zoom out from the current page's card, `opening`,
    /// which need not be the card in focus.
    func overviewDidAppear(opening: TabDeckLayout.Zoom, resting: TabDeckLayout.Zoom, focus: Int) {
        overviewAnchor = opening.anchor
        overviewZoom = opening.scale
        overviewRestingZoom = resting
        zenAnimate(ZenMotion.overviewOpen) {
            overviewProgress = 1
        } completion: { [self] in
            warmUp(around: focus)
        }
    }

    /// A finger is on the deck: making web views now would make it stutter.
    func pauseWarming() {
        warming?.cancel()
        warming = nil
    }

    /// Loads the card in focus and its neighbours out of sight, one at a time once the deck is
    /// still, so whichever is tapped is already drawn and the zoom lands on the live page.
    func warmUp(around index: Int) {
        warming?.cancel()
        let all = tabs.tabs
        let candidates = [index, index + 1, index - 1].filter(all.indices.contains).map { all[$0] }
        warming = Task { [weak self] in
            for tab in candidates {
                guard let self, !Task.isCancelled, self.isOverviewMounted, self.overviewTarget == nil else { return }
                // Making a web view holds the main thread for a moment; one per pause, so the
                // deck never stutters under a finger.
                if self.tabs.warm(tab) { try? await Task.sleep(for: .milliseconds(150)) }
            }
        }
    }

    /// Zooms into `tab`'s card and shows it, or the current tab when none is given.
    ///
    /// With `zoom`, the deck zooms straight into that card where it lies, as Arc does when a
    /// card is tapped. Without, it zooms into the card in focus while the deck glides the
    /// tab's card there (for a tab chosen somewhere else, such as a new one from search).
    func closeOverview(selecting tab: BrowserTab? = nil, zoom: TabDeckLayout.Zoom? = nil) {
        guard isOverviewMounted else { return }
        warming?.cancel()
        if let tab { tabs.activate(tab) }
        // Scale is 1 at this instant, so moving the anchor is invisible.
        if let zoom = zoom ?? overviewRestingZoom {
            overviewAnchor = zoom.anchor
            overviewZoom = zoom.scale
        }
        // With no tab left there is nothing to glide to, but the bar still has to change.
        overviewTarget = tabs.activeID ?? UUID()
        zenAnimate(ZenMotion.overviewClose) {
            overviewProgress = 0
        } completion: { [self] in
            // Reopened before the zoom finished: leave it alone.
            guard overviewProgress == 0 else { return }
            isOverviewMounted = false
            tabs.coolDown()
            for tab in tabs.tabs where tab.replica != nil { tab.replica = nil }
            tabs.releaseSnapshots()
        }
    }

    // MARK: Bar

    func setChromeHidden(_ hidden: Bool) {
        guard hidden != isChromeHidden else { return }
        if hidden, isMenuOpen || isOverviewMounted || search != nil { return }
        zenAnimate(ZenMotion.chrome) { isChromeHidden = hidden }
    }

    // MARK: Reader

    func openReader(for tab: BrowserTab) {
        Task {
            if let article = await tab.readerArticle() {
                reader = article
            } else {
                show(Notice(symbol: "text.justify.left", text: "No article found on this page"))
            }
        }
    }

    /// A link tapped inside the reader carries on in the tab the article came from.
    func openFromReader(_ url: URL) {
        tabs.active?.load(url)
    }

    // MARK: Blocking

    /// Call after any change to what is blocked, so open pages follow it.
    func blockingSettingsChanged() {
        tabs.applyBlockingSettings(reloadsLoadedPage: true)
    }

    // MARK: Send Tab

    /// Whether `tab` can be handed to the computer: a web page in an ordinary tab.
    func canSendToComputer(_ tab: BrowserTab?) -> Bool {
        guard account.isSignedIn, let tab, !tab.isPrivate, let scheme = tab.url?.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    struct SendStatus: Equatable {
        enum State: Equatable {
            case sending
            case sent(to: String)
            case failed(String)
        }
        var url: URL
        var state: State
    }

    /// Opens `tab` in Zen on the computer, through Firefox's Send Tab.
    func sendToComputer(_ tab: BrowserTab) {
        guard canSendToComputer(tab), let url = tab.url, sendStatus?.state != .sending else { return }
        sendStatus = SendStatus(url: url, state: .sending)
        let title = tab.title.isEmpty ? tab.displayHost : tab.title
        Task {
            do {
                let computer = try await account.send(url: url, title: title)
                sendStatus = SendStatus(url: url, state: .sent(to: computer))
                ZenHaptics.success()
                show(Notice(symbol: "laptopcomputer", text: "Sent to \(computer)"))
            } catch {
                let reason = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                sendStatus = SendStatus(url: url, state: .failed(reason))
                show(Notice(symbol: "exclamationmark.circle", text: "Couldn’t send the tab. \(reason)"))
            }
        }
    }

    // MARK: Notices

    func show(_ notice: Notice) {
        noticeTimer?.cancel()
        zenAnimate(ZenMotion.enter(ZenMotion.Duration.popover)) { self.notice = notice }
        UIAccessibility.post(notification: .announcement, argument: notice.text)

        // Long enough to read at an unhurried pace, longer when there is something to tap.
        let words = Double(notice.text.split(separator: " ").count)
        let seconds = max(2.4, words / 3.3 + 1.4) + (notice.opens == nil ? 0 : 1.2)
        noticeTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.dismissNotice()
        }
    }

    func dismissNotice() {
        noticeTimer?.cancel()
        guard notice != nil else { return }
        zenAnimate(ZenMotion.exit(ZenMotion.Duration.popoverExit)) { notice = nil }
    }

    private func report(_ event: DownloadStore.Event) {
        switch event {
        case .started(let item):
            show(Notice(symbol: "arrow.down.circle", text: "Downloading \(item.fileName)", opens: .downloads))
        case .finished(let item):
            ZenHaptics.success()
            show(Notice(symbol: "checkmark.circle", text: "Downloaded \(item.fileName)", opens: .downloads))
        case .failed(let item):
            show(Notice(symbol: "exclamationmark.circle", text: "\(item.fileName) didn’t download", opens: .downloads))
        }
    }
}

extension ZenGradient {
    /// A Space's colours as desktop stores them. A Space with no colours is Zen's plain window.
    init(_ theme: ZenSpaceTheme?) {
        guard let theme, !theme.colors.isEmpty else {
            self = .plain
            return
        }
        self.init(
            colors: theme.colors.map { Color(red: $0.red, green: $0.green, blue: $0.blue) },
            layerAlpha: ZenGradient.layerAlpha(slider: theme.opacity),
            grain: theme.texture
        )
    }
}
