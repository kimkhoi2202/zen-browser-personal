import SwiftUI
import UIKit

/// Zen's palette as semantic tokens. Screens name a role, never a hex value.
///
/// The values come from Zen desktop's source, not from taste:
/// - the neutrals are the window colours Zen paints when a Space has no theme (`#e9e9e9`,
///   `#131313`) and its dialog background (`#fafafa`, `#1c1c1c`);
/// - text is Zen's branding pair, `--zen-branding-dark` on `--zen-branding-paper`;
/// - there is no brand accent. Following Arc Search, controls are drawn in plain ink rather than
///   the Space's colour; the Space's colours stay in its own backdrop.
public enum ZenColor {
    /// Behind everything: the page gutter, the tab deck.
    public static let canvas = Color(light: 0xE9E9E9, dark: 0x131313)
    /// Opaque panels: the reader, error pages, sign-in.
    public static let surface = Color(light: 0xFAFAFA, dark: 0x1C1C1C)
    /// Cards resting on a surface. Stays the lightest layer in dark mode.
    public static let surfaceRaised = Color(light: 0xFFFFFF, dark: 0x262626)

    public static let textPrimary = Color(light: 0x101010, dark: 0xE2E2E2)
    public static let textSecondary = Color(light: 0x101010, dark: 0xE2E2E2, lightAlpha: 0.6, darkAlpha: 0.64)
    public static let textTertiary = Color(light: 0x101010, dark: 0xE2E2E2, lightAlpha: 0.38, darkAlpha: 0.42)

    /// The grey that controls wear on frosted glass: capsules, tiles, rows, the bar's buttons.
    public static let fill = Color(light: 0x767680, dark: 0x8E8E98, lightAlpha: 0.16, darkAlpha: 0.24)
    /// The same control while pressed, or a control that must stand out from its neighbours.
    public static let fillStrong = Color(light: 0x767680, dark: 0x8E8E98, lightAlpha: 0.26, darkAlpha: 0.36)

    /// The edge of a glass control. Translucent in both modes: on glass a solid line looks cut out.
    public static let border = Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.09)
    /// Lines between rows of one group.
    public static let separator = Color(light: 0x3C3C43, dark: 0x9A9AA5, lightAlpha: 0.16, darkAlpha: 0.22)

    /// What interactive things are tinted with. Arc Search uses no brand colour on its
    /// controls: "Done", checkmarks and links are plain ink, so this is the text colour.
    public static let accent = textPrimary
    /// Switches that are on. Arc keeps the system's green for these, the one colour in its
    /// settings besides the row tiles.
    public static let toggleOn = Color(uiColor: .systemGreen)
    /// The line that runs along the bar while a page loads, blue as in Arc Search.
    public static let progress = Color(uiColor: .systemBlue)

    /// A sheet that covers the screen (Settings): plain, opaque grey as in Arc Search, with
    /// nothing of the Space showing through. Measured from Arc's sheet: `#2A2A2B` in dark mode.
    public static let sheetBackground = Color(light: 0xF2F2F7, dark: 0x2A2A2B)
    /// Grouped rows and capsules on that sheet. `#444444` in Arc's dark mode.
    public static let sheetGroup = Color(light: 0xFFFFFF, dark: 0x444444)
    /// What is left of the screen behind a sheet: Arc darkens it to 60%.
    public static let sheetScrim = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.4, darkAlpha: 0.4)

    /// The one filled button on a screen: Zen's ink on paper, so it reads the same whatever
    /// colours the Space has.
    public static let button = textPrimary
    public static let onButton = Color(light: 0xFAFAFA, dark: 0x131313)

    public static let scrim = Color(light: 0x000000, dark: 0x000000, lightAlpha: 0.2, darkAlpha: 0.42)
    public static let danger = Color(light: 0xD93A30, dark: 0xFF6B60)

    /// The two colours of Zen's logo: its rings and the square behind them.
    public static let logoPaper = Color(hex: 0xF2F0E3)
    public static let logoInk = Color(hex: 0x202020)
}


public extension Color {
    init(light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(hex: dark, alpha: darkAlpha)
                : UIColor(hex: light, alpha: lightAlpha)
        })
    }

    init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(uiColor: UIColor(hex: hex, alpha: alpha))
    }
}

public extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}
