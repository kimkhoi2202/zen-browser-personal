import SwiftUI
import UIKit
import ZenDesign
import ZenSync

/// A question the Spaces view asks before making an edit: a name, an address, an icon, or
/// whether to close a folder's tabs.
enum SpacesPrompt: Identifiable, Equatable {
    case renameSpace(id: String, current: String)
    case renameTab(id: String, current: String)
    case renameFolder(id: String, current: String)
    case newTab(spaceID: String, folderID: String?)
    case newFolder(spaceID: String)
    case icon(spaceID: String, current: String?)
    case deleteFolder(id: String, name: String, tabCount: Int)

    var id: String {
        switch self {
        case .renameSpace(let id, _): "space-\(id)"
        case .renameTab(let id, _): "tab-\(id)"
        case .renameFolder(let id, _): "folder-\(id)"
        case .newTab(let spaceID, let folderID): "new-tab-\(spaceID)-\(folderID ?? "")"
        case .newFolder(let spaceID): "new-folder-\(spaceID)"
        case .icon(let spaceID, _): "icon-\(spaceID)"
        case .deleteFolder(let id, _, _): "delete-\(id)"
        }
    }
}

/// What a row needs to offer edits: the Space it is in, the others it could move to, and
/// where to send an edit or a question.
struct SpaceEditing {
    let space: ZenSpace
    let spaces: [ZenSpace]
    let send: (SpacesEdit) -> Void
    let ask: (SpacesPrompt) -> Void

    var otherSpaces: [ZenSpace] { spaces.filter { $0.id != space.id } }

    /// Folders in this Space a tab can be put in, nested ones included.
    var folders: [ZenFolder] {
        func collect(_ items: [ZenItem]) -> [ZenFolder] {
            items.flatMap { item -> [ZenFolder] in
                guard case .folder(let folder) = item else { return [] }
                return [folder] + collect(folder.children)
            }
        }
        return collect(space.pinned).filter { !$0.isLive }
    }

    func item(_ id: String) -> ZenItem? {
        func find(_ items: [ZenItem]) -> ZenItem? {
            for item in items {
                if item.id == id { return item }
                if case .folder(let folder) = item, let found = find(folder.children) { return found }
            }
            return nil
        }
        return find(space.pinned)
    }

    /// A pinned tab that may change place: not an Essential and not half of a split view.
    func isMovableTab(_ id: String) -> Bool {
        guard case .tab(let tab) = item(id) else { return false }
        return tab.isPinned && !tab.isEssential
    }
}

extension EnvironmentValues {
    /// Set by the Spaces view while the account can be edited; nil leaves rows read only.
    @Entry var spaceEditing: SpaceEditing?
}

// MARK: - Menus

/// The long-press menu of a synced tab.
struct TabMenu: View {
    @Environment(\.spaceEditing) private var editing
    let tab: ZenTab
    /// The Space or folder whose list the row is in.
    let parentID: String
    var isInSplit = false

    var body: some View {
        Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = tab.url }
        if let editing {
            if tab.isPinned {
                Button("Rename…", systemImage: "pencil") {
                    editing.ask(.renameTab(id: tab.id, current: tab.customLabel ?? ""))
                }
            }
            if tab.isPinned, !isInSplit {
                if !editing.otherSpaces.isEmpty {
                    Menu("Move to Space", systemImage: "rectangle.stack") {
                        ForEach(editing.otherSpaces) { space in
                            Button(spaceLabel(space)) { editing.send(.moveToSpace(itemID: tab.id, spaceID: space.id)) }
                        }
                    }
                }
                let folders = editing.folders.filter { $0.id != parentID }
                if !folders.isEmpty || parentID != editing.space.id {
                    Menu("Move to Folder", systemImage: "folder") {
                        if parentID != editing.space.id {
                            Button("Out of Folder", systemImage: "arrow.up.left") {
                                editing.send(.moveToSpace(itemID: tab.id, spaceID: editing.space.id))
                            }
                        }
                        ForEach(folders) { folder in
                            Button(folder.name.isEmpty ? "Folder" : folder.name) {
                                editing.send(.moveToFolder(tabID: tab.id, folderID: folder.id))
                            }
                        }
                    }
                }
                Button("Add to Essentials", systemImage: "square.grid.2x2") {
                    editing.send(.setEssential(tabID: tab.id, isEssential: true, spaceID: editing.space.id))
                }
            }
            if !isInSplit {
                Divider()
                Button("Close Tab", systemImage: "xmark", role: .destructive) {
                    editing.send(.closeTab(tabID: tab.id))
                }
            }
        }
    }
}

