import Foundation

/// One change the person made to their Zen sidebar on the phone.
///
/// An edit names what the person meant ("put this tab after that one"), not the records that
/// result. It is turned into records only at upload time, against whatever the server holds
/// then, so it lands on top of changes made on the computer in the meantime. An edit whose
/// subject has gone is dropped and reported instead of guessed at.
public enum SpacesEdit: Codable, Sendable, Hashable {
    case renameSpace(spaceID: String, name: String)
    /// An emoji, or nil for no icon.
    case setSpaceIcon(spaceID: String, icon: String?)
    /// Moves a Space in the switcher, after `afterSpaceID` or first when nil.
    case moveSpace(spaceID: String, afterSpaceID: String?)

    /// The name shown instead of the page title. Nil or empty goes back to the page title.
    case renameTab(tabID: String, label: String?)
    case renameFolder(folderID: String, name: String)

    /// Reorders a pinned tab, folder or split inside the Space or folder that holds it: after
    /// `afterID`, or first when nil.
    case movePinned(itemID: String, parentID: String, afterID: String?)
    /// Reorders an Essential among the ones sharing its container.
    case moveEssential(tabID: String, afterID: String?)

    /// Moves a pinned tab or a folder to the end of a Space's pinned tabs, out of any folder.
    case moveToSpace(itemID: String, spaceID: String)
    /// Moves a pinned tab to the end of a folder.
    case moveToFolder(tabID: String, folderID: String)

    /// Adds a tab to Essentials, or takes it out into the top of `spaceID`'s pinned tabs.
    case setEssential(tabID: String, isEssential: Bool, spaceID: String)

    /// A new pinned tab at the end of a Space's pinned tabs, or of a folder. The id is made when
    /// the edit is, so the phone can show the tab before it is uploaded.
    case createPinnedTab(tabID: String, url: String, title: String, spaceID: String, folderID: String?)
    case createFolder(folderID: String, name: String, spaceID: String)

    /// Closes the tab on every device.
    case closeTab(tabID: String)
    /// Removes a folder. With `keepContents` its tabs and folders move up to where it was;
    /// without, they close with it, as desktop does when a folder is deleted.
    case deleteFolder(folderID: String, keepContents: Bool)

    /// A short description for notices and logs. Names the kind of change only.
    public var summary: String {
        switch self {
        case .renameSpace: "Rename Space"
        case .setSpaceIcon: "Change Space icon"
        case .moveSpace: "Reorder Spaces"
        case .renameTab: "Rename tab"
        case .renameFolder: "Rename folder"
        case .movePinned: "Reorder"
        case .moveEssential: "Reorder Essentials"
        case .moveToSpace: "Move to Space"
        case .moveToFolder: "Move to folder"
        case .setEssential(_, let isEssential, _): isEssential ? "Add to Essentials" : "Remove from Essentials"
        case .createPinnedTab: "New pinned tab"
        case .createFolder: "New folder"
        case .closeTab: "Close tab"
        case .deleteFolder: "Delete folder"
        }
    }

    /// A tab id in the form desktop Zen makes them (`ZenWindowSync.#newTabSyncId`):
    /// milliseconds since 1970, a dash, and a lowercase UUID without braces.
    public static func newTabID(now: Date = Date()) -> String {
        "\(Int64(now.timeIntervalSince1970 * 1000))-\(UUID().uuidString.lowercased())"
    }

    /// A folder id in the form desktop makes them (`ZenFolders._createFolderNode`, after
    /// Firefox's `addTabGroup`): milliseconds, a dash and a number from 0 to 100. Firefox's
    /// extension API derives a group's numeric id from that shape, so it is kept.
    public static func newFolderID(now: Date = Date()) -> String {
        "\(Int64(now.timeIntervalSince1970 * 1000))-\(Int.random(in: 0...100))"
    }
}

/// An edit waiting to be uploaded.
public struct PendingSpacesEdit: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var edit: SpacesEdit
    public var createdAt: Date
    /// The Spaces engine's sync id the edit was made against. A reset on another device gives
    /// the collection a new one, and edits made against the old data are not replayed.
    public var baseSyncID: String?

    public init(id: UUID = UUID(), edit: SpacesEdit, createdAt: Date = Date(), baseSyncID: String?) {
        self.id = id
        self.edit = edit
        self.createdAt = createdAt
        self.baseSyncID = baseSyncID
    }
}

/// An edit that was not uploaded, and why.
public struct DroppedSpacesEdit: Sendable, Hashable {
    public var edit: SpacesEdit
    public var reason: String
}
