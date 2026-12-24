import SwiftUI
import ZenDesign

/// The whole screen: the stage (page, tab deck, bar, page menu) and, above it, the search sheet.
///
/// Nothing steps back or shrinks when a sheet rises. As in Arc Search, the page stays where it
/// is and the sheet sits on top of it, so it is always clear what the sheet belongs to.
/// Controls are drawn in plain ink (`ZenColor.accent`); only text editing keeps the system blue.
struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model

        ZStack {
            GeometryReader { proxy in
                let insets = proxy.safeAreaInsets
                let screen = CGSize(
                    width: proxy.size.width + insets.leading + insets.trailing,
                    height: proxy.size.height + insets.top + insets.bottom
                )
                ZStack(alignment: .top) {
                    Stage(screen: screen, insets: insets)
                    // Settings and Spaces: Arc-style sheets over the stage, which stays put.
                    SheetLayer(screen: screen, insets: insets)
                }
                .frame(width: screen.width, height: screen.height)
                .ignoresSafeArea()
            }
            // The keyboard belongs to the search sheet; the stage must not move for it.
            .ignoresSafeArea(.keyboard)

            SearchLayer()
        }
        .fullScreenCover(item: $model.reader) { article in
            ReaderScreen(article: article)
        }
        .onChange(of: model.statusBarStyle) {
            model.onStatusBarChange?()
        }
    }
}

/// The search sheet and the dimming behind it. This layer follows the keyboard, so the sheet
/// rides up on it.
private struct SearchLayer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let isSearching = model.search != nil

        ZStack(alignment: .bottom) {
            // Shares the sheet's timing: the two arrive and leave as one.
            ZenColor.scrim
                .opacity(isSearching ? 1 : 0)
                .ignoresSafeArea()
                .allowsHitTesting(isSearching)
                .onTapGesture { model.dismissSearch() }
                .accessibilityHidden(true)

            if let mode = model.search {
                SearchSheet(
                    mode: mode,
                    initialText: mode == .currentTab ? model.tabs.active?.url?.absoluteString ?? "" : ""
                )
                // Its own height, and then the home indicator's strip it starts above. No
                // further than that: it should come out from behind the keyboard at once.
                .transition(.zen(.move(edge: .bottom).combined(with: .offset(y: 40))))
            }
        }
    }
}

/// Everything that belongs to browsing, stacked back to front.
private struct Stage: View {
    @Environment(AppModel.self) private var model
    let screen: CGSize
    let insets: EdgeInsets

    var body: some View {
        let barHeight = BottomBar.height(bottomInset: insets.bottom)
        let isCovered = model.isMenuOpen || model.isOverviewMounted

        ZStack(alignment: .bottom) {
            BrowserScreen(insets: insets, obscuredBottom: model.isChromeHidden ? 0 : barHeight)
                .accessibilityHidden(isCovered)

            if model.isOverviewMounted {
                TabDeck(
                    layout: TabDeckLayout(screen: screen, insets: insets),
                    activeIndex: model.tabs.tabs.firstIndex { $0.id == model.tabs.activeID } ?? 0,
                    tabs: model.tabs.tabs
                )
                .modifier(
                    ZoomThrough(
                        progress: model.overviewProgress,
                        zoomedScale: model.overviewZoom,
                        anchor: model.overviewAnchor
                    )
                )
            }

            // Above the deck on purpose: the bar holds still while the page zooms beneath it.
            BottomBar(bottomInset: insets.bottom)
                .offset(y: model.isChromeHidden ? barHeight : 0)
                .accessibilityHidden(model.isMenuOpen)

            if model.isOverviewMounted, !model.account.isSignedIn, !model.settings.hasDismissedSyncPrompt {
                SyncPrompt()
                    .padding(.leading, 18)
                    .padding(.trailing, 86)
                    // The tail's point stops just above the Spaces button.
                    .padding(.bottom, barHeight)
                    // Arrives once the deck has all but settled, and is gone before it zooms.
                    .modifier(FadeWindow(progress: model.overviewProgress, window: 0.75...1))
                    .transition(.zen(.opacity))
            }

            if let notice = model.notice {
                NoticeToast(notice: notice)
                    .padding(.bottom, barHeight + 10)
                    .transition(
                        .zen(
                            .asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.95, anchor: .bottom)).combined(with: .offset(y: 8)),
                                removal: .opacity.combined(with: .offset(y: 6))
                            )
                        )
                    )
                    .id(notice.id)
            }

            // Shares the menu's timing: the two arrive and leave as one.
            ZenColor.scrim
                .opacity(model.isMenuOpen ? 1 : 0)
                .allowsHitTesting(model.isMenuOpen)
                .onTapGesture { model.closeMenu() }
                .accessibilityHidden(true)

            PageMenu(bottomInset: insets.bottom)
        }
    }
}

/// A line of news above the bar: a download started, a page had no article.
private struct NoticeToast: View {
    @Environment(AppModel.self) private var model
    let notice: Notice

    var body: some View {
        Button {
            let destination = notice.opens
            model.dismissNotice()
            if let destination { model.sheet = destination }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: notice.symbol)
                    .font(.system(size: 16, weight: .semibold))
                Text(notice.text)
                    .font(.system(size: 15, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(ZenColor.textPrimary)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background {
                Capsule()
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.pressable)
        .padding(.horizontal, 24)
        .accessibilityHint(notice.opens == nil ? "Dismisses this message" : "Opens Downloads")
    }
}
