import SwiftUI
import UIKit
import ZenDesign

/// Everything about the current page, one tap from the bar's chevron, laid out as Arc Search
/// lays it out: a sheet of frosted glass rising from the bottom edge with an address capsule,
/// four tiles, and rows that unfold in place.
///
/// It stays mounted and is moved by state, so a second tap or a drag can reverse it mid-flight
/// instead of waiting for it to finish opening.
struct PageMenu: View {
    @Environment(AppModel.self) private var model
    let bottomInset: CGFloat

    @State private var drag: CGFloat = 0
    @State private var height: CGFloat = 420
    /// Open unless put away, and remembered: Arc Search keeps it unfolded.
    @AppStorage("menu.showsDisplayOptions") private var showsDisplayOptions = true
    @State private var didCopy = false
    @State private var copyReset: Task<Void, Never>?

    var body: some View {
        let isOpen = model.isMenuOpen
        let barHeight = BottomBar.height(bottomInset: bottomInset)
        // Closed, the sheet is drawn down into the bar with its address capsule centred on the
        // bar's control line, so opening it reads as the bar growing into the menu.
        let closedOffset = max(0, height - barHeight + ZenMetric.barControlLine - (18 + ZenMetric.capsuleHeight / 2))

        VStack(spacing: 0) {
            if let tab = model.tabs.active {
                addressCapsule(tab)
                    .padding(.top, 18)
                tiles(tab)
                    .padding(.top, 17)
                displayOptions(tab)
                    .padding(.top, 15)
                VStack(spacing: 0) {
                    if model.canSendToComputer(tab) {
                        MenuRow(symbol: "laptopcomputer.and.arrow.down", title: "Send to Computer", accessory: .none) {
                            model.closeMenu()
                            model.sendToComputer(tab)
                        }
                        .accessibilityHint("Opens this page in Zen on your computer")
                        RowSeparator()
                    }
                    MenuRow(symbol: "gearshape", title: "Site Settings", accessory: .none) {
                        model.closeMenu()
                        model.sheet = .siteSettings
                    }
                }
                .background { GlassControl(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous)) }
                .clipShape(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous))
                .padding(.top, 17)
                if model.settings.blocksAds, tab.url?.host != nil {
                    blockingCard(tab)
                        .padding(.top, 17)
                }
            }
        }
        .padding(.horizontal, ZenMetric.gutter)
        .padding(.bottom, max(bottomInset, 12) + 2)
        .frame(maxWidth: .infinity)
        .background { SheetGlass() }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .offset(y: isOpen ? drag : closedOffset)
        // Arrives at once and leaves late, so it is never seen as a separate sheet sliding.
        .animation(isOpen ? ZenMotion.enter(0.1) : ZenMotion.exit(0.16).delay(0.1)) {
            $0.opacity(isOpen ? 1 : 0)
        }
        .pageColorScheme(model.pageColorScheme)
        .allowsHitTesting(isOpen)
        .onChange(of: closedOffset, initial: true) { _, rise in model.menuRise = rise }
        // Always mounted, so it must leave the accessibility tree whenever it is closed.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isOpen ? .isModal : [])
        .accessibilityHidden(!isOpen)
        .accessibilityAction(.escape) { model.closeMenu() }
        .gesture(dismissDrag)
        .onChange(of: isOpen) { _, open in
            // Forget where the last visit left it, without animating the change.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if open { drag = 0 }
            }
        }
    }

    // MARK: Back, forward, address, link, reload

    private func addressCapsule(_ tab: BrowserTab) -> some View {
        HStack(spacing: 0) {
            CapsuleIcon(label: "Back", isEnabled: tab.canGoBack) {
                tab.goBack()
            } icon: {
                Image(systemName: "chevron.left")
            }
            CapsuleIcon(label: "Forward", isEnabled: tab.canGoForward) {
                tab.goForward()
            } icon: {
                Image(systemName: "chevron.right")
            }

            Button {
                model.presentSearch(.currentTab)
            } label: {
                HStack(spacing: 5) {
                    if tab.isPrivate {
                        Image(systemName: "eyes")
                            .font(.system(size: 13, weight: .semibold))
                    } else if !tab.isSecure, tab.url != nil {
                        Image(systemName: "lock.slash.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(ZenColor.danger)
                            .accessibilityLabel("Not secure")
                    }
                    // The site, as Arc Search shows it; the title only when there is no address.
                    Text(tab.displayHost.isEmpty ? tab.displayTitle : tab.displayHost)
                        .font(.system(size: 17, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .foregroundStyle(ZenColor.textPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: ZenMetric.capsuleHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Address, \(tab.displayHost)")
            .accessibilityHint("Edits the address")

            CapsuleIcon(label: didCopy ? "Link copied" : "Copy link") {
                copyLink(of: tab)
            } icon: {
                IconSwap("link", alternate: "checkmark", showsAlternate: didCopy)
            }
            CapsuleIcon(label: tab.isLoading ? "Stop loading" : "Reload") {
                tab.reloadOrStop()
            } icon: {
                IconSwap("arrow.clockwise", alternate: "xmark", showsAlternate: tab.isLoading)
            }
        }
        .padding(.horizontal, 6)
        .background { GlassControl(Capsule()) }
    }

    private func copyLink(of tab: BrowserTab) {
        guard let url = tab.url else { return }
        UIPasteboard.general.url = url
        ZenHaptics.success()
        UIAccessibility.post(notification: .announcement, argument: "Link copied")
        didCopy = true
        copyReset?.cancel()
        copyReset = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            didCopy = false
        }
    }

    // MARK: Tiles

    private func tiles(_ tab: BrowserTab) -> some View {
        HStack(alignment: .top, spacing: ZenMetric.tileGap) {
            Tile(title: "Find on Page") {
                model.closeMenu()
                tab.presentFindOnPage()
            } icon: {
                Image(systemName: "doc.text.magnifyingglass")
            }

            Tile(title: "Reader Mode") {
                model.closeMenu()
                model.openReader(for: tab)
            } icon: {
                Image(systemName: "doc.plaintext")
            }

            Tile(title: tab.isPinned ? "Pinned" : "Pin") {
                ZenHaptics.select()
                model.tabs.setPinned(!tab.isPinned, for: tab)
            } icon: {
                IconSwap("pin", alternate: "pin.fill", showsAlternate: tab.isPinned)
            }
            .accessibilityValue(tab.isPinned ? "On" : "Off")
            .accessibilityHint("Pinned tabs are never archived")

            if let url = tab.url {
                ShareLink(item: url) {
                    TileFace(title: "Share") { Image(systemName: "square.and.arrow.up") }
                }
                .buttonStyle(TileButtonStyle())
            }
        }
    }

    // MARK: Display options

    private func displayOptions(_ tab: BrowserTab) -> some View {
        VStack(spacing: 0) {
            MenuRow(
                symbol: "doc.richtext",
                title: "Display Options",
                accessory: .disclosure(isOpen: showsDisplayOptions)
            ) {
                zenAnimate(ZenMotion.unfold) { showsDisplayOptions.toggle() }
            }
            .accessibilityValue(showsDisplayOptions ? "Expanded" : "Collapsed")

            if showsDisplayOptions {
                VStack(spacing: 0) {
                    RowSeparator()
                    if let url = tab.url, let translated = Self.translation(of: url) {
                        MenuRow(symbol: "globe.americas.fill", title: "Translate", height: ZenMetric.groupedRowHeight, accessory: .none) {
                            model.closeMenu()
                            tab.load(translated)
                        }
                        .accessibilityHint("Opens this page translated by Google")
                        RowSeparator()
                    }
                    MenuRow(symbol: "doc.plaintext", title: "Reader Mode", height: ZenMetric.groupedRowHeight, accessory: .none) {
                        model.closeMenu()
                        model.openReader(for: tab)
                    }
                    RowSeparator()
                    HStack(spacing: 0) {
                        MenuRowLabel(symbol: "textformat.size", title: "Page Zoom")
                        Spacer(minLength: 8)
                        ZoomStepper(tab: tab)
                            .padding(.trailing, 9)
                    }
                    .frame(height: ZenMetric.groupedRowHeight)
                    RowSeparator()
                    // An action, as in Arc, that names whichever version the page is not showing.
                    MenuRow(
                        symbol: tab.prefersDesktopSite ? "iphone" : "laptopcomputer",
                        title: tab.prefersDesktopSite ? "Request Mobile Site" : "Request Desktop Site",
                        height: ZenMetric.groupedRowHeight,
                        accessory: .none
                    ) {
                        ZenHaptics.select()
                        tab.toggleDesktopSite()
                    }
                }
                // Rows slide out from under the header as the sheet grows around them.
                .transition(.zen(.opacity.combined(with: .offset(y: -8))))
            }
        }
        .background { GlassControl(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous)) }
        .clipShape(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous))
    }

    /// The page through Google Translate, into the phone's first language.
    private static func translation(of url: URL) -> URL? {
        guard url.scheme == "https" || url.scheme == "http",
              url.host?.hasSuffix("translate.goog") == false,
              let language = Locale.preferredLanguages.first.map({ Locale(identifier: $0).language.languageCode?.identifier ?? "en" })
        else { return nil }
        var components = URLComponents(string: "https://translate.google.com/translate")
        components?.queryItems = [
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: language),
            URLQueryItem(name: "hl", value: language),
            URLQueryItem(name: "u", value: url.absoluteString),
        ]
        return components?.url
    }

    // MARK: Blocking

    /// Arc's note at the foot of the menu: what blocking did here, and the way out when a page
    /// breaks because of it.
    private func blockingCard(_ tab: BrowserTab) -> some View {
        let host = tab.url?.host
        let isBlocking = !model.blocker.isUnblocked(host, in: model.settings)
        return Button {
            guard let host else { return }
            ZenHaptics.select()
            model.blocker.setBlocking(!isBlocking, forHost: host, in: model.settings)
            model.blockingSettingsChanged()
            model.closeMenu()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Group {
                    if isBlocking {
                        Text("Zen is blocking ads and trackers")
                    } else {
                        Text("Ads and trackers are allowed here")
                    }
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(ZenColor.textPrimary)
                Text(isBlocking ? "Problems? Tap to restore original page" : "Tap to block them again")
                    .font(.system(size: 14))
                    .foregroundStyle(ZenColor.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHighlightStyle())
        .background { GlassControl(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous)) }
        .clipShape(RoundedRectangle(cornerRadius: ZenMetric.rowRadius, style: .continuous))
        .accessibilityHint(isBlocking ? "Turns blocking off for this site and reloads it" : "Turns blocking back on for this site")
    }

    // MARK: Dragging the sheet away

    /// Drag the sheet down to put it away. It has to be a real pull, as in Arc: a brush or a
    /// short flick lets it settle back (see `ZenSheetDrag`). Pulled up, it gives a little.
    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                drag = ZenSheetDrag.offset(for: value.translation.height)
            }
            .onEnded { value in
                let translation = value.translation.height
                if ZenSheetDrag.shouldDismiss(translation: translation, velocity: value.velocity.height, height: height) {
                    model.closeMenu()
                } else {
                    zenAnimate(ZenMotion.gesture) { drag = 0 }
                }
            }
    }
}

