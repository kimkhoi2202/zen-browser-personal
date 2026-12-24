import Foundation

public struct ZenRGB: Codable, Sendable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// A Space's backdrop as Zen stores it: a few colours, how strongly they show, and how much grain.
public struct ZenSpaceTheme: Codable, Sendable, Hashable {
    public var colors: [ZenRGB]
    public var opacity: Double
    public var texture: Double
    /// The colour Zen takes the Space's accent from: the one marked primary, or failing that
    /// the middle one. Nil when that colour was typed in by hand, where Zen uses the system's
    /// accent instead (`getMostDominantColor`).
    public var dominant: ZenRGB?

    public init(colors: [ZenRGB], opacity: Double, texture: Double, dominant: ZenRGB? = nil) {
        self.colors = colors
        self.opacity = opacity
        self.texture = texture
        self.dominant = dominant
    }
}

public struct ZenTab: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var url: URL
    public var title: String
    /// A name the user typed over the page title on desktop.
    public var customLabel: String?
    public var isEssential: Bool
    public var isPinned: Bool
    public var spaceID: String?
    public var containerID: String?

    public var displayTitle: String {
        if let customLabel, !customLabel.isEmpty { return customLabel }
        if !title.isEmpty { return title }
        return url.host ?? url.absoluteString
    }
}

public struct ZenFolder: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var isLive: Bool
    public var children: [ZenItem]
}

public struct ZenSplit: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var tabs: [ZenTab]
}

/// One row in a Space's sidebar.
public indirect enum ZenItem: Codable, Sendable, Hashable, Identifiable {
    case tab(ZenTab)
    case folder(ZenFolder)
    case split(ZenSplit)

    public var id: String {
        switch self {
        case .tab(let tab): tab.id
        case .folder(let folder): folder.id
        case .split(let split): split.id
        }
    }

    /// Every tab at or beneath this row, in sidebar order.
    public var allTabs: [ZenTab] {
        switch self {
        case .tab(let tab): [tab]
        case .folder(let folder): folder.children.flatMap(\.allTabs)
        case .split(let split): split.tabs
        }
    }
}

public struct ZenSpace: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    /// An emoji, or a browser-internal icon address that only desktop can draw.
    public var icon: String?
    public var theme: ZenSpaceTheme?
    public var essentials: [ZenTab]
    public var pinned: [ZenItem]
    /// Ordinary tabs. Empty unless desktop is set to sync normal tabs too.
    public var tabs: [ZenItem]

    /// The icon when it is something a phone can draw as text.
    public var emoji: String? {
        guard let icon, !icon.isEmpty, icon.count <= 4, !icon.contains(":"), !icon.contains("/") else { return nil }
        return icon
    }
}

public struct ZenSpacesSnapshot: Codable, Sendable, Hashable {
    public var spaces: [ZenSpace]
    /// The version of Zen's Spaces sync format the records were written with, when known.
    public var formatVersion: Int?

    public static let empty = ZenSpacesSnapshot(spaces: [], formatVersion: nil)

    /// Every synced tab, for search.
    public var allTabs: [ZenTab] {
        var seen = Set<String>()
        return spaces
            .flatMap { $0.essentials + $0.pinned.flatMap(\.allTabs) + $0.tabs.flatMap(\.allTabs) }
            .filter { seen.insert($0.id).inserted }
    }
}

/// Turns Zen's flat `spaces` records into the tree a sidebar shows.
///
/// Zen writes one record per container, Space, tab, folder and split view, plus one `layout`
/// record holding Space order and Essentials. Parents list their children by id. The format is
/// undocumented, so parsing is lenient: anything unrecognised is skipped.
public enum ZenSpacesAssembler {
    /// The format this reader was written against.
    public static let knownFormatVersion = 3

    /// The same, from records already parsed.
    public static func assemble(raw records: [JSONValue], formatVersion: Int? = nil) -> ZenSpacesSnapshot {
        assemble(records: records.compactMap { try? $0.serialized() }, formatVersion: formatVersion)
    }

    public static func assemble(records: [Data], formatVersion: Int? = nil) -> ZenSpacesSnapshot {
        var builder = Builder()
        for record in records {
            guard let object = (try? JSONSerialization.jsonObject(with: record)) as? [String: Any],
                  object["deleted"] as? Bool != true,
                  let kind = object["kind"] as? String,
                  let data = object["data"] as? [String: Any]
            else { continue }
            builder.ingest(kind: kind, data: data)
        }
        return ZenSpacesSnapshot(spaces: builder.spaces(), formatVersion: formatVersion)
    }

    private struct RawSpace {
        var id: String
        var name: String
        var icon: String?
        var theme: ZenSpaceTheme?
        var containerID: String?
        var children: [String]
    }

    private struct RawFolder {
        var id: String
        var name: String
        var isLive: Bool
        var children: [String]
    }

    private struct RawSplit {
        var id: String
        var isPinned: Bool
        var tabs: [String]
    }

    private struct Builder {
        var tabs: [String: ZenTab] = [:]
        var folders: [String: RawFolder] = [:]
        var splits: [String: RawSplit] = [:]
        var rawSpaces: [String: RawSpace] = [:]
        var spaceOrder: [String] = []
        var essentialsByContainer: [String: [String]]?

