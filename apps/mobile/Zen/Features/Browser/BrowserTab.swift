import SwiftUI
import UIKit
import WebKit
import ZenDesign
import ZenSync

/// One open page. Owns its web view, which is created only when the tab is first shown, so a
/// restored session with many tabs costs nothing until each one is visited.
@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id: UUID
    var url: URL?
    var title: String
    var isLoading = false
    var progress: Double = 0
    var canGoBack = false
    var canGoForward = false
    var lastUsed: Date
    var snapshot: UIImage?
    /// The page as it was the instant the deck opened, taken without waiting for WebKit. The
    /// deck shows it over `snapshot` until the deck closes.
    var replica: UIView?
    /// The page's own colour, drawn behind the status bar so the page reaches the top edge.
    var topColor: Color?
    /// How light that colour is, 0 to 1. Decides whether the status bar text is light or dark.
    var topBrightness: Double?
    var loadFailure: String?
    private(set) var prefersDesktopSite = false
    /// A private tab keeps no history, cookies or picture on disk, and is gone when the app is.
    let isPrivate: Bool
    /// Pinned tabs are never archived.
    var isPinned: Bool
    /// The page's zoom, 1 being the size the site asked for.
    private(set) var pageZoom: Double = 1

    @ObservationIgnored weak var store: TabStore?
    @ObservationIgnored private(set) var webView: WKWebView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var scrollAnchor: CGFloat = 0
    /// Whether the web view has a page to draw yet. A tab waking from the overview does not.
    @ObservationIgnored private(set) var hasPage = false
    /// Whether the page has drawn since its web view was made, so its colours are its own and
    /// not WebKit's blank default.
    @ObservationIgnored private(set) var hasDrawn = false
    /// The blocking rules the web view has now, so they are only swapped when they change.
    @ObservationIgnored private var appliedBlocking: String?
    @ObservationIgnored private var settledSnapshot: Task<Void, Never>?

    init(
        id: UUID = UUID(),
        url: URL?,
        title: String = "",
        lastUsed: Date = .now,
        isPrivate: Bool = false,
        isPinned: Bool = false
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.lastUsed = lastUsed
        self.isPrivate = isPrivate
        self.isPinned = isPinned
        super.init()
    }

    var displayTitle: String {
        title.isEmpty ? (displayHost.isEmpty ? "New tab" : displayHost) : title
    }

    var displayHost: String {
        guard let host = url?.host else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    var isSecure: Bool { url?.scheme?.lowercased() == "https" }

    // MARK: Web view lifecycle

    /// A blank web view with the settings every tab shares. Making one is the slowest part of
    /// opening a tab, so the store keeps one made ahead of time (`TabStore.takeSpare`).
    static func makeWebView(isPrivate: Bool) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        // WKWebView's default user agent has no Safari token, and some sites then serve a
        // stripped-down "in-app browser" page.
        configuration.applicationNameForUserAgent = "Version/26.0 Mobile/15E148 Safari/604.1"
        configuration.websiteDataStore = isPrivate ? PrivateBrowsing.dataStore : .default()
        // Sized like the screen from the start, so its first layout is the one it keeps.
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return WKWebView(frame: screen?.bounds ?? CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
    }

    @discardableResult
    func materialize() -> WKWebView {
        if let webView { return webView }

        let view = (isPrivate ? nil : store?.takeSpare()) ?? Self.makeWebView(isPrivate: isPrivate)
        applyBlocking(to: view, host: url?.host)
        view.pageZoom = pageZoom
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        view.isFindInteractionEnabled = true
        view.scrollView.delegate = self
        #if DEBUG
        view.isInspectable = true
        #endif

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self, weak refresh] _ in
            self?.webView?.reload()
            refresh?.endRefreshing()
        }, for: .valueChanged)
        view.scrollView.refreshControl = refresh

        observations = [
            view.observe(\.title) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.title = view.title ?? "" }
            },
            view.observe(\.url) { [weak self] view, _ in
                MainActor.assumeIsolated { if let url = view.url { self?.url = url } }
            },
            view.observe(\.isLoading) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isLoading = view.isLoading }
            },
            view.observe(\.estimatedProgress) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.progress = view.estimatedProgress }
            },
            view.observe(\.canGoBack) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            view.observe(\.canGoForward) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            // Before its first paint a web view reports WebKit's blank default, not the page's
            // colour; taking that would flash the top of the screen on every new tab.
            view.observe(\.themeColor) { [weak self] view, _ in
                MainActor.assumeIsolated { if self?.hasDrawn == true { self?.refreshTopColor(from: view) } }
            },
            view.observe(\.underPageBackgroundColor) { [weak self] view, _ in
                MainActor.assumeIsolated { if self?.hasDrawn == true { self?.refreshTopColor(from: view) } }
            },
        ]

        webView = view
        if let url { view.load(URLRequest(url: url)) }
        return view
    }

    /// Frees the web view of a tab that has not been used for a while. The tab stays in the
    /// overview with its last picture and reloads when opened.
    func discardWebView() {
        settledSnapshot?.cancel()
        observations.removeAll()
        webView?.scrollView.delegate = nil
        webView?.removeFromSuperview()
        webView = nil
        hasPage = false
        hasDrawn = false
        appliedBlocking = nil
        isLoading = false
        canGoBack = false
        canGoForward = false
    }

    func load(_ url: URL) {
        loadFailure = nil
        self.url = url
        if let webView {
            webView.load(URLRequest(url: url))
        } else {
            materialize()
        }
    }

    func reloadOrStop() {
        guard let webView else { return }
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url == nil, let url {
            webView.load(URLRequest(url: url))
        } else {
            webView.reload()
        }
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }

    func presentFindOnPage() {
        webView?.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func toggleDesktopSite() {
        prefersDesktopSite.toggle()
        webView?.reload()
    }

    // MARK: Zoom

    private static let zoomSteps: [Double] = [0.5, 0.67, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    var canZoomIn: Bool { pageZoom < Self.zoomSteps[Self.zoomSteps.count - 1] }
    var canZoomOut: Bool { pageZoom > Self.zoomSteps[0] }

    func zoomIn() {
        setZoom(Self.zoomSteps.first { $0 > pageZoom + 0.001 } ?? pageZoom)
    }

    func zoomOut() {
        setZoom(Self.zoomSteps.last { $0 < pageZoom - 0.001 } ?? pageZoom)
    }

    func resetZoom() {
        setZoom(1)
    }

    private func setZoom(_ zoom: Double) {
        pageZoom = zoom
        webView?.pageZoom = zoom
    }

    // MARK: Blocking and reading

    /// Re-reads the blocking settings for the site on screen, then reloads so they take effect.
    func applyBlockingSettings(reload: Bool) {
        guard let webView else { return }
        applyBlocking(to: webView, host: url?.host, force: true)
        if reload { webView.reload() }
    }

    /// Gives the web view the rules for `host`. Swapping rule lists makes WebKit rebuild its
    /// matcher, so it is skipped when nothing would change, which is almost every navigation.
    private func applyBlocking(to view: WKWebView, host: String?, force: Bool = false) {
        guard let services = store?.services else { return }
        let rules = services.blocker.signature(host: host, settings: services.settings)
        guard force || rules != appliedBlocking else { return }
        services.blocker.configure(view.configuration.userContentController, host: host, settings: services.settings)
        appliedBlocking = rules
    }

    /// The page has reached the screen: from now on its own colours are real.
    func pageDidDraw() {
        guard !hasDrawn, let webView else { return }
        hasDrawn = true
        refreshTopColor(from: webView)
    }

    /// The article in this page, if it has one.
    func readerArticle() async -> ReaderArticle? {
        guard let webView, !webView.isLoading || webView.estimatedProgress > 0.6 else { return nil }
        return await ReaderExtractor.article(in: webView)
    }

    /// The page's theme colour when it declares one, otherwise its background.
    private func refreshTopColor(from view: WKWebView) {
        let color = view.themeColor ?? view.underPageBackgroundColor
        guard let color, let brightness = color.perceivedBrightness(in: view.traitCollection) else {
            topColor = nil
            topBrightness = nil
            return
        }
        topColor = Color(uiColor: color)
        topBrightness = brightness
    }

    // MARK: Picture for the tab overview

    /// The page as it is this instant, with no wait: a stand-in the system draws from what is
    /// already on screen. Nil when the page is not on screen.
    func makeReplica() -> UIView? {
        guard let webView, webView.window != nil, webView.bounds.width > 0 else { return nil }
        let replica = webView.snapshotView(afterScreenUpdates: false)
        replica?.isUserInteractionEnabled = false
        return replica
    }

    /// Takes the picture the tab overview shows, starting right away so it still works when the
    /// web view is about to leave the screen. Sized for a card, not the full screen, so a dozen
    /// of them stay cheap to keep.
    func captureSnapshot(completion: (@MainActor () -> Void)? = nil) {
        guard let webView, webView.bounds.width > 0, webView.window != nil else {
            completion?()
            return
        }
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = false
        configuration.snapshotWidth = NSNumber(value: Double(webView.bounds.width) * 0.72)
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            MainActor.assumeIsolated {
                if let self, let image {
                    self.snapshot = image
                    // A private tab's picture stays in memory and dies with the tab.
                    if !self.isPrivate { self.store?.saveSnapshot(image, for: self.id) }
                }
                completion?()
            }
        }
    }
}

