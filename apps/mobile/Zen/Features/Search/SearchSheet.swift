import SwiftUI
import ZenDesign
import ZenSync

/// Where every visit starts, as in Arc Search: a compact sheet of frosted glass that sits
/// directly on the keyboard, with the field on top and results under it. The page stays in
/// view above.
///
/// Before anything is typed it shows the current Space's Essentials and pinned tabs, so the
/// phone's new-tab view is the desktop sidebar. While typing, results change with no motion at
/// all: this happens on every keystroke, and movement there would only get in the way.
struct SearchSheet: View {
    @Environment(AppModel.self) private var model
    let mode: AppModel.SearchMode

    @State private var text: String
    @State private var suggestions = SearchSuggestions()
    @State private var drag: CGFloat = 0
    @State private var height: CGFloat = 200

    /// Enough to be useful, few enough that the sheet stays small and the page stays in view.
    private static let maxRows = 6

    init(mode: AppModel.SearchMode, initialText: String) {
        self.mode = mode
        _text = State(initialValue: initialText)
    }

    var body: some View {
        @Bindable var model = model
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isUntouched = query.isEmpty || (mode == .currentTab && text == currentAddress)

        VStack(spacing: 0) {
            field(isPrivate: $model.opensPrivateTabs)
                .padding(.top, 16)
            if isUntouched {
                if mode == .newTab, !model.opensPrivateTabs {
                    SearchHome()
                }
            } else {
                results(for: query)
                    .padding(.top, 6)
            }
        }
        .padding(.horizontal, ZenMetric.gutter)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background {
            // The glass runs on under the keyboard, so no gap opens between them as they move.
            SheetGlass()
                .ignoresSafeArea(.all, edges: .bottom)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .offset(y: drag)
        .gesture(dismissDrag)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { model.dismissSearch() }
        .onChange(of: text) {
            suggestions.update(
                for: text,
                engine: model.settings.searchEngine,
                // Nothing typed in a private tab leaves the phone before Go is pressed.
                enabled: model.settings.showsSearchSuggestions && !(mode == .newTab && model.opensPrivateTabs)
            )
        }
    }

    private var currentAddress: String {
        model.tabs.active?.url?.absoluteString ?? ""
    }

    // MARK: Field

    private func field(isPrivate: Binding<Bool>) -> some View {
        HStack(spacing: 0) {
            SearchField(
                text: $text,
                placeholder: isPrivate.wrappedValue && mode == .newTab ? "Search privately…" : "Search…",
                selectsAllOnFocus: mode == .currentTab
            ) {
                model.submit(text)
            }
            .padding(.leading, 25)

            // Always laid out, so the field does not change width when it appears.
            Button {
                text = ""
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(ZenColor.textTertiary)
                    .frame(width: 40, height: ZenMetric.capsuleHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(text.isEmpty ? 0 : 1)
            .disabled(text.isEmpty)
            .accessibilityLabel("Clear text")

            if mode == .newTab {
                Button {
                    ZenHaptics.select()
                    isPrivate.wrappedValue.toggle()
                } label: {
                    IconSwap("eyes", alternate: "eyes.inverse", showsAlternate: isPrivate.wrappedValue)
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(isPrivate.wrappedValue ? ZenColor.accent : ZenColor.textTertiary)
                        .frame(width: 46, height: ZenMetric.capsuleHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                .padding(.trailing, 6)
                .accessibilityLabel("Private tab")
                .accessibilityValue(isPrivate.wrappedValue ? "On" : "Off")
                .accessibilityHint("A private tab keeps no history, cookies or picture")
            } else {
                Color.clear.frame(width: 12)
            }
        }
        .frame(height: ZenMetric.capsuleHeight)
        .background { GlassControl(Capsule()) }
    }

    /// Pull the sheet down to put it away. It has to be a real pull, as in Arc: a brush or a
    /// short flick lets it settle back (see `ZenSheetDrag`). The release's speed carries into
    /// the closing animation.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                drag = ZenSheetDrag.offset(for: value.translation.height)
            }
            .onEnded { value in
                let translation = value.translation.height
                let speed = value.velocity.height
                if ZenSheetDrag.shouldDismiss(translation: translation, velocity: speed, height: height) {
                    model.dismissSearch(velocity: ZenSheetDrag.springVelocity(speed, remaining: height - drag))
                } else {
                    zenAnimate(ZenMotion.gesture) { drag = 0 }
                }
            }
    }

    // MARK: Results

    @ViewBuilder
    private func results(for query: String) -> some View {
        let address = URLResolver.directURL(for: query)
        let engine = model.settings.searchEngine
        let openTabs = Array(model.tabs.tabs.filter { !$0.isPrivate && $0.matches(query) }.prefix(2))
        let synced = syncedTabs(matching: query, excluding: Set(openTabs.compactMap(\.url)))
        let fixed = (address == nil ? 1 : 2) + openTabs.count + synced.count
        let typed = Array(suggestions.items.filter { $0.caseInsensitiveCompare(query) != .orderedSame }.prefix(max(0, Self.maxRows - fixed)))

        VStack(spacing: 0) {
            if let address {
                ResultRow(icon: .site(address), title: address.host ?? query, caption: "Go to site") {
                    model.navigate(to: address)
                }
            }
            ResultRow(icon: .symbol("magnifyingglass"), title: query, caption: address == nil ? nil : engine.name) {
                if let url = engine.searchURL(for: query) { model.navigate(to: url) }
            }
            ForEach(openTabs) { tab in
                ResultRow(icon: .site(tab.url), title: tab.displayTitle, caption: "Open tab") {
                    model.switchTo(tab)
                }
            }
            ForEach(synced) { tab in
                ResultRow(icon: .site(tab.url), title: tab.displayTitle, caption: "Zen desktop") {
                    model.navigate(to: tab.url)
                }
            }
            ForEach(typed, id: \.self) { suggestion in
                ResultRow(icon: .symbol("magnifyingglass"), title: suggestion, caption: nil) {
                    if let url = engine.searchURL(for: suggestion) { model.navigate(to: url) }
                } refine: {
                    text = suggestion + " "
                }
            }
        }
    }

    private func syncedTabs(matching query: String, excluding open: Set<URL>) -> [ZenTab] {
        guard let snapshot = model.account.snapshot, !(mode == .newTab && model.opensPrivateTabs) else { return [] }
        return Array(
            snapshot.spaces.allTabs
                .filter { !open.contains($0.url) }
                .filter {
                    $0.displayTitle.localizedStandardContains(query)
                        || $0.url.absoluteString.localizedStandardContains(query)
                }
                .prefix(2)
        )
    }
}

private extension BrowserTab {
    func matches(_ query: String) -> Bool {
        title.localizedStandardContains(query) || (url?.absoluteString.localizedStandardContains(query) ?? false)
    }
}

/// One result. Tapped many times a minute, so it highlights and does not move.
private struct ResultRow: View {
    enum Icon {
        case symbol(String)
        case site(URL?)
    }

    let icon: Icon
    let title: String
    /// What kind of result this is, when it is not a plain search.
    let caption: String?
    let action: () -> Void
    /// Puts the suggestion in the field to keep typing from, instead of searching it.
    var refine: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 0) {
                    Group {
                        switch icon {
                        case .symbol(let name):
                            Image(systemName: name)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(ZenColor.textPrimary)
                        case .site(let url):
                            Favicon(url: url, size: 22)
                        }
                    }
                    .frame(width: 26)
                    .padding(.trailing, 8)

                    Text(title)
                        .font(.system(size: 18))
                        .foregroundStyle(ZenColor.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let caption {
                        Text(caption)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ZenColor.textSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background { GlassControl(RoundedRectangle(cornerRadius: 9, style: .continuous)) }
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, refine == nil ? 6 : 0)
                .frame(height: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let refine {
                Button(action: refine) {
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(ZenColor.textTertiary)
                        .frame(width: 44, height: 52)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit “\(title)” before searching")
            }
        }
    }
}

// MARK: - Before typing

/// The new-tab view: the current Space, as it looks in the desktop sidebar.
private struct SearchHome: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let space = model.currentSpace {
            let pinned = Array(space.pinned.flatMap(\.allTabs).prefix(3))
            VStack(spacing: 0) {
                if !space.essentials.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 10) {
                            ForEach(space.essentials) { tab in
                                Button {
                                    model.navigate(to: tab.url)
                                } label: {
                                    Favicon(url: tab.url, size: 26)
                                        .frame(width: 54, height: 48)
                                }
                                .buttonStyle(GlassButtonStyle(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous)))
                                .accessibilityLabel(tab.displayTitle)
                            }
                        }
                        .padding(.horizontal, ZenMetric.gutter)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.horizontal, -ZenMetric.gutter)
                    .padding(.top, 12)
                    .accessibilityLabel("Essentials")
                }
                if !pinned.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(pinned) { tab in
                            ResultRow(icon: .site(tab.url), title: tab.displayTitle, caption: nil) {
                                model.navigate(to: tab.url)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }
}
