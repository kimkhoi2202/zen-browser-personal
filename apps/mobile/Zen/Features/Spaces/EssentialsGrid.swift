import SwiftUI
import UIKit
import ZenDesign
import ZenSync

/// Essentials as Zen draws them at the top of its sidebar: icon tiles that share each row.
///
/// A phone row holds at most three, and the rows are balanced rather than filled left to right:
/// five Essentials are three over two, seven are three, two and two. Every row spans the full
/// width, so the edges line up whatever the count.
struct EssentialsGrid: View {
    @Environment(\.spaceEditing) private var editing
    let tabs: [ZenTab]
    let onOpen: (ZenTab) -> Void

    static let spacing: CGFloat = 10

    var body: some View {
        GlassEffectContainer(spacing: Self.spacing) {
            VStack(spacing: Self.spacing) {
                ForEach(Self.rows(of: tabs.count), id: \.lowerBound) { range in
                    HStack(spacing: Self.spacing) {
                        ForEach(tabs[range]) { tab in
                            EssentialTile(tab: tab) { onOpen(tab) }
                                .modifier(DropTarget(id: tab.id, isEnabled: editing != nil) { drop($0, onto: tab) })
                        }
                    }
                }
            }
        }
    }

    /// Another Essential dropped here takes this one's place; a pinned tab becomes an Essential.
    private func drop(_ dragged: String, onto target: ZenTab) -> Bool {
        guard let editing else { return false }
        let ids = tabs.map(\.id)
        if ids.contains(dragged) {
            guard let anchor = DropOrder.anchor(moving: dragged, onto: target.id, in: ids) else { return false }
            editing.send(.moveEssential(tabID: dragged, afterID: anchor))
            return true
        }
        guard editing.isMovableTab(dragged) else { return false }
        editing.send(.setEssential(tabID: dragged, isEssential: true, spaceID: editing.space.id))
        return true
    }

    /// Splits `count` tiles into rows of at most three, fullest rows first.
    static func rows(of count: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let rowCount = (count + 2) / 3
        var ranges: [Range<Int>] = []
        var start = 0
        for row in 0..<rowCount {
            // Spread the remainder over the first rows, so no row has two fewer than another.
            let size = count / rowCount + (row < count % rowCount ? 1 : 0)
            ranges.append(start..<(start + size))
            start += size
        }
        return ranges
    }
}

/// One Essential: its icon on a pane of Liquid Glass, which picks up the Space's colours
/// behind it and lights its own rim, instead of a flat dark block stamped on the sidebar.
private struct EssentialTile: View {
    let tab: ZenTab
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Favicon(url: tab.url, size: 26)
                .frame(maxWidth: .infinity)
                .frame(height: 58)
                .background {
                    // The site's own colours, washed through the pane, so each tile is its site
                    // and the glass has something to bend even on a dark Space.
                    Favicon(url: tab.url, size: 46)
                        .blur(radius: 18)
                        .opacity(0.45)
                        .accessibilityHidden(true)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        // The menu sits under the glass: an interactive pane takes the long press for itself.
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu { EssentialMenu(tab: tab) }
        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityLabel(tab.displayTitle)
    }
}

/// A small heading over a group. Uppercase needs its letters opened up to stay readable.
struct SectionLabel: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.7)
            .foregroundStyle(ZenColor.textSecondary)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// What a row in Zen's sidebar holds: a small icon and the title, on the Space's colours.
/// Zen draws 16 pt icons in 36 pt rows on a computer; a finger needs 44 pt, and the type steps
/// up to match.
struct SidebarRowLabel: View {
    static let height: CGFloat = ZenMetric.hitTarget
    static let radius: CGFloat = 12

    let url: URL
    let title: String
    var indent: CGFloat = 0

    var body: some View {
        HStack(spacing: 11) {
            Favicon(url: url, size: 18)
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(ZenColor.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, 10 + indent)
        .padding(.trailing, 10)
        .frame(height: Self.height)
        .contentShape(Rectangle())
    }
}

/// One synced tab as a sidebar row.
struct SyncedTabRow: View {
    let tab: ZenTab
    /// The Space or folder whose list the row is in.
    let parentID: String
    var indent: CGFloat = 0
    var isInSplit = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SidebarRowLabel(url: tab.url, title: tab.displayTitle, indent: indent)
        }
        .buttonStyle(RowButtonStyle(cornerRadius: SidebarRowLabel.radius))
        .contextMenu { TabMenu(tab: tab, parentID: parentID, isInSplit: isInSplit) }
    }
}

/// The hairline Zen draws between pinned and open tabs. Zen puts a Clear button on it; here it
/// says how many tabs are open instead.
struct TabsSeparator: View {
    let count: Int

    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(ZenColor.separator)
                .frame(height: 1)
            Text(count == 1 ? "1 tab" : "\(count) tabs")
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(ZenColor.textTertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count == 1 ? "1 open tab" : "\(count) open tabs")
    }
}
