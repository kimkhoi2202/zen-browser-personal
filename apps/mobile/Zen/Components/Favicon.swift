import SwiftUI
import UIKit
import ZenDesign

/// A site's icon, or its initial until the icon arrives. The size never changes between the
/// two, so a list of these does not shift as icons load.
struct Favicon: View {
    let url: URL?
    var size: CGFloat = 20

    @State private var loaded: UIImage?

    var body: some View {
        let host = url?.host?.lowercased()
        ZStack {
            if let image = loaded ?? host.flatMap(FaviconStore.shared.cached) {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if let host {
                // A site with no icon of its own gets a monogram in a colour of its own, the
                // same on every launch, rather than one grey square for all of them.
                let hue = Self.hue(of: host)
                LinearGradient(
                    colors: [Color(hue: hue, saturation: 0.45, brightness: 0.78), Color(hue: hue, saturation: 0.55, brightness: 0.58)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Text(Self.initial(of: host))
                    .font(.system(size: size * 0.52, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                ZenColor.fillStrong
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        .task(id: host) {
            loaded = host.flatMap(FaviconStore.shared.cached)
            guard loaded == nil, let host else { return }
            loaded = await FaviconStore.shared.icon(for: host)
        }
        .accessibilityHidden(true)
    }

    /// A stable hue from the host name. `hashValue` changes between launches, so not that.
    private static func hue(of host: String) -> Double {
        let sum = host.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
        return Double(sum % 360) / 360
    }

    private static func initial(of host: String?) -> String {
        guard var host else { return "" }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.first.map { String($0).uppercased() } ?? ""
    }
}

/// Fetches icons straight from each site, so no third party learns which sites are in the
/// sidebar. Synced Zen tabs do not carry their icons, so the phone has to find them.
@MainActor
final class FaviconStore {
    static let shared = FaviconStore()

    private let memory = NSCache<NSString, UIImage>()
    private var misses = Set<String>()
    private var pageIcons: [String: URL] = [:]
    private var loading: [String: Task<UIImage?, Never>] = [:]
    private let directory: URL

    private init() {
        let caches = (try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        directory = caches.appendingPathComponent("favicons", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Already in memory, with no waiting: lets a row draw its icon on the first frame.
    func cached(_ host: String) -> UIImage? {
        memory.object(forKey: host as NSString)
    }

    /// The icon a page named for itself. Preferred over guessing well-known addresses.
    func remember(_ icon: URL, for host: String) {
        let host = host.lowercased()
        guard pageIcons[host] != icon else { return }
        pageIcons[host] = icon
        misses.remove(host)
    }

    func icon(for host: String) async -> UIImage? {
        if let image = cached(host) { return image }
        if misses.contains(host) { return nil }
        if let task = loading[host] { return await task.value }

        let hint = pageIcons[host]
        let directory = directory
        let task = Task.detached(priority: .utility) {
            await FaviconFetcher.load(host: host, hint: hint, directory: directory)
        }
        loading[host] = task
        let image = await task.value
        loading[host] = nil

        if let image {
            memory.setObject(image, forKey: host as NSString)
        } else {
            misses.insert(host)
        }
        return image
    }
}

private enum FaviconFetcher {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func load(host: String, hint: URL?, directory: URL) async -> UIImage? {
        let name = host.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? host
        let file = directory.appendingPathComponent(name)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            return image
        }

        var candidates: [URL] = []
        if let hint { candidates.append(hint) }
        candidates += ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: "https://\(host)/\($0)") }
        if let image = await firstImage(in: candidates, saveTo: file) { return image }

        // Many sites only name their icon in the page itself, so read the home page's head.
        guard let home = URL(string: "https://\(host)/") else { return nil }
        let declared = await declaredIcons(on: home).filter { !candidates.contains($0) }
        return await firstImage(in: declared, saveTo: file)
    }

    private static func firstImage(in candidates: [URL], saveTo file: URL) async -> UIImage? {
        for url in candidates {
            guard let (data, response) = try? await session.data(for: request(url)),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data),
                  image.size.width >= 16
            else { continue }
            try? data.write(to: file, options: .atomic)
            return image
        }
        return nil
    }

    /// The `<link rel="icon">` family on a page, the touch icons first, then the largest.
    /// SVG icons are skipped because UIImage cannot draw them.
    static func declaredIcons(on page: URL) async -> [URL] {
        guard let (data, response) = try? await session.data(for: request(page)),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return [] }
        let base = response.url ?? page
        let html = String(decoding: data.prefix(300_000), as: UTF8.self)
        return parseIcons(html: html, base: base)
    }

    static func parseIcons(html: String, base: URL) -> [URL] {
        guard let linkTag = try? NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive]) else { return [] }
        let range = NSRange(html.startIndex..., in: html)
        var found: [(url: URL, rank: Int)] = []
        for match in linkTag.matches(in: html, range: range) {
            guard let tagRange = Range(match.range, in: html) else { continue }
            let tag = String(html[tagRange])
            guard let rel = attribute("rel", in: tag)?.lowercased(), rel.contains("icon"),
                  !rel.contains("mask-icon"),
                  let href = attribute("href", in: tag),
                  let url = URL(string: href.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL,
                  url.scheme == "https"
            else { continue }
            let type = attribute("type", in: tag)?.lowercased() ?? ""
            if type.contains("svg") || url.pathExtension.lowercased() == "svg" { continue }
            let size = attribute("sizes", in: tag)
                .flatMap { $0.lowercased().split(separator: "x").first }
                .flatMap { Int($0) } ?? 0
            let rank = (rel.contains("apple-touch-icon") ? 10_000 : 0) + min(size, 512)
            found.append((url, rank))
        }
        return found.sorted { $0.rank > $1.rank }.map(\.url)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = expression.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag))
        else { return nil }
        for group in 1...3 {
            if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) }
        }
        return nil
    }

    /// Some sites refuse requests that do not look like a browser's.
    private static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        return request
    }
}
