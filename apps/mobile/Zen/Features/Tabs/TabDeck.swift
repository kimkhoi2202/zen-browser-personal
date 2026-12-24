import SwiftUI
import ZenDesign

/// Where the deck's cards sit, measured from Arc Search, and the arithmetic that lets one card
/// stand in for the whole screen.
///
/// A card is the screen at `cardScale`. Enlarging the deck by `1 / cardScale` around the right
/// point makes the card in focus cover the screen exactly, which is how the page appears to
/// shrink into its card and grow back out of it.
struct TabDeckLayout {
    static let cardScale: CGFloat = 0.65
    static let headerHeight: CGFloat = 36

    let screen: CGSize
    let insets: EdgeInsets

    /// Arc Search was measured on a 393 pt wide phone; everything horizontal scales from that.
    private var unit: CGFloat { screen.width / 393 }

    var cardSize: CGSize {
        CGSize(width: screen.width * Self.cardScale, height: screen.height * Self.cardScale)
    }

    /// Arc Search centres a card and its name in the space between the status bar and the
    /// bottom bar (measured on an iPhone 15 Pro Max: card top 239 pt of 932).
    var cardTop: CGFloat {
        let barTop = screen.height - BottomBar.height(bottomInset: insets.bottom)
        let block = Self.headerHeight + cardSize.height
        return (insets.top + barTop - block) / 2 + Self.headerHeight
    }

    /// Left edge of the card `distance` places from the one in focus. Cards to the left bunch
    /// up against the screen's edge and cards to the right spread out, as in the system's app
    /// switcher: the previous card shows a 71 pt strip, the next one starts 219 pt further on.
    func cardLeft(_ distance: CGFloat) -> CGFloat {
        (105 * pow(3.085, distance) - 21) * unit
    }

    /// Cards further back are a touch smaller, and the one coming in a touch larger.
    func scale(_ distance: CGFloat) -> CGFloat {
        1 + 0.018 * min(max(distance, -3), 1.2)
    }

    /// How far a finger travels to move the deck by one card.
    var pointsPerCard: CGFloat { 170 * unit }

    /// How to enlarge the deck so the card `distance` places from focus fills the screen.
    struct Zoom: Equatable {
        var scale: CGFloat
        var anchor: UnitPoint
    }

    func zoom(onto distance: CGFloat) -> Zoom {
        let card = frame(of: distance)
        let scale = screen.width / card.width
        // The fixed point of an enlargement by `scale` that carries the card's corner to the
        // screen's corner.
        let x = scale * card.minX / (scale - 1)
        let y = scale * card.minY / (scale - 1)
        return Zoom(scale: scale, anchor: UnitPoint(x: x / screen.width, y: y / screen.height))
    }

    /// The tab button's back card, where the previous tab's card grows from as the deck opens.
    var tabButtonCard: CGRect {
        let barTop = screen.height - BottomBar.height(bottomInset: insets.bottom)
        let center = CGPoint(x: 22 + 22 - 6, y: barTop + ZenMetric.barControlLine + 4.5)
        let width: CGFloat = 26
        let height = width * screen.height / screen.width
        return CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    func frame(of distance: CGFloat) -> CGRect {
        let scale = scale(distance)
        let size = CGSize(width: cardSize.width * scale, height: cardSize.height * scale)
        return CGRect(
            x: cardLeft(distance) - (size.width - cardSize.width) / 2,
            y: cardTop - (size.height - cardSize.height) / 2,
            width: size.width,
            height: size.height
        )
    }
}

/// Every open tab as an overlapping deck of cards. Swipe sideways to move through them, tap
/// one to open it, flick it up to close it.
struct TabDeck: View {
    @Environment(AppModel.self) private var model
    let layout: TabDeckLayout

    /// Which card is in focus, as a position between cards while the deck is moving.
    @State private var focus: CGFloat
    @State private var dragStart: CGFloat?
    @State private var dragAxis: Axis?
    @State private var liftedTab: UUID?
    @State private var lift: CGFloat = 0
    /// A card was tapped and the deck is zooming into it where it lies: nothing glides.
    @State private var isClosingInPlace = false
    /// The card that grows out of the tab button as the deck opens.
    private let enteringTab: UUID?
    /// Where the current page's card sits when the deck opens: in focus, or one place right.
    private let openingDistance: CGFloat

