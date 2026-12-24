import QuickLook
import SwiftUI
import ZenDesign

/// Everything saved from the web, newest first. Tap a file to look at it; swipe to delete.
struct DownloadsList: View {
    @Environment(AppModel.self) private var model
    @State private var preview: URL?
    @State private var confirmsClear = false

    var body: some View {
        let downloads = model.downloads

        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView {
                    Label("No downloads yet", systemImage: "arrow.down.circle")
                } description: {
                    Text("Files you save from the web appear here and in the Files app, under On My iPhone › Zen.")
                }
            } else {
                List {
                    ForEach(downloads.items) { item in
                        DownloadRow(item: item, progress: downloads.progress[item.id]) {
                            if item.state == .finished { preview = downloads.fileURL(for: item) }
                        }
                        .listRowBackground(ZenColor.fill)
                        .swipeActions(edge: .trailing) {
                            Button(item.state == .inProgress ? "Cancel" : "Delete", role: .destructive) {
                                downloads.remove(item)
                            }
                        }
                        .contextMenu {
                            if item.state == .finished {
                                ShareLink(item: downloads.fileURL(for: item)) {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                            }
                            if let source = item.source {
                                Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = source }
                            }
                            Button("Delete", systemImage: "trash", role: .destructive) { downloads.remove(item) }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloads.items.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear…", role: .destructive) { confirmsClear = true }
                }
            }
        }
        .quickLookPreview($preview)
        .confirmationDialog("Delete \(downloads.items.count) downloads?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { downloads.removeAll() }
        } message: {
            Text("The files are removed from this phone.")
        }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    let progress: Double?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .foregroundStyle(item.state == .failed ? ZenColor.danger : ZenColor.textSecondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.fileName)
                        .font(.system(size: 17))
                        .foregroundStyle(ZenColor.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if item.state == .inProgress {
                        ProgressView(value: progress ?? 0)
                            .tint(ZenColor.accent)
                    } else {
                        Text(detail)
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(ZenColor.textSecondary)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(item.state != .finished)
        .accessibilityHint(item.state == .finished ? "Opens the file" : "")
    }

    private var symbol: String {
        switch item.state {
        case .inProgress: "arrow.down.circle"
        case .failed: "exclamationmark.circle"
        case .finished: "doc"
        }
    }

    private var detail: String {
        let host = item.source?.host ?? ""
        switch item.state {
        case .failed:
            return host.isEmpty ? "Didn’t finish" : "Didn’t finish · \(host)"
        default:
            let size = item.byteCount.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            return [size, host.isEmpty ? nil : host].compactMap(\.self).joined(separator: " · ")
        }
    }
}
