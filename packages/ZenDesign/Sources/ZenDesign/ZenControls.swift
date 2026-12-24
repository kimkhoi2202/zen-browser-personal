import SwiftUI
import UIKit

/// Sizes measured from Arc Search on an iPhone 15 Pro (393 pt wide), which this app follows.
public enum ZenMetric {
    /// Smallest area a finger can reliably hit. Visuals may be smaller; hit areas may not.
    public static let hitTarget: CGFloat = 44
    /// Space between a sheet's edge and what it holds.
    public static let gutter: CGFloat = 16

    /// The bar's controls sit on a line this far below its top edge.
    public static let barControlLine: CGFloat = 32
    /// From that line down to the bottom of the screen on a phone with a home indicator.
    public static let barBelowLine: CGFloat = 44

    /// Top corners of a sheet that rises from the bottom edge.
    public static let sheetRadius: CGFloat = 38
    /// The address capsule, the search field, and single rows.
    public static let capsuleHeight: CGFloat = 47
    public static let tileRadius: CGFloat = 21
    public static let tileGap: CGFloat = 17
    public static let rowRadius: CGFloat = 14
    /// A row inside a group of rows.
    public static let groupedRowHeight: CGFloat = 43

    /// A card in the tab deck.
    public static let cardRadius: CGFloat = 20
}

/// The frosted sheet that rises from the bottom edge, flush with the screen's sides: the page
/// menu and the search sheet.
///
/// Plain system material, as in Arc Search: it takes its colour from the page behind it and
/// adds none of its own. No outline: Arc's sheets end where the glass ends.
public struct SheetGlass: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        UnevenRoundedRectangle(
            topLeadingRadius: ZenMetric.sheetRadius,
            topTrailingRadius: ZenMetric.sheetRadius,
            style: .continuous
        )
        .fill(.regularMaterial)
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.4 : 0.16), radius: 28, y: -6)
        .accessibilityHidden(true)
    }
}

/// The grey a control wears on glass. Flat, as Arc draws its tiles, rows and fields; only the
/// bar's floating buttons keep a hairline rim (`rim`), as Arc's do.
public struct GlassControl<S: InsettableShape>: View {
    let shape: S
    var isPressed = false
    var rim = false

    public init(_ shape: S, isPressed: Bool = false, rim: Bool = false) {
        self.shape = shape
        self.isPressed = isPressed
        self.rim = rim
    }

    public var body: some View {
        shape
            .fill(isPressed ? ZenColor.fillStrong : ZenColor.fill)
            .overlay {
                if rim { shape.strokeBorder(ZenColor.border, lineWidth: 0.5) }
            }
    }
}

/// Tactile press feedback: a 4% dip that glides back if the finger lifts mid-press.
///
/// Under Reduce Motion the control dims instead of moving, so pressing still answers.
public struct PressableButtonStyle: ButtonStyle {
    let scale: CGFloat

    public init(scale: CGFloat = 0.96) {
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration, scale: scale)
    }

    private struct PressableBody: View {
        let configuration: ButtonStyleConfiguration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
                .opacity(configuration.isPressed && reduceMotion ? 0.6 : 1)
                .animation(reduceMotion ? nil : ZenMotion.press, value: configuration.isPressed)
        }
    }
}

public extension ButtonStyle where Self == PressableButtonStyle {
    static var pressable: PressableButtonStyle { PressableButtonStyle() }
    static func pressable(scale: CGFloat) -> PressableButtonStyle { PressableButtonStyle(scale: scale) }
}

/// For rows tapped many times a minute (suggestions, list items): a highlight, no movement.
public struct RowButtonStyle: ButtonStyle {
    let cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = ZenMetric.rowRadius) {
        self.cornerRadius = cornerRadius
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(configuration.isPressed ? ZenColor.fill : .clear)
            )
    }
}

/// A control that is itself a grey shape on glass: it darkens under the finger and dips 4%.
public struct GlassButtonStyle<S: InsettableShape>: ButtonStyle {
    let shape: S
    let scale: CGFloat

    public init(_ shape: S, scale: CGFloat = 0.96) {
        self.shape = shape
        self.scale = scale
    }