    /// Opens the way the system's app switcher does, and Arc Search after it: the tab before
    /// the current one comes into focus, and the current page shrinks into the card to its
    /// right, so going back to the previous tab is one tap in the middle of the screen.
    init(layout: TabDeckLayout, activeIndex: Int, tabs: [BrowserTab]) {
        self.layout = layout
        let focus = max(activeIndex - 1, 0)
        _focus = State(initialValue: CGFloat(focus))
        openingDistance = CGFloat(activeIndex - focus)
        enteringTab = activeIndex > focus && tabs.indices.contains(focus) ? tabs[focus].id : nil
    }

    var body: some View {
        let tabs = model.tabs.tabs

        ZStack(alignment: .topLeading) {
            SpaceBackdrop(gradient: model.gradient)

            if tabs.isEmpty {
                emptyState
            } else {
                ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                    let distance = CGFloat(index) - focus
                    DeckCard(
                        tab: tab,
                        layout: layout,
                        distance: distance,
                        lift: liftedTab == tab.id ? lift : 0,
                        entrance: tab.id == enteringTab ? layout.tabButtonCard : nil,
                        onSelect: { select(index) },
                        onClose: { close(tab) }
                    )
                    // Later tabs lie on top of earlier ones.
                    .zIndex(Double(index))
                    .transition(.identity)
                }
            }
        }
        .frame(width: layout.screen.width, height: layout.screen.height, alignment: .topLeading)
        .contentShape(Rectangle())
        .simultaneousGesture(deckDrag)
        .onChange(of: model.overviewTarget) { _, target in
            // Closing onto a tab chosen elsewhere (a search result, a new tab): glide to its
            // card on the zoom's own spring, so the two arrive together.
            guard !isClosingInPlace,
                  let index = model.tabs.tabs.firstIndex(where: { $0.id == target }), CGFloat(index) != focus
            else { return }
            // A touch quicker than the zoom, so the card is home before the deck fades out.
            zenAnimate(ZenMotion.deckGlide) { focus = CGFloat(index) }
        }
        .onAppear {
            // One turn later, once the cards are laid out: started now, the zoom would spend
            // its opening frames waiting for that work and appear to jump.
            let opening = layout.zoom(onto: openingDistance)
            let resting = layout.zoom(onto: 0)
            let focus = Int(focus)
            Task { @MainActor in model.overviewDidAppear(opening: opening, resting: resting, focus: focus) }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Text("No open tabs")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(ZenColor.textPrimary)
            Text("Tap + to search or enter an address.")
                .font(.system(size: 15))
                .foregroundStyle(ZenColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Moving through the deck

    /// One gesture for the whole deck, so sideways swipes and upward flicks cannot fight: the
    /// first few points of movement decide which it is, and it stays that for the whole touch.
    private var deckDrag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let tabs = model.tabs.tabs
                guard !tabs.isEmpty else { return }
                if dragAxis == nil {
                    let translation = value.translation
                    model.pauseWarming()
                    if translation.height < 0, abs(translation.height) > abs(translation.width) * 1.2,
                       let tab = card(at: value.startLocation, in: tabs) {
                        dragAxis = .vertical
                        liftedTab = tab.id
                    } else {
                        dragAxis = .horizontal
                        dragStart = focus
                    }
                }
                switch dragAxis {
                case .horizontal:
                    let raw = (dragStart ?? focus) - value.translation.width / layout.pointsPerCard
                    focus = resisted(raw, last: CGFloat(tabs.count - 1))
                case .vertical:
                    let vertical = value.translation.height
                    lift = vertical < 0 ? vertical : vertical * 0.18
                case nil:
                    break
                }
            }
            .onEnded { value in
                let axis = dragAxis
                dragAxis = nil
                switch axis {
                case .horizontal:
                    let start = dragStart ?? focus
                    dragStart = nil
                    let last = CGFloat(max(model.tabs.tabs.count - 1, 0))
                    let thrown = start - value.predictedEndTranslation.width / layout.pointsPerCard
                    let settled = min(max(thrown.rounded(), 0), last)
                    zenAnimate(ZenMotion.deckSettle) {
                        focus = settled
                    } completion: {
                        // Whichever card the deck came to rest on is likely next.
                        if focus == settled { model.warmUp(around: Int(settled)) }
                    }
                case .vertical:
                    endLift(speed: Double(-value.velocity.height))
                case nil:
                    break
                }
            }
    }

