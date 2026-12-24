import SwiftUI
import WebKit
import ZenDesign

/// The article by itself: one column, comfortable type, the phone's light or dark appearance.
///
/// The article is drawn by a web view that cannot run scripts or load anything but pictures,
/// so the reader is also the quietest way to read a noisy page.
struct ReaderScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let article: ReaderArticle

    private static let scales: [Double] = [0.85, 1, 1.15, 1.3, 1.5, 1.75]

    var body: some View {
        @Bindable var settings = model.settings
        let scale = settings.readerTextScale

        GeometryReader { proxy in
            // The article scrolls under the status bar and the controls, and starts clear of both.
            ReaderWebView(article: article, textScale: scale, insets: proxy.safeAreaInsets) { link in
                dismiss()
                model.openFromReader(link)
            }
            .ignoresSafeArea()
        }
        .background(ZenColor.surface.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            // Keeps the clock readable while text passes beneath it.
            Color.clear
                .frame(height: 0)
                .background(.regularMaterial, ignoresSafeAreaEdges: .top)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 0) {
                    textSizeButton("textformat.size.smaller", label: "Smaller text", isEnabled: scale > Self.scales[0]) {
                        settings.readerTextScale = Self.scales.last { $0 < scale } ?? Self.scales[0]
                    }
                    Rectangle()
                        .fill(ZenColor.separator)
                        .frame(width: 1, height: 18)
                    textSizeButton("textformat.size.larger", label: "Larger text", isEnabled: scale < Self.scales[Self.scales.count - 1]) {
                        settings.readerTextScale = Self.scales.first { $0 > scale } ?? Self.scales[Self.scales.count - 1]
                    }
                }
                .background { GlassControl(Capsule()) }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(ZenColor.textPrimary)
                        .padding(.horizontal, 22)
                        .frame(height: 44)
                }
                .buttonStyle(GlassButtonStyle(Capsule()))
                .accessibilityLabel("Close reader")
            }
            .padding(.horizontal, ZenMetric.gutter)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .background {
                Rectangle()
                    .fill(.regularMaterial)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    private func textSizeButton(_ symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(isEnabled ? ZenColor.textPrimary : ZenColor.textTertiary)
                .frame(width: 56, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let article: ReaderArticle
    let textScale: Double
    let insets: EdgeInsets
    let onLink: (URL) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onLink: onLink)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Nothing the article loads is kept, and nothing in it can run.
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        // The insets come from SwiftUI, which knows about the controls at the bottom.
        view.scrollView.contentInsetAdjustmentBehavior = .never
        applyInsets(to: view)
        view.pageZoom = textScale
        view.loadHTMLString(ReaderPage.html(for: article), baseURL: article.pageURL)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onLink = onLink
        if view.pageZoom != textScale { view.pageZoom = textScale }
        applyInsets(to: view)
    }

    private func applyInsets(to view: WKWebView) {
        let scrollView = view.scrollView
        let inset = UIEdgeInsets(top: insets.top, left: 0, bottom: insets.bottom, right: 0)
        guard scrollView.contentInset != inset else { return }
        // Still at the top: stay there, rather than end up beneath the status bar.
        let wasAtTop = scrollView.contentOffset.y <= -scrollView.contentInset.top + 1
        scrollView.contentInset = inset
        scrollView.verticalScrollIndicatorInsets = inset
        if wasAtTop { scrollView.contentOffset.y = -inset.top }
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var onLink: (URL) -> Void

        init(onLink: @escaping (URL) -> Void) {
            self.onLink = onLink
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            // The article itself loads; a tapped link leaves the reader for the real page.
            guard navigationAction.navigationType == .linkActivated else { return .allow }
            if let url = navigationAction.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                onLink(url)
            }
            return .cancel
        }
    }
}

/// The page the reader's web view shows: the article's markup inside Zen's own typography.
private enum ReaderPage {
    static func html(for article: ReaderArticle) -> String {
        let source = [article.siteName ?? article.pageURL.host, article.byline]
            .compactMap { $0?.isEmpty == false ? $0 : nil }
            .map(escape)
            .joined(separator: " · ")

        return """
        <!doctype html>
        <html lang="\(escape(article.language ?? "en"))" dir="\(article.isRightToLeft ? "rtl" : "ltr")">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https:; style-src 'unsafe-inline'">
        <style>\(style)</style>
        </head>
        <body>
        <article>
        <header>
        <p class="source">\(source)</p>
        <h1>\(escape(article.title))</h1>
        </header>
        \(article.contentHTML)
        </article>
        </body>
        </html>
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Zen's branding pair for ink and paper, a 65-character measure, and paragraph spacing
    /// tied to the line height so the page keeps one rhythm.
    private static let style = """
    :root { color-scheme: light dark; --ink: #101010; --paper: #fafafa; --soft: rgba(16,16,16,.6); --rule: rgba(16,16,16,.12); --link: #4a4ac9; }
    @media (prefers-color-scheme: dark) {
      :root { --ink: #e2e2e2; --paper: #1c1c1c; --soft: rgba(226,226,226,.64); --rule: rgba(226,226,226,.16); --link: #a9a9f5; }
    }
    * { box-sizing: border-box; }
    html { -webkit-text-size-adjust: 100%; background: var(--paper); }
    body { margin: 0; padding: 20px 22px 48px; color: var(--ink); background: var(--paper);
      font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif; line-height: 1.6;
      -webkit-font-smoothing: antialiased; overflow-wrap: break-word; }
    article { max-width: 65ch; margin: 0 auto; }
    header { margin-bottom: 1.6em; padding-bottom: 1.2em; border-bottom: 1px solid var(--rule); }
    .source { margin: 0 0 .7em; font-size: .8em; letter-spacing: .02em; color: var(--soft); }
    h1 { margin: 0; font-family: ui-serif, "New York", Georgia, serif; font-weight: 600; font-size: 1.75em; line-height: 1.15;
      letter-spacing: -.01em; text-wrap: balance; }
    h2, h3, h4 { margin: 1.6em 0 .5em; line-height: 1.25; text-wrap: balance; }
    h2 { font-size: 1.3em; } h3 { font-size: 1.12em; } h4 { font-size: 1em; }
    p, ul, ol, blockquote, pre, figure, table { margin: 0 0 1.6em; }
    a { color: var(--link); text-decoration-thickness: .06em; text-underline-offset: .15em; }
    img, video, svg { max-width: 100%; height: auto; border-radius: 10px; }
    figure { margin-inline: 0; }
    figcaption { margin-top: .6em; font-size: .82em; line-height: 1.4; color: var(--soft); }
    blockquote { margin-inline: 0; padding-inline-start: 1em; border-inline-start: 3px solid var(--rule); color: var(--soft); }
    pre, code { font-family: ui-monospace, Menlo, monospace; font-size: .88em; }
    pre { padding: 12px 14px; overflow-x: auto; border-radius: 10px; background: var(--rule); }
    table { display: block; overflow-x: auto; border-collapse: collapse; font-variant-numeric: tabular-nums; }
    td, th { padding: 6px 10px; border-bottom: 1px solid var(--rule); text-align: start; }
    hr { border: 0; border-top: 1px solid var(--rule); margin: 2em 0; }
    iframe, object, embed, form, button, input, script, style, nav, aside { display: none !important; }
    """
}
