import SwiftUI
import WebKit
import ZenDesign

/// The page itself, edge to edge. Load progress is drawn by the bar, on its top edge.
struct BrowserScreen: View {
    @Environment(AppModel.self) private var model
    let insets: EdgeInsets
    /// How much of the page's bottom edge the bar covers right now.
    let obscuredBottom: CGFloat

    var body: some View {
        if let tab = model.tabs.active {
            ZStack(alignment: .top) {
                // The page's own colour runs up behind the status bar.
                // Animated as one page changes colour, never as one tab gives way to another.
                (tab.topColor ?? ZenColor.canvas)
                    .zenAnimation(ZenMotion.state, value: tab.topColor)
                    .id(tab.id)

                ZStack(alignment: .top) {
                    WebViewHost(
                        tab: tab,
                        warm: model.tabs.warmTabs,
                        obscuredBottom: obscuredBottom,
                        isCovered: model.isMenuOpen || model.isOverviewMounted || model.search != nil
                    )
                    if let failure = tab.loadFailure {
                        LoadFailureView(host: tab.displayHost, reason: failure) { tab.reloadOrStop() }
                    }
                }
                .padding(.top, insets.top)
            }
        } else {
            StartView()
        }
    }
}

/// Hosts whichever tab is active, and the tabs being loaded ahead of time just out of sight
/// beside it. Switching tabs swaps the web view in place with no animation: it happens too
/// often for motion to be anything but delay.
private struct WebViewHost: UIViewRepresentable {
    let tab: BrowserTab
    let warm: [BrowserTab]
    let obscuredBottom: CGFloat
    /// Something is drawn over the page; assistive technology should not reach beneath it.
    let isCovered: Bool

    func makeUIView(context: Context) -> WebContainerView {
        WebContainerView()
    }

    func updateUIView(_ container: WebContainerView, context: Context) {
        container.keepWarm(warm.compactMap(\.webView))
        container.show(tab)
        container.setObscuredBottom(obscuredBottom)
        container.accessibilityElementsHidden = isCovered
    }
}

private final class WebContainerView: UIView {
    private weak var current: WKWebView?
    /// Pages loading just past the right edge, where they draw as if on screen.
    private var warm: [WKWebView] = []
    private var cover: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        current?.frame = bounds
        cover?.frame = bounds
        for view in warm where view !== current { view.frame = bounds.offsetBy(dx: bounds.width, dy: 0) }
    }

    /// Puts these web views in the window off to the side so they load and paint before they are
    /// asked for; drops the ones no longer wanted there.
    func keepWarm(_ views: [WKWebView]) {
        for view in warm where view !== current && !views.contains(where: { $0 === view }) {
            if view.superview === self { view.removeFromSuperview() }
        }
        warm = views
        for view in views where view !== current && view.superview !== self {
            view.autoresizingMask = []
            view.frame = bounds.offsetBy(dx: bounds.width, dy: 0)
            insertSubview(view, at: 0)
        }
    }

    func show(_ tab: BrowserTab) {
        let webView = tab.materialize()
        guard webView !== current else { return }
        UIView.performWithoutAnimation {
            if let old = current, old.superview === self, !warm.contains(where: { $0 === old }) {
                old.removeFromSuperview()
            } else if let old = current {
                old.frame = bounds.offsetBy(dx: bounds.width, dy: 0)
            }
            // A page already drawing in the window, having painted, can simply step forward.
            let isDrawing = webView.superview === self && tab.hasDrawn
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            webView.frame = bounds
            if webView.superview !== self { addSubview(webView) } else { bringSubviewToFront(webView) }
            current = webView
            removeCover()
            if !isDrawing { coverUntilDrawn(tab, webView) }
        }
    }

    /// A web view that was off screen draws nothing for a few hundred milliseconds after it
    /// returns, and a new one is blank white until its page arrives. The tab's last picture, or
    /// failing that its colour, stands in until the page has painted, then fades away.
    private func coverUntilDrawn(_ tab: BrowserTab, _ webView: WKWebView) {
        let view: UIView
        if let picture = tab.snapshot {
            let image = UIImageView(image: picture)
            image.contentMode = .scaleAspectFill
            view = image
        } else {
            view = UIView()
            view.backgroundColor = UIColor(tab.topColor ?? ZenColor.canvas)
        }
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.clipsToBounds = true
        // Touches go straight through to the page underneath.
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        addSubview(view)
        cover = view
        uncover(view, tab: tab, webView: webView, checksLeft: 80)
    }

    private func removeCover() {
        cover?.layer.removeAllAnimations()
        cover?.removeFromSuperview()
        cover = nil
    }

    private func uncover(_ view: UIView, tab: BrowserTab, webView: WKWebView, checksLeft: Int) {
        let reveal: @MainActor @Sendable () -> Void = { [weak self, weak view, weak tab] in
            guard let self, let view, self.cover === view else { return }
            self.cover = nil
            tab?.pageDidDraw()
            UIView.animate(withDuration: 0.15, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
                view.alpha = 0
            } completion: { _ in
                view.removeFromSuperview()
            }
        }
        // Still fetching its page: look again shortly, and give up after a while so a dead
        // link shows its own error.
        guard tab.hasPage || checksLeft == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak view, weak tab, weak webView] in
                guard let self, let view, let tab, let webView, self.cover === view else { return }
                self.uncover(view, tab: tab, webView: webView, checksLeft: checksLeft - 1)
            }
            return
        }
        // Once the document is parsed, two frames inside the page is when its drawing has
        // reached the screen.
        let painted = """
        if (document.readyState === "loading") {
            await new Promise(function (done) { document.addEventListener("DOMContentLoaded", done, { once: true }); });
        }
        await new Promise(function (done) { requestAnimationFrame(function () { requestAnimationFrame(done); }); });
        """
        webView.callAsyncJavaScript(painted, arguments: [:], in: nil, in: .defaultClient) { _ in reveal() }
        // A page that never answers must not keep its stand-in.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: reveal)
    }

    /// Tells the page how much of its bottom is under the bar, so its own fixed footers sit
    /// above the bar while ordinary content still scrolls beneath the glass.
    func setObscuredBottom(_ inset: CGFloat) {
        guard let current, current.obscuredContentInsets.bottom != inset else { return }
        var insets = current.obscuredContentInsets
        insets.bottom = inset
        current.obscuredContentInsets = insets
    }
}

private struct LoadFailureView: View {
    let host: String
    let reason: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(host.isEmpty ? "This page didn’t load" : "\(host) didn’t load")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(ZenColor.textPrimary)
                .multilineTextAlignment(.center)
            Text(reason)
                .font(.system(size: 15))
                .foregroundStyle(ZenColor.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try again", action: retry)
                .buttonStyle(.primary)
                .padding(.top, 12)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ZenColor.canvas)
    }
}

/// What the app shows with no tabs open: the Space's colours, Zen's rings, and the one thing
/// to do next.
private struct StartView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            SpaceBackdrop(gradient: model.gradient)
            VStack(spacing: 0) {
                ZenRings()
                    .filled(ZenColor.textPrimary)
                    .frame(width: 72, height: 72)
                    .accessibilityHidden(true)
                Text("Nothing open")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(ZenColor.textPrimary)
                    .padding(.top, 22)
                Text("Tap + to search or enter an address.")
                    .font(.system(size: 15))
                    .foregroundStyle(ZenColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 6)
            }
            .padding(32)
            // Sits a little above centre, clear of the bar.
            .padding(.bottom, 80)
        }
    }
}