    /// Past either end the deck follows the finger at a third of the distance, so it is clear
    /// there is nothing more that way.
    private func resisted(_ value: CGFloat, last: CGFloat) -> CGFloat {
        if value < 0 { return value * 0.3 }
        if value > last { return last + (value - last) * 0.3 }
        return value
    }

    /// The card under a point, topmost first.
    private func card(at point: CGPoint, in tabs: [BrowserTab]) -> BrowserTab? {
        for index in tabs.indices.reversed() where layout.frame(of: CGFloat(index) - focus).contains(point) {
            return tabs[index]
        }
        return nil
    }

    private func select(_ index: Int) {
        let tabs = model.tabs.tabs
        guard tabs.indices.contains(index), dragAxis == nil else { return }
        // The deck zooms into the card where it lies; the cards beside it slide away with the
        // zoom. Gliding the card to the middle first would leave it short of the page when the
        // deck fades out, and the page would show double for a moment.
        isClosingInPlace = true
        model.closeOverview(selecting: tabs[index], zoom: layout.zoom(onto: CGFloat(index) - focus))
    }

    // MARK: Flicking a card away

    /// Past a third of the card or with a quick flick, the card leaves at the finger's own
    /// speed. Released early, it settles back.
    private func endLift(speed: Double) {
        guard let id = liftedTab, let tab = model.tabs.tabs.first(where: { $0.id == id }) else {
            liftedTab = nil
            lift = 0
            return
        }
        if lift < -layout.cardSize.height * 0.3 || speed > 900 {
            // Far enough that the card and its name are both off the top of the screen.
            let offscreen = -(layout.cardTop + layout.cardSize.height + 40)
            ZenHaptics.soft()
            zenAnimate(ZenMotion.fling(distance: Double(max(lift - offscreen, 1)), speed: speed)) {
                lift = offscreen
            } completion: {
                close(tab)
            }
        } else {
            zenAnimate(ZenMotion.gesture) {
                lift = 0
            } completion: {
                if liftedTab == id, dragAxis == nil { liftedTab = nil }
            }
        }
    }

    private func close(_ tab: BrowserTab) {
        guard let index = model.tabs.tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        zenAnimate(ZenMotion.closeGap) {
            model.tabs.close(tab)
            // Closing a card to the left renumbers the ones after it; keep looking at the same card.
            if CGFloat(index) < focus.rounded() { focus -= 1 }
            focus = min(max(focus.rounded(), 0), CGFloat(max(model.tabs.tabs.count - 1, 0)))
        }
        liftedTab = nil
        lift = 0
    }
}

/// One tab in the deck: its icon and name above a small picture of the page.
private struct DeckCard: View {
    @Environment(AppModel.self) private var model
    let tab: BrowserTab
    let layout: TabDeckLayout
    /// Places from the card in focus: negative to the left, positive to the right.
    let distance: CGFloat
    let lift: CGFloat
    /// Where on screen the card starts while the deck opens, when it does not simply ride the
    /// deck's zoom.
    let entrance: CGRect?
    let onSelect: () -> Void
    let onClose: () -> Void