        mutating func ingest(kind: String, data: [String: Any]) {
            switch kind {
            case "tab":
                guard let id = data["tabId"] as? String,
                      let address = data["url"] as? String,
                      let url = URL(string: address),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
                else { return }
                let isEssential = data["essential"] as? Bool ?? false
                tabs[id] = ZenTab(
                    id: id,
                    url: url,
                    title: data["title"] as? String ?? "",
                    customLabel: data["staticLabel"] as? String,
                    isEssential: isEssential,
                    isPinned: (data["pinned"] as? Bool ?? false) || isEssential,
                    spaceID: data["workspaceUuid"] as? String,
                    containerID: data["containerGuid"] as? String
                )
            case "space":
                guard let id = data["uuid"] as? String else { return }
                rawSpaces[id] = RawSpace(
                    id: id,
                    name: data["name"] as? String ?? "",
                    icon: data["icon"] as? String,
                    theme: Self.theme(from: data["theme"]),
                    containerID: data["containerGuid"] as? String,
                    children: data["children"] as? [String] ?? []
                )
            case "folder":
                guard let id = data["folderId"] as? String else { return }
                folders[id] = RawFolder(
                    id: id,
                    name: data["name"] as? String ?? "",
                    isLive: data["live"] is [String: Any],
                    children: data["children"] as? [String] ?? []
                )
            case "split":
                guard let id = data["splitId"] as? String else { return }
                splits[id] = RawSplit(
                    id: id,
                    isPinned: data["pinned"] as? Bool ?? false,
                    tabs: data["tabs"] as? [String] ?? []
                )
            case "layout":
                spaceOrder = data["spaces"] as? [String] ?? []
                essentialsByContainer = data["essentials"] as? [String: [String]]
            default:
                break // containers, and anything a newer Zen adds
            }
        }

        func spaces() -> [ZenSpace] {
            let ordered = spaceOrder.filter { rawSpaces[$0] != nil }
            let unordered = rawSpaces.keys.filter { !ordered.contains($0) }.sorted()
            return (ordered + unordered).compactMap { rawSpaces[$0] }.map { raw in
                var visited = Set<String>()
                let rows = raw.children.compactMap { item(for: $0, visited: &visited) }
                return ZenSpace(
                    id: raw.id,
                    name: raw.name,
                    icon: raw.icon,
                    theme: raw.theme,
                    essentials: essentials(forContainer: raw.containerID),
                    pinned: rows.filter(isPinned),
                    tabs: rows.filter { !isPinned($0) }
                )
            }
        }

        private func item(for id: String, visited: inout Set<String>) -> ZenItem? {
            // A record can only sit in one place; this also stops a malformed cycle of folders.
            guard visited.insert(id).inserted else { return nil }
            if let tab = tabs[id] {
                return tab.isEssential ? nil : .tab(tab)
            }
            if let folder = folders[id] {
                return .folder(ZenFolder(
                    id: folder.id,
                    name: folder.name,
                    isLive: folder.isLive,
                    children: folder.children.compactMap { item(for: $0, visited: &visited) }
                ))
            }
            if let split = splits[id] {
                let members = split.tabs.compactMap { tabs[$0] }
                return members.isEmpty ? nil : .split(ZenSplit(id: split.id, tabs: members))
            }
            return nil
        }

        private func isPinned(_ item: ZenItem) -> Bool {
            switch item {
            case .tab(let tab): tab.isPinned
            case .folder: true // folders only exist in the pinned section
            case .split(let split): splits[split.id]?.isPinned ?? false
            }
        }

        /// Essentials are grouped by container. A Space shows its own container's set, and a
        /// Space without a container shows the uncontained ones.
        private func essentials(forContainer containerID: String?) -> [ZenTab] {
            guard let essentialsByContainer else {
                return tabs.values.filter(\.isEssential).sorted { $0.id < $1.id }
            }
            let ids = essentialsByContainer[containerID ?? "default"] ?? essentialsByContainer["default"] ?? []
            return ids.compactMap { tabs[$0] }
        }

        private static func theme(from value: Any?) -> ZenSpaceTheme? {
            guard let theme = value as? [String: Any] else { return nil }
            let stored = theme["gradientColors"] as? [[String: Any]] ?? []
            let primary = stored.first { ($0["isPrimary"] as? Bool) == true }
                ?? (stored.isEmpty ? nil : stored[stored.count / 2])
            return ZenSpaceTheme(
                colors: stored.compactMap { color($0["c"]) },
                opacity: (theme["opacity"] as? NSNumber)?.doubleValue ?? 0.5,
                texture: (theme["texture"] as? NSNumber)?.doubleValue ?? 0,
                dominant: primary?["c"] is String ? nil : color(primary?["c"])
            )
        }

        /// Colours arrive as `[r, g, b]`, or as a CSS string when the user typed a custom one.
        private static func color(_ value: Any?) -> ZenRGB? {
            if let channels = value as? [NSNumber], channels.count >= 3 {
                return ZenRGB(
                    red: channels[0].doubleValue / 255,
                    green: channels[1].doubleValue / 255,
                    blue: channels[2].doubleValue / 255
                )
            }
            guard let text = (value as? String)?.trimmingCharacters(in: .whitespaces).lowercased() else { return nil }
            if text.hasPrefix("#") {
                var hex = String(text.dropFirst())
                if hex.count == 3 { hex = hex.map { "\($0)\($0)" }.joined() }
                guard hex.count >= 6, let number = UInt32(hex.prefix(6), radix: 16) else { return nil }
                return ZenRGB(
                    red: Double((number >> 16) & 0xFF) / 255,
                    green: Double((number >> 8) & 0xFF) / 255,
                    blue: Double(number & 0xFF) / 255
                )
            }
            if text.hasPrefix("rgb") {
                let channels = text
                    .split(whereSeparator: { !$0.isNumber && $0 != "." })
                    .compactMap { Double($0) }
                guard channels.count >= 3 else { return nil }
                return ZenRGB(red: channels[0] / 255, green: channels[1] / 255, blue: channels[2] / 255)
            }
            return nil
        }
    }
}