    public func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, shape: shape, scale: scale)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let shape: S
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .background { GlassControl(shape, isPressed: configuration.isPressed) }
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
                .opacity(isEnabled ? 1 : 0.45)
                .animation(reduceMotion ? nil : ZenMotion.press, value: configuration.isPressed)
        }
    }
}

/// The one filled button on a screen: a capsule in Zen's ink.
public struct PrimaryButtonStyle: ButtonStyle {
    let fillsWidth: Bool

    public init(fillsWidth: Bool = false) {
        self.fillsWidth = fillsWidth
    }

    public func makeBody(configuration: Configuration) -> some View {
        StyledLabel(configuration: configuration, fillsWidth: fillsWidth)
    }

    private struct StyledLabel: View {
        let configuration: ButtonStyleConfiguration
        let fillsWidth: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ZenColor.onButton)
                .padding(.horizontal, 24)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: 50)
                .background(Capsule().fill(ZenColor.button))
                .contentShape(Capsule())
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
                .opacity(isEnabled ? (configuration.isPressed && reduceMotion ? 0.7 : 1) : 0.45)
                .animation(reduceMotion ? nil : ZenMotion.press, value: configuration.isPressed)
        }
    }
}

public extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
    /// The same button stretched across its container.
    static var primaryWide: PrimaryButtonStyle { PrimaryButtonStyle(fillsWidth: true) }
}

/// Two icons that trade places when state changes (copy → check). Both stay mounted so the
/// swap animates in either direction: a deep shrink, a fade and a breath of blur.
public struct IconSwap: View {
    let resting: String
    let alternate: String
    let showsAlternate: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ resting: String, alternate: String, showsAlternate: Bool) {
        self.resting = resting
        self.alternate = alternate
        self.showsAlternate = showsAlternate
    }

    public var body: some View {
        ZStack {
            layer(resting, visible: !showsAlternate)
            layer(alternate, visible: showsAlternate)
        }
        .animation(reduceMotion ? nil : ZenMotion.iconSwap, value: showsAlternate)
    }

    private func layer(_ name: String, visible: Bool) -> some View {
        Image(systemName: name)
            .scaleEffect(visible || reduceMotion ? 1 : 0.3)
            .opacity(visible ? 1 : 0)
            .blur(radius: visible || reduceMotion ? 0 : 3)
    }
}

/// Two controls that trade places in the same spot. Both stay mounted, so the swap reverses
/// cleanly if state flips back mid-flight; only the visible one can be touched or read aloud.
public struct ViewSwap<Resting: View, Alternate: View>: View {
    let showsAlternate: Bool
    let hiddenScale: CGFloat
    let resting: Resting
    let alternate: Alternate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        showsAlternate: Bool,
        hiddenScale: CGFloat = 0.8,
        @ViewBuilder resting: () -> Resting,
        @ViewBuilder alternate: () -> Alternate
    ) {
        self.showsAlternate = showsAlternate
        self.hiddenScale = hiddenScale
        self.resting = resting()
        self.alternate = alternate()
    }

    public var body: some View {
        ZStack {
            layer(resting, visible: !showsAlternate)
            layer(alternate, visible: showsAlternate)
        }
        .animation(reduceMotion ? nil : ZenMotion.iconSwap, value: showsAlternate)
    }

    private func layer(_ view: some View, visible: Bool) -> some View {
        view
            .scaleEffect(visible || reduceMotion ? 1 : hiddenScale)
            .opacity(visible ? 1 : 0)
            .blur(radius: visible || reduceMotion ? 0 : 3)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}

@MainActor
public enum ZenHaptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let softGenerator = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    /// A control opened something.
    public static func tap() { light.impactOccurred(intensity: 0.7) }
    /// Something settled into place.
    public static func soft() { softGenerator.impactOccurred(intensity: 0.8) }
    public static func select() { selection.selectionChanged() }
    public static func success() { notification.notificationOccurred(.success) }
}

public extension View {
    /// Gives a small control a full-size hit area without changing how it looks.
    func hitTarget(_ size: CGFloat = ZenMetric.hitTarget) -> some View {
        frame(minWidth: size, minHeight: size).contentShape(Rectangle())
    }

    /// Three stacked shadows read as an object lit from above; one big shadow reads as pasted on.
    func layeredShadow() -> some View {
        self
            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.07), radius: 8, y: 4)
            .shadow(color: .black.opacity(0.09), radius: 24, y: 14)
    }
}

