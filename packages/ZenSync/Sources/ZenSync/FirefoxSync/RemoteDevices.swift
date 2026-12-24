import Foundation

public struct RemoteTab: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var url: URL
    public var lastUsed: Date?
}

/// Another browser signed into the same account, with the tabs it has open.
public struct RemoteDevice: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var isMobile: Bool
    public var tabs: [RemoteTab]
}

/// Reads the standard Firefox Sync `tabs` and `clients` collections, which every Firefox-based
/// browser writes whether or not Zen's Spaces sync is switched on.
enum RemoteDevicesAssembler {
    static func assemble(tabRecords: [Data], clientRecords: [Data]) -> [RemoteDevice] {
        var names: [String: String] = [:]
        var mobileIDs = Set<String>()
        for record in clientRecords {
            guard let object = json(record), let id = object["id"] as? String else { continue }
            if let name = object["name"] as? String { names[id] = name }
            if let type = object["type"] as? String, type == "mobile" || type == "tablet" {
                mobileIDs.insert(id)
            }
        }

        return tabRecords.compactMap { record -> RemoteDevice? in
            guard let object = json(record), object["deleted"] as? Bool != true,
                  let id = object["id"] as? String
            else { return nil }
            let tabs = (object["tabs"] as? [[String: Any]] ?? []).enumerated().compactMap { index, tab -> RemoteTab? in
                guard let address = (tab["urlHistory"] as? [String])?.first,
                      let url = URL(string: address),
                      let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
                else { return nil }
                let lastUsed = (tab["lastUsed"] as? NSNumber).map { timestamp -> Date in
                    // Older clients write seconds, newer ones milliseconds.
                    let value = timestamp.doubleValue
                    return Date(timeIntervalSince1970: value > 1e11 ? value / 1000 : value)
                }
                return RemoteTab(
                    id: "\(id)#\(index)",
                    title: tab["title"] as? String ?? "",
                    url: url,
                    lastUsed: lastUsed
                )
            }
            guard !tabs.isEmpty else { return nil }
            return RemoteDevice(
                id: id,
                name: names[id] ?? object["clientName"] as? String ?? "Another device",
                isMobile: mobileIDs.contains(id),
                tabs: tabs
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func json(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