// MARK: - Parts

/// An icon inside the address capsule, 39 pt apart as in Arc Search, 44 pt to the finger.
private struct CapsuleIcon<Icon: View>: View {
    let label: String
    var isEnabled = true
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            icon
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(isEnabled ? ZenColor.textPrimary : ZenColor.textTertiary)
                .frame(width: 39, height: ZenMetric.capsuleHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}

private struct Tile<Icon: View>: View {
    let title: String
    let action: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: action) {
            TileFace(title: title) { icon }
        }
        .buttonStyle(TileButtonStyle())
        .accessibilityLabel(title)
    }
}

/// A square of glass with its name underneath, outside the square.
private struct TileFace<Icon: View>: View {
    let title: String
    @ViewBuilder let icon: Icon

    var body: some View {
        VStack(spacing: 8) {
            // A square as wide as the tile's share of the row, whatever the icon's own size.
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    icon
                        .font(.system(size: 25, weight: .regular))
                        .foregroundStyle(ZenColor.textPrimary)
                }
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(ZenColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Only the square reacts to a press; the name under it stays still.
private struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: ZenMetric.tileRadius, style: .continuous)
            configuration.label
                .background(alignment: .top) {
                    GlassControl(shape, isPressed: configuration.isPressed)
                        .aspectRatio(1, contentMode: .fit)
                }
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .animation(reduceMotion ? nil : ZenMotion.press, value: configuration.isPressed)
        }
    }
}

