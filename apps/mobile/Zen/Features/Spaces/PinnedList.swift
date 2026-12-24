import SwiftUI
import ZenDesign
import ZenSync

/// A Space's sidebar rows: tabs, folders that open in place, and split views.
///
/// While the account can be edited, every row has a long-press menu, and pinned rows can be
/// dragged: onto another row in the same list to reorder, onto a folder to put a tab in it, or
/// from a folder onto a row of the Space to take it out.
struct PinnedList: View {
    @Environment(\.spaceEditing) private var editing
    let items: [ZenItem]
    /// The Space or folder these rows belong to.
    let parentID: String
    var depth = 0
    /// Pinned rows reorder; the open tabs below the hairline do not.
    var reorders = true
    let onOpen: (ZenTab) -> Void

    var body: some View {
        ForEach(items) { item in
            switch item {
            case .tab(let tab):
                SyncedTabRow(tab: tab, parentID: parentID, indent: CGFloat(depth) * 18) { onOpen(tab) }
                    .modifier(DropTarget(id: tab.id, isEnabled: canDrag) { drop($0, onto: item) })
            case .folder(let folder):
                FolderRows(folder: folder, depth: depth, onOpen: onOpen)
                    .modifier(DropTarget(id: folder.id, isEnabled: canDrag) { drop($0, onto: item) })
            case .split(let split):
                // A phone shows one page at a time, so a split view lists its pages. Dragging
                // any of them moves the split as a whole.
                ForEach(split.tabs) { tab in
                    SyncedTabRow(tab: tab, parentID: parentID, indent: CGFloat(depth) * 18, isInSplit: true) { onOpen(tab) }
                        .modifier(DropTarget(id: split.id, isEnabled: canDrag) { drop($0, onto: item) })
                }
            }
        }
    }

    private var canDrag: Bool { editing != nil && reorders }

    private func drop(_ dragged: String, onto target: ZenItem) -> Bool {
        guard let editing else { return false }
        let ids = items.map(\.id)
        if ids.contains(dragged) {
            guard let anchor = DropOrder.anchor(moving: dragged, onto: target.id, in: ids) else { return false }
            editing.send(.movePinned(itemID: dragged, parentID: parentID, afterID: anchor))
            return true
        }
        guard editing.isMovableTab(dragged) else { return false }
        if case .folder(let folder) = target, !folder.isLive {
            editing.send(.moveToFolder(tabID: dragged, folderID: folder.id))
            return true
        }
        guard parentID == editing.space.id else { return false }
        // Out of a folder and into the Space's own list, just before the row it landed on.
        editing.send(.moveToSpace(itemID: dragged, spaceID: editing.space.id))
        editing.send(.movePinned(itemID: dragged, parentID: parentID, afterID: DropOrder.anchor(before: target.id, in: ids)))
        return true
    }
}

private struct FolderRows: View {
    let folder: ZenFolder
    let depth: Int
    let onOpen: (ZenTab) -> Void

    @State private var isOpen = false

    var body: some View {
        let count = folder.children.flatMap(\.allTabs).count

        VStack(spacing: 0) {
            Button {
                // The rows below are on screen and make room: ease in and out.
                zenAnimate(ZenMotion.move()) { isOpen.toggle() }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: isOpen ? "folder.fill" : "folder")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(ZenColor.textSecondary)
                        .frame(width: 18)
                    Text(folder.name.isEmpty ? "Folder" : folder.name)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(ZenColor.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(count)")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(ZenColor.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ZenColor.textTertiary)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
                .padding(.leading, 10 + CGFloat(depth) * 18)
                .padding(.trailing, 10)
                .frame(height: SidebarRowLabel.height)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowButtonStyle(cornerRadius: SidebarRowLabel.radius))
            .contextMenu { FolderMenu(folder: folder) }
            .accessibilityLabel("\(folder.name.isEmpty ? "Folder" : folder.name), \(count) \(count == 1 ? "tab" : "tabs")")
            .accessibilityValue(isOpen ? "Open" : "Closed")

            if isOpen {
                PinnedList(items: folder.children, parentID: folder.id, depth: depth + 1, onOpen: onOpen)
                    .transition(.zen(.opacity))
            }
        }
    }
}