    var body: some View {
        let size = layout.cardSize
        let header = TabDeckLayout.headerHeight
        // Far to the right is off screen, and far to the left is hidden under later cards.
        let isInPlay = distance > -4.5 && distance < 2.5

        VStack(alignment: .leading, spacing: 0) {
            title
                .frame(height: header)
            face
        }
        .frame(width: size.width, alignment: .leading)
        // Scaled around the middle of the picture, not of the picture plus its name.
        .scaleEffect(layout.scale(distance), anchor: UnitPoint(x: 0.5, y: (header + size.height / 2) / (header + size.height)))
        .opacity(isInPlay ? 1 - min(0.5, Double(max(0, -lift)) / Double(size.height)) : 0)
        .offset(x: layout.cardLeft(distance), y: layout.cardTop - header + lift)
        .modifier(
            GrowOut(
                progress: entrance != nil && model.overviewTarget == nil ? model.overviewProgress : 1,
                from: entrance ?? .zero,
                to: layout.frame(of: distance),
                zoomedScale: model.overviewZoom,
                anchor: CGPoint(x: model.overviewAnchor.x * layout.screen.width, y: model.overviewAnchor.y * layout.screen.height)
            )
        )
        .onTapGesture(perform: onSelect)
        .contextMenu {
            if let url = tab.url {
                Button("Copy Link", systemImage: "link") { UIPasteboard.general.url = url }
            }
            Button(tab.isPinned ? "Unpin Tab" : "Pin Tab", systemImage: tab.isPinned ? "pin.slash" : "pin") {
                model.tabs.setPinned(!tab.isPinned, for: tab)
            }
            Button("Close Tab", systemImage: "xmark", role: .destructive, action: onClose)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.isPrivate ? "\(tab.displayTitle), private" : tab.displayTitle)
        .accessibilityHint("Opens this tab")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, onSelect)
        .accessibilityAction(named: "Close tab", onClose)
        .accessibilityHidden(!isInPlay)
        .task(id: abs(distance) < 3) {
            if abs(distance) < 3, tab.snapshot == nil, !tab.isPrivate {
                tab.snapshot = await model.tabs.loadSnapshot(for: tab.id)
            }
        }
    }

