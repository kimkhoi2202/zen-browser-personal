import Foundation
import Observation

/// Completions from the chosen search engine, asked for only once typing pauses.
@MainActor
@Observable
final class SearchSuggestions {
    private(set) var items: [String] = []
    @ObservationIgnored private var pending: Task<Void, Never>?

    func update(for text: String, engine: SearchEngine, enabled: Bool) {
        pending?.cancel()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // An address is not a search: do not send it to a search engine.
        guard enabled, !query.isEmpty, URLResolver.directURL(for: query) == nil,
              let url = engine.suggestionsURL(for: query)
        else {
            items = []
            return
        }
        // The previous answers stay up while the next ones load, so the list never blinks.
        pending = Task {
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let fetched = await SuggestionFetcher.fetch(url)
            guard !Task.isCancelled, let fetched else { return }
            items = Array(fetched.filter { $0.caseInsensitiveCompare(query) != .orderedSame }.prefix(6))
        }
    }

    func clear() {
        pending?.cancel()
        items = []
    }
}

private enum SuggestionFetcher {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    /// Reads the OpenSearch shape every engine here answers in: `["query", ["one", "two"]]`.
    static func fetch(_ url: URL) async -> [String]? {
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        let parsed = (try? JSONSerialization.jsonObject(with: data))
            // Some engines still answer in Latin-1 for some queries.
            ?? String(data: data, encoding: .isoLatin1).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
        guard let array = parsed as? [Any], array.count >= 2 else { return nil }
        return array[1] as? [String]
    }
}
