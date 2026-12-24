import Foundation
import WebKit

/// Sign-ins handed over once from Zen on a Mac by `scripts/transfer-cookies.py`.
///
/// The script copies a file into this app's Library over the USB cable (Xcode's device tools),
/// never through a server. The app reads it the next time it comes to the front, moves every
/// cookie into the normal browsing store and deletes the file straight away, so the values only
/// ever live where Safari-style cookies live anyway.
@MainActor
enum CookieImport {
    /// Library/ZenImport/cookies.json inside the app's own container.
    static var file: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appending(path: "ZenImport/cookies.json")
    }

    private static var isRunning = false

    /// Moves any handed-over cookies into the browser. Returns how many sites they cover, or nil
    /// when there was nothing waiting (the usual case, which costs one failed file read).
    static func run() async -> Int? {
        guard !isRunning else { return nil }
        let url = file
        guard let data = try? Data(contentsOf: url) else { return nil }
        isRunning = true
        defer { isRunning = false }
        // Gone before anything else can fail: a file of live sign-ins must not linger.
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data), payload.version == 1 else {
            return 0
        }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let now = Date()
        // Sessions that only work in the desktop browser that made them, from an earlier
        // hand-over: without them the site makes a fresh one for this phone.
        if let forget = payload.forget, !forget.isEmpty {
            for cookie in await store.allCookies()
            where forget.contains(where: { $0.name == cookie.name && $0.domain == cookie.domain }) {
                await store.deleteCookie(cookie)
            }
        }
        for entry in payload.cookies {
            guard let cookie = entry.cookie, (cookie.expiresDate ?? .distantFuture) > now else { continue }
            await store.setCookie(cookie)
        }
        return payload.sites
    }

    private nonisolated struct Payload: Decodable {
        let version: Int
        let sites: Int
        let cookies: [Entry]
        /// Cookies to remove if they are already here, by host and name.
        let forget: [Forget]?
    }

    private nonisolated struct Forget: Decodable {
        let domain: String
        let name: String
    }

    private nonisolated struct Entry: Decodable {
        let name: String
        let value: String
        /// As Firefox stores it: a leading dot means the whole domain, none means that host only.
        let domain: String
        let path: String
        /// Seconds since 1970.
        let expires: Double
        let secure: Bool
        let httpOnly: Bool
        /// "lax", "strict", or nil for none.
        let sameSite: String?

        var cookie: HTTPCookie? {
            var properties: [HTTPCookiePropertyKey: Any] = [
                .name: name,
                .value: value,
                .domain: domain,
                .path: path,
                .expires: Date(timeIntervalSince1970: expires),
            ]
            if secure { properties[.secure] = "TRUE" }
            if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            switch sameSite {
            case "lax": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
            case "strict": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
            default: break
            }
            return HTTPCookie(properties: properties)
        }
    }
}
