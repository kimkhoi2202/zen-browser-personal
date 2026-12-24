import SwiftUI
import UIKit

/// Every animation in the app comes from here, so timing is a decision made once.
///
/// The rules these tokens encode:
/// - Things entering or leaving use a fast-start curve; leaving is quicker and quieter.
/// - Things already on screen that move use an ease-in-out curve.
/// - Anything that follows a finger or can be reversed mid-flight uses a spring, because a
///   spring keeps its velocity when interrupted.
/// - Product UI stays under 300ms. Springs have no bounce unless the moment is playful.
/// - Typing and other high-frequency actions do not animate at all.
public enum ZenMotion {
    public enum Duration {
        public static let press = 0.15
        public static let state = 0.15
        public static let popover = 0.22
        public static let popoverExit = 0.16
        public static let sheet = 0.28
        public static let sheetExit = 0.2
        public static let reflow = 0.28
    }

    /// For elements arriving because the user asked: an instant response that settles softly.
    public static func enter(_ duration: Double) -> Animation {
        .timingCurve(0.32, 0.72, 0, 1, duration: duration)
    }

    /// The departing half of a pair. Accelerates away instead of lingering.
    public static func exit(_ duration: Double) -> Animation {
        .timingCurve(0.42, 0, 1, 1, duration: duration)
    }

    /// For elements that stay on screen and change place or size.
    public static func move(_ duration: Double = Duration.reflow) -> Animation {
        .timingCurve(0.645, 0.045, 0.355, 1, duration: duration)
    }

    public static let press: Animation = .timingCurve(0.215, 0.61, 0.355, 1, duration: Duration.press)
    public static let state: Animation = .timingCurve(0.215, 0.61, 0.355, 1, duration: Duration.state)

    // The springs below were measured from a 60 fps screen recording of Arc Search on an
    // iPhone 15 Pro Max: each moving edge was tracked frame by frame and fitted to SwiftUI's
    // spring. Arc uses critically damped springs (no bounce) everywhere.

    /// A sheet let go of before it was dragged far enough: back in place in about a quarter
    /// of a second, the way Arc's page menu snaps back from an over-pull.
    public static let gesture: Animation = .spring(duration: 0.3, bounce: 0)
    /// The page shrinking into its card, and back. Arc: about 0.27 s both ways.
    public static let overviewOpen: Animation = .spring(duration: 0.28, bounce: 0)
    public static let overviewClose: Animation = .spring(duration: 0.27, bounce: 0)
    /// The deck gliding a card into focus while it zooms in: quicker than the zoom, so the
    /// card is in place before the deck fades into the page.
    public static let deckGlide: Animation = .spring(duration: 0.2, bounce: 0)
    /// Chrome that hides while reading and returns on scroll-up; reversible at any moment.
    public static let chrome: Animation = .spring(duration: 0.34, bounce: 0)
    public static let iconSwap: Animation = .spring(duration: 0.35, bounce: 0)
    /// A sheet rising from the bottom edge, and dropping away. It can be dragged, so a spring:
    /// let go mid-drag and it carries on from the finger's speed. Arc's Settings sheet fits
    /// `spring(duration: 0.34, bounce: 0)` to within a fraction of a point; leaving, it is out
    /// of sight in about 0.23 s.
    public static let sheetOpen: Animation = .spring(duration: 0.34, bounce: 0)
    public static let sheetClose: Animation = .spring(duration: 0.3, bounce: 0)

    /// Closing a sheet the finger has flicked: the same spring, starting at the finger's speed.
    /// - Parameter velocity: finger speed divided by the distance left to travel.
    public static func sheetFling(velocity: Double) -> Animation {
        .interpolatingSpring(duration: 0.3, bounce: 0, initialVelocity: velocity)
    }
    /// A sheet that sits on the keyboard. The keyboard carries it most of the way, so its own
    /// short rise is over quickly: it is seated on the keys before they have gone far, and the
    /// two then arrive as one surface.
    public static let ontoKeyboard: Animation = .timingCurve(0.32, 0.72, 0, 1, duration: 0.2)
    /// Leaving with the keyboard: it stays seated while the keys start down, then sinks behind them.
    public static let withKeyboard: Animation = .timingCurve(0.55, 0, 0.9, 0.6, duration: 0.3)
    /// Rows unfolding inside a sheet that is already open.
    public static let unfold: Animation = .spring(duration: 0.34, bounce: 0)
    /// The tab deck gliding to rest on a card after a swipe.
    public static let deckSettle: Animation = .spring(duration: 0.42, bounce: 0)
    /// Neighbours closing the gap a thrown or closed card leaves. A spring because it answers a
    /// gesture: it starts moving at once instead of easing in while the gap sits there.
    public static let closeGap: Animation = .spring(duration: 0.36, bounce: 0)

