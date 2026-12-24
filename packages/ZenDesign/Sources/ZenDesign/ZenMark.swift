import SwiftUI

/// The three rings of Zen's logo, with the proportions of the artwork in Zen's own source
/// (`configs/branding/release/logo1024.png` and `about-logo.svg`).
public struct ZenRings: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // Outer and inner edge of each ring, as a share of the outermost radius.
        let edges: [CGFloat] = [1, 0.8205, 0.6667, 0.5385, 0.3846, 0.3077]
        var path = Path()
        for edge in edges {
            let size = radius * edge * 2
            path.addEllipse(in: CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size))
        }
        return path
    }
}

public extension ZenRings {
    /// The rings filled in one colour. Each circle cuts a hole in the one around it.
    func filled(_ color: Color) -> some View {
        fill(color, style: FillStyle(eoFill: true))
    }
}

/// Zen's logo as it appears on its app icon: cream rings on a near-black rounded square.
public struct ZenMark: View {
    public init() {}

    public var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.2237, style: .continuous)
                    .fill(ZenColor.logoInk)
                ZenRings()
                    .filled(ZenColor.logoPaper)
                    // The rings span 780 of the artwork's 1024 points.
                    .frame(width: side * 0.762, height: side * 0.762)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