/// The long-press menu of an Essential.
struct EssentialMenu: View {
    @Environment(\.spaceEditing) private var editing
    let tab: ZenTab

    var body: some View {
        Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = tab.url }
        if let editing {
            Button("Rename…", systemImage: "pencil") {
                editing.ask(.renameTab(id: tab.id, current: tab.customLabel ?? ""))
            }
            Button("Remove from Essentials", systemImage: "pin") {
                editing.send(.setEssential(tabID: tab.id, isEssential: false, spaceID: editing.space.id))
            }
            Divider()
            Button("Close Tab", systemImage: "xmark", role: .destructive) {
                editing.send(.closeTab(tabID: tab.id))
            }
        }
    }
}

/// The long-press menu of a folder.
struct FolderMenu: View {
    @Environment(\.spaceEditing) private var editing
    let folder: ZenFolder

    var body: some View {
        if let editing {
            Button("Rename…", systemImage: "pencil") {
                editing.ask(.renameFolder(id: folder.id, current: folder.name))
            }
            if !folder.isLive {
                Button("New Pinned Tab Here…", systemImage: "plus") {
                    editing.ask(.newTab(spaceID: editing.space.id, folderID: folder.id))
                }
            }
            if !editing.otherSpaces.isEmpty {
                Menu("Move to Space", systemImage: "rectangle.stack") {
                    ForEach(editing.otherSpaces) { space in
                        Button(spaceLabel(space)) { editing.send(.moveToSpace(itemID: folder.id, spaceID: space.id)) }
                    }
                }
            }
            Divider()
            Button("Remove Folder, Keep Tabs", systemImage: "folder.badge.minus") {
                editing.send(.deleteFolder(folderID: folder.id, keepContents: true))
            }
            Button("Delete Folder and Tabs…", systemImage: "trash", role: .destructive) {
                let count = folder.children.flatMap(\.allTabs).count
                editing.ask(.deleteFolder(id: folder.id, name: folder.name, tabCount: count))
            }
        }
    }
}

/// The long-press menu of the Space's name in the header.
struct SpaceMenu: View {
    let space: ZenSpace
    let editing: SpaceEditing

    var body: some View {
        Button("Rename Space…", systemImage: "pencil") {
            editing.ask(.renameSpace(id: space.id, current: space.name))
        }
        Button("Change Icon…", systemImage: "face.smiling") {
            editing.ask(.icon(spaceID: space.id, current: space.emoji))
        }
        Divider()
        Button("New Pinned Tab…", systemImage: "plus") {
            editing.ask(.newTab(spaceID: space.id, folderID: nil))
        }
        Button("New Folder…", systemImage: "folder.badge.plus") {
            editing.ask(.newFolder(spaceID: space.id))
        }
    }
}

private func spaceLabel(_ space: ZenSpace) -> String {
    let name = space.name.isEmpty ? "Space" : space.name
    if let emoji = space.emoji { return "\(emoji)  \(name)" }
    return name
}

// MARK: - Dragging rows

/// Lets a row be dragged, and dropped on to move another row next to it. The row under the
/// finger is tinted so it is clear where the drop goes.
struct DropTarget: ViewModifier {
    let id: String
    var isEnabled = true
    let onDrop: (String) -> Bool

