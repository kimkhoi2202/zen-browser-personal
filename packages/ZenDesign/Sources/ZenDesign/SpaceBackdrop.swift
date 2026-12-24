import SwiftUI
import UIKit

/// The colours behind a Space, painted the way Zen desktop paints its window.
///
/// Desktop does not draw a Space's colours at full strength. It lays them over an underlay
/// (white in light mode, near-black in dark mode) at an alpha that follows the Space's
/// intensity slider, and adds grain on top (`ZenGradientGenerator.mjs`).
public struct ZenGradient: Equatable, Sendable {
    /// The Space's colours as stored, primary first.
    public var colors: [Color]
    /// A separate palette for dark mode. Only the built-in default has one.
    public var darkColors: [Color]?
    /// How strongly the colours cover the underlay, 0 to 1.
    public var layerAlpha: Double
    public var grain: Double

    public init(colors: [Color], darkColors: [Color]? = nil, layerAlpha: Double, grain: Double) {
        self.colors = colors
        self.darkColors = darkColors
        self.layerAlpha = layerAlpha
        self.grain = grain
    }

    /// What Zen shows before any Space has a theme: lavender into peach, or indigo into plum
    /// at night (`kBlankWindowColors`, drawn at full intensity).
    public static let blank = ZenGradient(
        colors: [Color(hex: 0xE0E0EE), Color(hex: 0xF8E9E4)],
        darkColors: [Color(hex: 0x09091D), Color(hex: 0x15091C)],
        layerAlpha: layerAlpha(slider: 0.8),
        grain: 10.0 / 16.0
    )

    /// A Space with no colours: Zen's plain window.
    public static let plain = ZenGradient(colors: [], layerAlpha: 0, grain: 0)

    /// Desktop's intensity slider runs from 0.3 to 0.8, and the colour layer's alpha rises with
    /// the square of its position: 0.2 at the bottom, 0.88 at the top.
    public static func layerAlpha(slider: Double) -> Double {
        let position = min(1, max(0, (slider - 0.3) / 0.5))
        return 0.2 + 0.68 * position * position
    }
}

public struct SpaceBackdrop: View {
    let gradient: ZenGradient
    @Environment(\.colorScheme) private var colorScheme

    public init(gradient: ZenGradient) {
        self.gradient = gradient
    }

    public var body: some View {
        let isDark = colorScheme == .dark
        let colors = (isDark ? gradient.darkColors : nil) ?? gradient.colors

        ZStack {
            if colors.isEmpty {
                QuietBackdrop(isDark: isDark)
            } else {
                // Zen's underlays: `kLightUnderlay` and `kDarkUnderlay`.
                isDark ? Color(hex: 0x131313) : Color.white
                wash(colors).opacity(gradient.layerAlpha)
            }
            if gradient.grain > 0 {
                Image(uiImage: Grain.image)
                    .resizable(resizingMode: .tile)
                    .opacity(0.04 + 0.06 * gradient.grain)
                    .blendMode(.overlay)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func wash(_ colors: [Color]) -> some View {
        if colors.count == 1 {
            colors[0]
        } else {
            // Zen's angle is -30deg in CSS terms: the first colour sits low on the right and
            // the last one high on the left. Mixed perceptually, as desktop mixes in Oklab.
            Rectangle().fill(
                .linearGradient(
                    Gradient(colors: colors).colorSpace(.perceptual),
                    startPoint: UnitPoint(x: 0.75, y: 1),
                    endPoint: UnitPoint(x: 0.25, y: 0)
                )
            )
        }
    }
}

/// What a Space with no colours of its own sits on: never one flat colour, as in Arc Search,
/// whose tab switcher rests on a dark wash that drifts from indigo on the left to plum on the
/// right. The night colours are sampled from Arc's switcher on an iPhone 15 Pro Max; by day it
/// is Zen's own blank window, lavender into peach.
private struct QuietBackdrop: View {
    let isDark: Bool

    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0, 0], [0.5, 0], [1, 0],
                [0, 0.45], [0.55, 0.5], [1, 0.4],
                [0, 1], [0.5, 1], [1, 1],
            ],
            colors: (isDark ? Self.night : Self.day).map { Color(hex: $0) },
            colorSpace: .perceptual
        )
    }

    private static let night: [UInt32] = [
        0x1E1929, 0x19192A, 0x221D2B,
        0x1A1B30, 0x1B1A2B, 0x2A212B,
        0x21212E, 0x1F1A2A, 0x241F28,
    ]

    private static let day: [UInt32] = [
        0xE3E2F0, 0xE6E4F1, 0xF1E6EC,
        0xDFE0F0, 0xE8E5F0, 0xF6E8E8,
        0xE6E3F2, 0xEEE7EE, 0xF8E9E4,
    ]
}

@MainActor
private enum Grain {
    /// One small tile of noise, generated once and repeated.
    static let image: UIImage = {
        let side = 128
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        var generator = SystemRandomNumberGenerator()
        for index in 0..<(side * side) {
            let value = UInt8.random(in: 0...255, using: &generator)
            pixels[index * 4] = value
            pixels[index * 4 + 1] = value
            pixels[index * 4 + 2] = value
        }
        let provider = CGDataProvider(data: Data(pixels) as CFData)
        let image = provider.flatMap {
            CGImage(
                width: side,
                height: side,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                provider: $0,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        }
        return image.map { UIImage(cgImage: $0, scale: 2, orientation: .up) } ?? UIImage()
    }()
}
