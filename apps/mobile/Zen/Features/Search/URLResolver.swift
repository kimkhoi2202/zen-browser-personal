import Foundation

/// Decides whether what was typed is an address or a search.
enum URLResolver {
    static func destination(for input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return directURL(for: text) ?? engine.searchURL(for: text)
    }

    /// The address `input` names, or nil when it reads as words to search for.
    static func directURL(for input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }

        let lowered = text.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return nil }
            return url
        }
        guard !lowered.contains("://") else { return nil }

        // host[:port][/path]
        let authority = text.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !authority.contains("@") else { return nil }
        let parts = authority.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 2, let host = parts.first?.lowercased(), !host.isEmpty else { return nil }
        if parts.count == 2, parts[1].isEmpty || !parts[1].allSatisfy(\.isNumber) { return nil }

        if host == "localhost" || isIPv4(host) {
            return URL(string: "http://\(text)")
        }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
              }),
              let suffix = labels.last.map(String.init),
              isLikelyTopLevelDomain(suffix)
        else { return nil }
        return URL(string: "https://\(text)")
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { part in
            !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isNumber) && (Int(part) ?? 256) <= 255
        }
    }

    /// Every two-letter ending is a country's, apart from a few that are only file types.
    /// Longer endings have to be ones people actually type, so "notes.final" stays a search.
    private static func isLikelyTopLevelDomain(_ suffix: String) -> Bool {
        guard suffix.allSatisfy(\.isLetter) else { return false }
        if suffix.count == 2 { return !fileTypesOnly.contains(suffix) }
        return commonSuffixes.contains(suffix)
    }

    private static let fileTypesOnly: Set<String> = ["js", "ts", "rb", "hs", "kt", "cs", "jl", "vb", "db"]

    private static let commonSuffixes: Set<String> = [
        "com", "org", "net", "edu", "gov", "mil", "int", "info", "biz", "name", "pro", "app", "dev", "page",
        "blog", "shop", "store", "site", "online", "tech", "xyz", "cloud", "design", "studio", "agency",
        "news", "media", "live", "video", "music", "games", "wiki", "social", "community", "chat", "email",
        "codes", "tools", "systems", "software", "network", "digital", "world", "today", "life", "space",
        "club", "art", "fun", "one", "top", "new", "now", "how", "run", "day", "eco", "bio", "law", "inc",
        "ltd", "zone", "team", "work", "works", "link", "click", "help", "plus", "land", "city", "earth",
        "africa", "asia", "london", "tokyo", "berlin", "paris", "nyc", "quebec", "google", "apple", "aws",
        "mobi", "jobs", "travel", "museum", "aero", "coop", "cat", "tel", "post", "onion", "local", "test",
        "academy", "finance", "money", "health", "care", "science", "foundation", "company", "solutions",
        "services", "support", "training", "education", "school", "university", "church", "moe", "lol",
    ]
}