private struct MenuRowLabel: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .regular))
                .frame(width: 54)
            Text(title)
                .font(.system(size: 17))
                .lineLimit(1)
        }
        .foregroundStyle(ZenColor.textPrimary)
    }
}

private struct MenuRow: View {
    enum Accessory {
        case chevron
        case disclosure(isOpen: Bool)
        case check(isOn: Bool)
        case none
    }

    let symbol: String
    let title: String
    var height: CGFloat = ZenMetric.capsuleHeight
    var accessory: Accessory = .chevron
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                MenuRowLabel(symbol: symbol, title: title)
                Spacer(minLength: 8)
                Group {
                    switch accessory {
                    case .chevron:
                        Image(systemName: "chevron.right")
                    case .disclosure(let isOpen):
                        // One chevron that turns, so the change of state is a single movement.
                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(isOpen ? 180 : 0))
                    case .check(let isOn):
                        Image(systemName: "checkmark")
                            .foregroundStyle(ZenColor.accent)
                            .opacity(isOn ? 1 : 0)
                    case .none:
                        EmptyView()
                    }
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(ZenColor.textSecondary)
                .frame(width: 20)
                .padding(.trailing, 16)
            }
            .frame(height: height)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowHighlightStyle())
    }
}

/// Rows that share one glass background highlight edge to edge and do not move.
private struct RowHighlightStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? ZenColor.fill : .clear)
    }
}