// MARK: - Navigation

extension BrowserTab: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.preferredContentMode = prefersDesktopSite ? .desktop : .recommended

        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            return (.allow, preferences)
        }
        // A link marked for download, or one the person chose to download.
        if navigationAction.shouldPerformDownload {
            return (.download, preferences)
        }
        if ["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            // Blocking is decided per site, so it is settled before the site's page loads.
            if navigationAction.targetFrame?.isMainFrame == true, ["http", "https"].contains(scheme) {
                applyBlocking(to: webView, host: url.host)
            }
            return (.allow, preferences)
        }
        // Phone numbers, mail and other apps' links belong to the system. Only act on a tap,
        // never on a page redirecting by itself.
        if navigationAction.navigationType == .linkActivated {
            _ = await UIApplication.shared.open(url)
        }
        return (.cancel, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        // Anything the page cannot show, and anything the server marks as an attachment, is a file to keep.
        if !navigationResponse.canShowMIMEType { return .download }
        if let response = navigationResponse.response as? HTTPURLResponse,
           let disposition = response.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        handOver(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        handOver(download)
    }

    private func handOver(_ download: WKDownload) {
        guard let store, let downloads = store.services?.downloads else { return }
        if !hasPage, let webView {
            // Opened only to fetch a file, so there is no page to show: step aside, as Safari
            // does. The download keeps the web view until it is done.
            downloads.adopt(download, keeping: webView)
            store.closeDownloadTab(self)
        } else {
            downloads.adopt(download)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasPage = true
        loadFailure = nil
        store?.requestChrome(hidden: false)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if hasDrawn {
            refreshTopColor(from: webView)
        } else {
            pageDidDraw()
        }
        store?.persist()
        rememberPageIcon(in: webView)
        // A picture of the page once it has settled, so the tab has one however it is left.
        settledSnapshot?.cancel()
        settledSnapshot = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self, self.webView?.isLoading == false else { return }
            self.captureSnapshot()
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let failure = error as NSError
        // Cancelled loads and loads handed to another app are not failures.
        if failure.code == NSURLErrorCancelled || (failure.domain == "WebKitErrorDomain" && failure.code == 102) {
            return
        }
        loadFailure = failure.localizedDescription
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    /// Pages name their own icon; that beats guessing `/favicon.ico`.
    private func rememberPageIcon(in webView: WKWebView) {
        guard let host = webView.url?.host else { return }
        let script = """
        (function () {
          var links = Array.from(document.querySelectorAll('link[rel~="apple-touch-icon"], link[rel~="icon"]'));
          var best = links.find(function (l) { return /apple-touch-icon/.test(l.rel); }) || links[links.length - 1];
          return best ? best.href : null;
        })()
        """
        webView.evaluateJavaScript(script) { result, _ in
            MainActor.assumeIsolated {
                guard let text = result as? String, let url = URL(string: text), url.scheme == "https" else { return }
                FaviconStore.shared.remember(url, for: host)
            }
        }
    }
}

// MARK: - New windows and page dialogs

extension BrowserTab: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Links that ask for a new window open as a new tab.
        if let url = navigationAction.request.url {
            captureSnapshot()
            store?.open(url)
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        await WebDialogs.alert(source: displayHost, message: message)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await WebDialogs.confirm(source: displayHost, message: message)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await WebDialogs.prompt(source: displayHost, message: prompt, defaultText: defaultText)
    }
}

// MARK: - Hiding the bar while reading

extension BrowserTab: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollAnchor = scrollView.contentOffset.y
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Only the reader's own scrolling counts; pages scroll themselves for many reasons.
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        let offset = scrollView.contentOffset.y
        let top = -scrollView.adjustedContentInset.top
        let isScrollable = scrollView.contentSize.height > scrollView.bounds.height * 1.2

        if offset <= top + 8 || !isScrollable {
            store?.requestChrome(hidden: false)
            scrollAnchor = offset
            return
        }
        // A deliberate movement, not a wobble: the threshold also keeps the inset change that
        // follows from flipping the bar straight back.
        let travelled = offset - scrollAnchor
        if travelled > 28 {
            store?.requestChrome(hidden: true)
            scrollAnchor = offset
        } else if travelled < -28 {
            store?.requestChrome(hidden: false)
            scrollAnchor = offset
        }
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        store?.requestChrome(hidden: false)
    }
}

extension UIColor {
    /// 0 for black, 1 for white, weighted the way the eye sees it. Nil for a see-through colour.
    func perceivedBrightness(in traits: UITraitCollection) -> Double? {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha > 0.5 else {
            return nil
        }
        return Double(0.299 * red + 0.587 * green + 0.114 * blue)
    }
}

/// The page's own alert, confirm and prompt boxes, titled with the site that raised them so a
/// page cannot pass its words off as the browser's.
@MainActor
enum WebDialogs {
    static func alert(source: String, message: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            guard let presenter else { return continuation.resume() }
            let alert = UIAlertController(title: source, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in continuation.resume() })
            presenter.present(alert, animated: true)
        }
    }

    static func confirm(source: String, message: String) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            guard let presenter else { return continuation.resume(returning: false) }
            let alert = UIAlertController(title: source, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in continuation.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
    }

    static func prompt(source: String, message: String, defaultText: String?) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            guard let presenter else { return continuation.resume(returning: nil) }
            let alert = UIAlertController(title: source, message: message, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: nil) })
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
                continuation.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            presenter.present(alert, animated: true)
        }
    }

    private static var presenter: UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var controller = scene?.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
