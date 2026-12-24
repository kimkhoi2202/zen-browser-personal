import Foundation
import WebKit

/// A page reduced to its article: what the reader shows.
struct ReaderArticle: Identifiable {
    let id = UUID()
    var title: String
    var byline: String?
    var siteName: String?
    /// The article's own markup, already stripped of scripts and page furniture.
    var contentHTML: String
    var pageURL: URL
    var language: String?
    var isRightToLeft: Bool
}

/// Finds the article in a page with Mozilla's Readability, the library behind Firefox's
/// Reader View. It runs on a copy of the page in a world of its own, so the page cannot see
/// or interfere with it, and nothing about the page changes.
@MainActor
enum ReaderExtractor {
    private static let world = WKContentWorld.world(name: "ZenReader")

    private static let library: String? = {
        guard let url = Bundle.main.url(forResource: "Readability", withExtension: "js", subdirectory: "Reader") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }()

    private struct Parsed: Decodable {
        var title: String?
        var byline: String?
        var siteName: String?
        var content: String?
        var dir: String?
        var lang: String?
    }

    static func article(in webView: WKWebView) async -> ReaderArticle? {
        guard let library, let pageURL = webView.url else { return nil }
        let script = library + """

        var article = new Readability(document.cloneNode(true)).parse();
        if (!article || !article.content) { return null; }
        return JSON.stringify({
          title: article.title, byline: article.byline, siteName: article.siteName,
          content: article.content, dir: article.dir, lang: article.lang
        });
        """
        guard let result = try? await webView.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: world),
              let text = result as? String,
              let parsed = try? JSONDecoder().decode(Parsed.self, from: Data(text.utf8)),
              let content = parsed.content, !content.isEmpty
        else { return nil }

        return ReaderArticle(
            title: parsed.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            byline: parsed.byline?.trimmingCharacters(in: .whitespacesAndNewlines),
            siteName: parsed.siteName,
            contentHTML: content,
            pageURL: pageURL,
            language: parsed.lang,
            isRightToLeft: parsed.dir?.lowercased() == "rtl"
        )
    }
}
