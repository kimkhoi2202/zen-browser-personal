import SwiftUI
import ZenDesign

/// The only chrome on the page, laid out as in Arc Search: open tabs on the left, a new-tab
/// pill in the middle, the page menu on the right, on a strip of frosted glass that takes its
/// colour from the page behind it. Load progress runs along the strip's top edge.
///
/// In the tab deck the glass falls away and the controls float over the Space's colours, with
/// Spaces and Settings in the outer positions. The pill never moves, so there is always one
/// fixed place to start something new.
struct BottomBar: View {
    @Environment(AppModel.self) private var model
    let bottomInset: CGFloat

    nonisolated static func height(bottomInset: CGFloat) -> CGFloat {
        // 44 pt below the control line on a phone with a home indicator, as Arc Search has it.
        ZenMetric.barControlLine + max(bottomInset + 10, 28)
    }

    var body: some View {
        let inDeck = model.showsDeckControls
        // The glass belongs to the page: it thins out as the page shrinks into its card.
        let glass = 1 - min(1, model.overviewProgress * 2.5)
        // The page menu grows out of the bar: its controls ride up with the menu's address
        // capsule and fade into it.
        let rise = model.isMenuOpen ? -model.menuRise : 0

        ZStack {
            HStack {
                ViewSwap(showsAlternate: inDeck) {
                    TabStackButton(tabs: model.tabs.recentTabs, count: model.tabs.tabs.count) {
                        model.openOverview()
                    }
                } alternate: {
                    Button {
                        model.sheet = .spaces
                    } label: {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .buttonStyle(FloatingButtonStyle(RoundedRectangle(cornerRadius: 11, style: .continuous), width: 36, height: 36))
                    .accessibilityLabel("Spaces")
                }
                Spacer()
                ViewSwap(showsAlternate: inDeck) {
                    Button {
                        model.toggleMenu()
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .buttonStyle(FloatingButtonStyle(Circle(), width: 34, height: 34))
                    .accessibilityLabel("Page menu")
                } alternate: {
                    Button {
                        model.sheet = .settings
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .buttonStyle(FloatingButtonStyle(Circle(), width: 36, height: 36))
                    .accessibilityLabel("Settings")
                }
            }
            .padding(.leading, 22)
            .padding(.trailing, 19)

            Button {
                model.presentSearch(.newTab)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 19, weight: .semibold))
            }
            .buttonStyle(FloatingButtonStyle(Capsule(), width: 76, height: 40))
            .accessibilityLabel("New tab")
        }
        .foregroundStyle(ZenColor.textPrimary)
        .frame(height: ZenMetric.barControlLine * 2)
        .offset(y: rise)
        // The fade on its own clock; the rise keeps the menu's spring.
        .animation(model.isMenuOpen ? ZenMotion.exit(0.12) : ZenMotion.enter(0.2).delay(0.08)) {
            $0.opacity(model.isMenuOpen ? 0 : 1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height(bottomInset: bottomInset), alignment: .top)
        .background {
            BarGlass(tab: model.tabs.active)
                .opacity(glass)
        }
        // Over a page, the glass takes the page's light or dark; in the deck, the phone's.
        .pageColorScheme(inDeck ? nil : model.pageColorScheme)
    }
}

extension View {
    /// Light or dark as given, or as the rest of the app when nil.
    @ViewBuilder
    func pageColorScheme(_ scheme: ColorScheme?) -> some View {
        modifier(PageColorScheme(scheme: scheme))
    }
}

private struct PageColorScheme: ViewModifier {
    let scheme: ColorScheme?
    @Environment(\.colorScheme) private var system

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, scheme ?? system)
    }
}

/// A bar control: a grey shape of the given size, which is the part that reacts, inside a hit
/// area that is never smaller than 44 pt.
private struct FloatingButtonStyle<S: InsettableShape>: ButtonStyle {
    let shape: S
    let width: CGFloat
    let height: CGFloat

    init(_ shape: S, width: CGFloat, height: CGFloat) {
        self.shape = shape
        self.width = width
        self.height = height
    }

    func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, style: self)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let style: FloatingButtonStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .frame(width: style.width, height: style.height)
                .background { GlassControl(style.shape, isPressed: configuration.isPressed, rim: true) }
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .animation(reduceMotion ? nil : ZenMotion.press, value: configuration.isPressed)
                .hitTarget()
        }
    }
}

/// Frosted glass with the page's load progress drawn along its top edge. No hairline: Arc's
/// bar meets the page with nothing between them.
private struct BarGlass: View {
    let tab: BrowserTab?

    var body: some View {
        Rectangle()
            .fill(.regularMaterial)
            .overlay(alignment: .top) {
                if let tab { LoadProgressLine(tab: tab) }
            }
    }
}

/// Load progress as a thin blue line, as in Arc Search. It only ever grows: a new load restarts
/// from the left edge instead of rewinding across the screen.
private struct LoadProgressLine: View {
    let tab: BrowserTab
    @State private var shown: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Rectangle()
            .fill(ZenColor.progress)
            .frame(height: 2)
            .scaleEffect(x: max(shown, 0.04), y: 1, anchor: .leading)
            .opacity(tab.isLoading ? 1 : 0)
            // Appears at once; lingers a beat at full width before fading, so a fast load
            // still reads as "finished" rather than a flicker.
            .animation(tab.isLoading || reduceMotion ? nil : ZenMotion.exit(0.28).delay(0.12), value: tab.isLoading)
            .onChange(of: tab.progress, initial: true) { _, progress in
                if progress < shown {
                    shown = progress
                } else {
                    zenAnimate(ZenMotion.state) { shown = progress }
                }
            }
            .onChange(of: tab.id) { shown = tab.progress }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Two small tilted pictures of the pages last looked at, the current one in front. Geometry
/// taken from Arc Search's button: near-square cards about 29 × 31 pt, the back one turned
/// 19° left and the front one 7° right, the front sitting up and to the right of the back.
private struct TabStackButton: View {
    let tabs: [BrowserTab]
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if tabs.count >= 2 {
                    MiniCard(tab: tabs[tabs.count - 2])
                        .rotationEffect(.degrees(-19))
                        .offset(x: -6, y: 4.5)
                    MiniCard(tab: tabs[tabs.count - 1])
                        .rotationEffect(.degrees(7))
                        .offset(x: 7, y: -4.5)
                } else {
                    MiniCard(tab: tabs.last)
                        .rotationEffect(.degrees(7))
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Tabs")
        .accessibilityValue(count == 1 ? "1 tab open" : "\(count) tabs open")
    }
}

private struct MiniCard: View {
    let tab: BrowserTab?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)

        shape
            .fill(tab?.topColor ?? ZenColor.surfaceRaised)
            .overlay {
                if let image = tab?.snapshot {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else if tab?.isPrivate == true {
                    ZenColor.logoInk
                }
            }
            .frame(width: 28, height: 31)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.16), radius: 2.5, y: 1)
    }
}
