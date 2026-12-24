import CoreGraphics

/// How every sheet in the app answers a finger pulling it down: the page menu, the search
/// sheet, Settings and Spaces.
///
/// Arc's sheets feel heavy because a light brush does nothing. The sheet follows the finger
/// exactly, but it only goes away once it has really been pulled: well past a tenth of its
/// height, and either most of the way to half or thrown hard enough to get there. Anything
/// less and it settles back. Pulled the wrong way it gives a little and stops, like a scroll
/// view at its edge.
public enum ZenSheetDrag {
    /// How far a release is assumed to carry on at the finger's speed, in seconds of travel.
    static let carry: CGFloat = 0.2

    /// Where the sheet sits for a finger that has moved `translation` points down (negative is up).
    public static func offset(for translation: CGFloat) -> CGFloat {
        translation >= 0 ? translation : -rubberBand(-translation)
    }

    /// Whether letting go here puts the sheet away.
    /// - Parameters:
    ///   - translation: points the finger moved down since the drag took hold of the sheet.
    ///   - velocity: the finger's speed at release, points per second, down positive.
    ///   - height: the sheet's height.
    public static func shouldDismiss(translation: CGFloat, velocity: CGFloat, height: CGFloat) -> Bool {
        guard translation > 0, height > 0 else { return false }
        // Heading back up when let go means the person changed their mind.
        if velocity < -100 { return false }
        let travelled = translation / height
        let projected = (translation + max(velocity, 0) * carry) / height
        return travelled > 0.4 || (travelled > 0.12 && projected > 0.45)
    }

    /// The finger's speed as a spring's starting velocity: a fraction of the distance left
    /// per second.
    public static func springVelocity(_ velocity: CGFloat, remaining: CGFloat) -> Double {
        Double(max(velocity, 0) / max(remaining, 1))
    }

    /// iOS's own edge resistance: the further past the edge, the less each point of finger moves it.
    static func rubberBand(_ distance: CGFloat, dimension: CGFloat = 300) -> CGFloat {
        let coefficient: CGFloat = 0.55
        return (1 - 1 / (distance * coefficient / dimension + 1)) * dimension
    }
}
