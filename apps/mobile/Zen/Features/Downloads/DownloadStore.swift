import Foundation
import Observation
import WebKit

struct DownloadItem: Identifiable, Codable, Hashable {
    enum State: String, Codable {
        case inProgress, finished, failed
    }

    var id: UUID
    /// The file's name inside the downloads folder.
    var fileName: String
    var source: URL?
    var startedAt: Date
    var state: State
    var byteCount: Int64?
}

/// Files saved from the web. They land in the app's own Downloads folder, which the Files app
/// shows under "On My iPhone", so nothing downloaded is locked inside the browser.
@MainActor
@Observable
final class DownloadStore: NSObject {
    enum Event {
        case started(DownloadItem)
        case finished(DownloadItem)
        case failed(DownloadItem)
    }

    private(set) var items: [DownloadItem] = []
    /// 0 to 1 for each download still running.
    private(set) var progress: [UUID: Double] = [:]
    @ObservationIgnored var onEvent: ((Event) -> Void)?

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private var keptAlive: [ObjectIdentifier: AnyObject] = [:]
    @ObservationIgnored private var running: [ObjectIdentifier: (id: UUID, download: WKDownload, observation: NSKeyValueObservation)] = [:]

    var activeCount: Int { items.count(where: { $0.state == .inProgress }) }

    override init() {
        let fileManager = FileManager.default
        let documents = (try? fileManager.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        let support = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        directory = documents.appendingPathComponent("Downloads", isDirectory: true)
        indexURL = support.appendingPathComponent("downloads.json")
        super.init()

        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let stored = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = stored.compactMap { item in
                var item = item
                // The app was closed mid-download; what is on disk is incomplete.
                if item.state == .inProgress { item.state = .failed }
                // Files removed through the Files app drop out of the list.
                if item.state == .finished, !fileManager.fileExists(atPath: fileURL(for: item).path) { return nil }
                return item
            }
        }
    }

    func fileURL(for item: DownloadItem) -> URL {
        directory.appendingPathComponent(item.fileName)
    }

    /// Takes over a download WebKit has just started.
    ///
    /// - Parameter owner: kept alive until the download ends, for a web view whose tab is closing.
    func adopt(_ download: WKDownload, keeping owner: AnyObject? = nil) {
        download.delegate = self
        if let owner { keptAlive[ObjectIdentifier(download)] = owner }
    }

    func cancel(_ item: DownloadItem) {
        guard let entry = running.values.first(where: { $0.id == item.id }) else { return }
        entry.download.cancel { _ in }
        finish(entry.download, as: .failed)
    }

    func remove(_ item: DownloadItem) {
        cancel(item)
        try? FileManager.default.removeItem(at: fileURL(for: item))
        items.removeAll { $0.id == item.id }
        persist()
    }

    func removeAll() {
        for item in items { remove(item) }
    }

    // MARK: Bookkeeping

    private func finish(_ download: WKDownload, as state: DownloadItem.State) {
        keptAlive[ObjectIdentifier(download)] = nil
        guard let entry = running.removeValue(forKey: ObjectIdentifier(download)),
              let index = items.firstIndex(where: { $0.id == entry.id })
        else { return }
        entry.observation.invalidate()
        progress[entry.id] = nil
        items[index].state = state
        if state == .finished {
            let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL(for: items[index]).path)
            items[index].byteCount = (attributes?[.size] as? NSNumber)?.int64Value
        } else {
            try? FileManager.default.removeItem(at: fileURL(for: items[index]))
        }
        persist()
        onEvent?(state == .finished ? .finished(items[index]) : .failed(items[index]))
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    /// "report.pdf", then "report 2.pdf", never overwriting an earlier download.
    private func availableName(for suggested: String) -> String {
        let cleaned = suggested.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty || cleaned.hasPrefix(".") ? "Download" + cleaned : cleaned
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.appendingPathComponent(base).path) else { return base }

        let name = (base as NSString).deletingPathExtension
        let ending = (base as NSString).pathExtension
        for number in 2...999 {
            let candidate = ending.isEmpty ? "\(name) \(number)" : "\(name) \(number).\(ending)"
            if !fileManager.fileExists(atPath: directory.appendingPathComponent(candidate).path) { return candidate }
        }
        return "\(UUID().uuidString)-\(base)"
    }
}

extension DownloadStore: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let item = DownloadItem(
            id: UUID(),
            fileName: availableName(for: suggestedFilename),
            source: response.url ?? download.originalRequest?.url,
            startedAt: .now,
            state: .inProgress,
            byteCount: response.expectedContentLength > 0 ? response.expectedContentLength : nil
        )
        let observation = download.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor [weak self] in
                guard let self, self.progress[item.id] != nil else { return }
                self.progress[item.id] = fraction
            }
        }
        running[ObjectIdentifier(download)] = (item.id, download, observation)
        progress[item.id] = 0
        items.insert(item, at: 0)
        persist()
        onEvent?(.started(item))
        return fileURL(for: item)
    }

    func downloadDidFinish(_ download: WKDownload) {
        finish(download, as: .finished)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        finish(download, as: .failed)
    }
}