    private var title: some View {
        HStack(spacing: 6) {
            if tab.isPrivate {
                Image(systemName: "eyes")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ZenColor.textPrimary)
                    .frame(width: 18, height: 18)
            } else {
                Favicon(url: tab.url, size: 18)
            }
            HStack(spacing: 4) {
                if tab.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ZenColor.textSecondary)
                }
                Text(tab.displayTitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ZenColor.textPrimary)
                    .lineLimit(1)
            }
            // Only the card in focus is named; its neighbours show their icon alone.
            .opacity(1 - min(1, Double(abs(distance)) * 1.8))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.bottom, 4)
        // During the zoom the names pass behind the clock. They are gone before they get there.
        .modifier(FadeWindow(progress: model.overviewProgress, window: 0.6...1))
    }

    /// The page as it looks full screen: its colour behind the status bar, then the page.
    private var face: some View {
        let size = layout.cardSize
        let statusStrip = layout.insets.top * TabDeckLayout.cardScale
        let shape = RoundedRectangle(cornerRadius: ZenMetric.cardRadius, style: .continuous)

        return ZStack(alignment: .top) {
            tab.isPrivate ? ZenColor.logoInk : (tab.topColor ?? ZenColor.surfaceRaised)
            if let replica = tab.replica {
                // The page exactly as it was on screen a moment ago.
                ReplicaView(replica: replica, scale: TabDeckLayout.cardScale)
                    .frame(width: size.width, height: size.height - statusStrip, alignment: .topLeading)
                    .padding(.top, statusStrip)
            } else if let image = tab.snapshot {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height - statusStrip, alignment: .top)
                    .clipped()
                    .padding(.top, statusStrip)
            } else {
                VStack(spacing: 10) {
                    if tab.isPrivate {
                        Image(systemName: "eyes")
                            .font(.system(size: 34, weight: .semibold))
                            .foregroundStyle(ZenColor.logoPaper)
                    } else {
                        Favicon(url: tab.url, size: 44)
                    }
                    Text(tab.displayHost)
                        .font(.system(size: 13))
                        .foregroundStyle(tab.isPrivate ? ZenColor.logoPaper.opacity(0.7) : ZenColor.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Cards further back sit in the shade of the ones over them.
            Color.black.opacity(Double(min(max(-distance, 0), 2)) * 0.07)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .contentShape(shape)
        // No outline, as in Arc Search: a card's edge is its own picture against the deck, and
        // one soft shadow lifts it off the card beneath.
        .shadow(color: .black.opacity(0.18), radius: 16, x: -6, y: 6)
    }
}

/// Shows a system replica of the page (`snapshotView`), shrunk to the card from its top left.
private struct ReplicaView: UIViewRepresentable {
    let replica: UIView
    let scale: CGFloat

    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.isUserInteractionEnabled = false
        host.clipsToBounds = true
        return host
    }

    func updateUIView(_ host: UIView, context: Context) {
        guard replica.superview !== host else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        let size = replica.bounds.size
        replica.transform = CGAffineTransform(scaleX: scale, y: scale)
        replica.center = CGPoint(x: size.width * scale / 2, y: size.height * scale / 2)
        host.addSubview(replica)
    }
}

/// A nudge towards signing in, pointing at the Spaces button, in the place Arc Search uses for
/// its own. It stays until it is acted on or closed, and then never returns.
struct SyncPrompt: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            ZenMark()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Your Spaces, anywhere.")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(ZenColor.textPrimary)
                Text("Sync with Zen Desktop")
                    .font(.system(size: 14))
                    .foregroundStyle(ZenColor.textSecondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.leading, 14)
        // Room for the close button, which sits over this edge with a full-size touch area.
        .padding(.trailing, 44)
        .overlay(alignment: .trailing) {
            Button {
                zenAnimate(ZenMotion.exit(ZenMotion.Duration.popoverExit)) {
                    model.settings.hasDismissedSyncPrompt = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ZenColor.textSecondary)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(ZenColor.fillStrong))
                    .hitTarget()
            }
            .buttonStyle(.pressable)
            .accessibilityLabel("Dismiss")
            .padding(.trailing, 4)
        }
        .frame(height: 54)
        .background {
            SpeechBubble(tailX: 26)
                .fill(ZenColor.surfaceRaised.opacity(0.92))
                .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        }
        .contentShape(Rectangle())
        .onTapGesture { model.sheet = .spaces }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens Spaces to sign in")
    }
}

/// A rounded rectangle with a small tail on its bottom edge.
private struct SpeechBubble: Shape {
    /// Where the tail's point sits, from the leading edge.
    let tailX: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: 16, style: .continuous)
        path.move(to: CGPoint(x: tailX - 8, y: rect.maxY - 0.5))
        path.addLine(to: CGPoint(x: tailX, y: rect.maxY + 8))
        path.addLine(to: CGPoint(x: tailX + 8, y: rect.maxY - 0.5))
        path.closeSubpath()
        return path
    }
}

/// Moves a card along its own path while the deck zooms around it: from `from` on screen to its
/// place in the deck, cancelling the zoom it sits inside. Identity at progress 1.
private struct GrowOut: GeometryEffect {
    var progress: Double
    let from: CGRect
    let to: CGRect
    let zoomedScale: CGFloat
    let anchor: CGPoint

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard progress < 1, from != .zero else { return ProjectionTransform() }
        let t = CGFloat(max(0, progress))
        let zoom = ZoomThrough.scale(at: progress, zoomedScale: zoomedScale)
        // Where the card should appear on screen now.
        let width = from.width + (to.width - from.width) * t
        let center = CGPoint(x: from.midX + (to.midX - from.midX) * t, y: from.midY + (to.midY - from.midY) * t)
        // The same, in the deck's coordinates before its zoom.
        let k = width / (to.width * zoom)
        let target = CGPoint(x: anchor.x + (center.x - anchor.x) / zoom, y: anchor.y + (center.y - anchor.y) / zoom)
        let transform = CGAffineTransform(
            a: k, b: 0, c: 0, d: k,
            tx: target.x - k * to.midX,
            ty: target.y - k * to.midY
        )
        return ProjectionTransform(transform)
    }
}