    @State private var isTargeted = false

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .background {
                    RoundedRectangle(cornerRadius: SidebarRowLabel.radius, style: .continuous)
                        .fill(isTargeted ? ZenColor.fillStrong : .clear)
                }
                .draggable(id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let dragged = ids.first, dragged != id else { return false }
                    let accepted = onDrop(dragged)
                    if accepted { ZenHaptics.soft() }
                    return accepted
                } isTargeted: { targeted in
                    zenAnimate(ZenMotion.state) { isTargeted = targeted }
                }
        } else {
            content
        }
    }
}

enum DropOrder {
    /// The item a dragged row should follow once dropped on `target`: after it when coming
    /// from above, before it (after the one before it) when coming from below. Nil means first.
    /// Returns nil for the outer optional when the drop changes nothing.
    static func anchor(moving dragged: String, onto target: String, in ids: [String]) -> String?? {
        guard let from = ids.firstIndex(of: dragged), let to = ids.firstIndex(of: target), from != to else { return nil }
        var order = ids
        order.remove(at: from)
        order.insert(dragged, at: to)
        return .some(to > 0 ? order[to - 1] : nil)
    }

    /// For a row arriving from another list: it goes just before `target`.
    static func anchor(before target: String, in ids: [String]) -> String? {
        guard let index = ids.firstIndex(of: target), index > 0 else { return nil }
        return ids[index - 1]
    }
}

// MARK: - Notices

/// A line about the last edit, above the Space switcher. Tap to dismiss.
struct SpacesNoticeBanner: View {
    let notice: SpacesNotice
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            HStack(spacing: 8) {
                Image(systemName: notice.symbol)
                    .font(.system(size: 15, weight: .semibold))
                Text(notice.text)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(ZenColor.textPrimary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: ZenMetric.hitTarget)
            .background {
                Capsule()
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 20)
        .accessibilityHint("Dismisses this message")
    }
}

// MARK: - Icons

/// Emoji to choose a Space's icon from. Desktop also offers its own drawn icons, which a phone
/// cannot show; a Space that has one keeps it unless another is picked here.
struct SpaceIconPicker: View {
    let current: String?
    let choose: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    private static let emoji = [
        "💼", "🏠", "📚", "🎓", "💻", "🧪", "🎨", "🎵", "🎮", "🛒", "✈️", "🍳",
        "💡", "📝", "📈", "💰", "🧘", "🏃", "⚽️", "🌱", "🌍", "☀️", "🌙", "⭐️",
        "❤️", "🔥", "⚡️", "🚀", "🎯", "🧩", "📷", "🎬", "📰", "🔒", "🛠️", "🐾",
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                        ForEach(Self.emoji, id: \.self) { emoji in
                            Button {
                                pick(emoji)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 28))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                                    .background {
                                        RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous)
                                            .fill(emoji == current ? ZenColor.fillStrong : ZenColor.fill)
                                    }
                            }
                            .buttonStyle(.pressable)
                            .accessibilityAddTraits(emoji == current ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 10) {
                        TextField("Or type an emoji", text: $typed)
                            .font(.system(size: 17))
                            .submitLabel(.done)
                            .onSubmit { pickTyped() }
                            .padding(.horizontal, 14)
                            .frame(height: ZenMetric.capsuleHeight)
                            .background(Capsule().fill(ZenColor.fill))
                        Button("Use", action: pickTyped)
                            .buttonStyle(.pressable)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(ZenColor.textPrimary)
                            .hitTarget()
                            .disabled(typedEmoji == nil)
                    }
                }
                .padding(ZenMetric.gutter)
            }
            .navigationTitle("Space Icon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .destructiveAction) {
                    Button("No Icon") { pick(nil) }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The first emoji in what was typed, if it is one.
    private var typedEmoji: String? {
        guard let first = typed.trimmingCharacters(in: .whitespaces).first,
              first.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0.properties.isEmoji && $0.value > 0x238C })
        else { return nil }
        return String(first)
    }

    private func pickTyped() {
        guard let typedEmoji else { return }
        pick(typedEmoji)
    }

    private func pick(_ emoji: String?) {
        choose(emoji)
        dismiss()
    }
}