    /// Carries a flick's speed into the animation that finishes it.
    /// - Parameter velocity: finger speed divided by the distance left to travel.
    public static func fling(velocity: Double) -> Animation {
        .interpolatingSpring(duration: 0.4, bounce: 0, initialVelocity: velocity)
    }

    /// For something thrown off the screen: it keeps the finger's speed the whole way out, and
    /// is over the moment it is out of sight, so whatever fills the gap can start at once.
    /// A slow release still leaves briskly.
    /// - Parameters:
    ///   - distance: points left to travel.
    ///   - speed: finger speed in points per second.
    public static func fling(distance: Double, speed: Double) -> Animation {
        .linear(duration: min(max(distance / max(speed, 1800), 0.1), 0.24))
    }
}

/// Runs a state change with `animation`, or instantly when the person has asked the system to
/// reduce motion. Every animated state change in the app goes through here.
@MainActor
public func zenAnimate(_ animation: Animation, _ body: () -> Void) {
    if UIAccessibility.isReduceMotionEnabled {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
    } else {
        withAnimation(animation, body)
    }
}

@MainActor
public func zenAnimate(_ animation: Animation, _ body: () -> Void, completion: @escaping () -> Void) {
    if UIAccessibility.isReduceMotionEnabled {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, body)
        completion()
    } else {
        withAnimation(animation, body, completion: completion)
    }
}

public extension View {
    /// `.animation(_:value:)` that stays still under Reduce Motion.
    func zenAnimation<Value: Equatable>(_ animation: Animation, value: Value) -> some View {
        modifier(MotionAwareAnimation(animation: animation, value: value))
    }
}

private struct MotionAwareAnimation<Value: Equatable>: ViewModifier {
    let animation: Animation
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

public extension AnyTransition {
    /// `transition`, or none at all under Reduce Motion.
    @MainActor
    static func zen(_ transition: AnyTransition) -> AnyTransition {
        UIAccessibility.isReduceMotionEnabled ? .identity : transition
    }
}

/// Scales a whole layer between "zoomed into one of its parts" and "resting".
///
/// The tab overview uses it so the page appears to shrink into its card: at `progress` 0 the
/// layer is enlarged around `anchor` until the card covers the screen, and it is invisible; by 1
/// it rests at its own size.
///
/// The layer appears whole the instant progress leaves 0, with the card held exactly over the
/// page for the first sliver, and the zoom takes the rest. The card shows a replica of the page
/// as it is on screen, so the switch from page to card cannot be seen, and no fade is needed:
/// fading the whole deck as one picture would cost an offscreen pass on every frame.
nonisolated public struct ZoomThrough: ViewModifier, Animatable {
    /// The share of progress spent holding still before anything moves.
    private static let fade = 0.02

    public var progress: Double
    let zoomedScale: CGFloat
    let anchor: UnitPoint

    public init(progress: Double, zoomedScale: CGFloat, anchor: UnitPoint) {
        self.progress = progress
        self.zoomedScale = zoomedScale
        self.anchor = anchor
    }

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    /// How much the layer is enlarged at `progress`, for anything inside it that has to cancel
    /// the zoom out and move on its own path.
    public static func scale(at progress: Double, zoomedScale: CGFloat) -> CGFloat {
        let zoom = max(0, (progress - fade) / (1 - fade))
        return zoomedScale + (1 - zoomedScale) * zoom
    }

    @MainActor
    public func body(content: Content) -> some View {
        content
            .scaleEffect(Self.scale(at: progress, zoomedScale: zoomedScale), anchor: anchor)
            .opacity(progress > 0.0005 ? 1 : 0)
    }
}

/// Fades content in across one slice of a longer animation's progress, for a part that should
/// arrive late and leave early while everything around it keeps moving.
nonisolated public struct FadeWindow: ViewModifier, Animatable {
    public var progress: Double
    let window: ClosedRange<Double>

    public init(progress: Double, window: ClosedRange<Double>) {
        self.progress = progress
        self.window = window
    }

    public var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    @MainActor
    public func body(content: Content) -> some View {
        let span = max(window.upperBound - window.lowerBound, 0.0001)
        content.opacity(min(1, max(0, (progress - window.lowerBound) / span)))
    }
}