private struct RowSeparator: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(ZenColor.separator)
            .frame(height: 1 / displayScale)
    }
}

/// Smaller and larger text, with the current size beside them once it is not 100%.
private struct ZoomStepper: View {
    let tab: BrowserTab

    var body: some View {
        HStack(spacing: 0) {
            // Sits before the buttons, which are pinned to the row's edge, so they never move.
            if tab.pageZoom != 1 {
                Button {
                    tab.resetZoom()
                } label: {
                    Text(tab.pageZoom, format: .percent.precision(.fractionLength(0)))
                        .font(.system(size: 15).monospacedDigit())
                        .foregroundStyle(ZenColor.textSecondary)
                        .frame(height: 44)
                        .padding(.horizontal, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Reset zoom")
                .accessibilityValue(Text(tab.pageZoom, format: .percent.precision(.fractionLength(0))))
            }

            HStack(spacing: 0) {
                step("minus", label: "Zoom out", isEnabled: tab.canZoomOut) { tab.zoomOut() }
                Rectangle()
                    .fill(ZenColor.separator)
                    .frame(width: 1, height: 16)
                step("plus", label: "Zoom in", isEnabled: tab.canZoomIn) { tab.zoomIn() }
            }
            .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ZenColor.fill) }
        }
    }

    private func step(_ symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isEnabled ? ZenColor.textPrimary : ZenColor.textTertiary)
                .frame(width: 44, height: 30)
                // 30 pt tall to the eye, 44 pt to the finger.
                .contentShape(Rectangle().inset(by: -7))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(label)
    }
}
