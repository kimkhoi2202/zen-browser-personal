import SwiftUI
import UIKit
import ZenDesign

/// Settings and Spaces, presented the way Arc Search presents its Settings: a sheet that
/// rises to just under the status bar with no grabber, while everything behind it darkens and
/// stays exactly where it was. The system sheet does none of that: it shows a grabber, shrinks
/// the page behind, and lets go at the lightest flick.
///
/// The layer stays mounted and is moved by state, so a drag or a second request can reverse it
/// mid-flight.
struct SheetLayer: View {
    @Environment(AppModel.self) private var model
    let screen: CGSize
    let insets: EdgeInsets

    /// What the sheet shows. Kept while it slides away after `model.sheet` has gone.
    @State private var shown: AppModel.Sheet?
    @State private var isPresented = false
    @State private var drag: CGFloat = 0

    var body: some View {
        // Arc's sheet stops 2 pt under the status bar (61 pt on a 59 pt inset).
        let top = insets.top + 2
        let height = screen.height - top
        let hidden = height + 24
        // The scrim lightens as the sheet is pulled away, so the page reappears with it.
        let presence = isPresented ? 1 - min(1, max(0, drag) / height) : 0

        ZStack(alignment: .top) {
            ZenColor.sheetScrim
                .opacity(presence)
                .allowsHitTesting(isPresented)
                .onTapGesture { model.sheet = nil }
                .accessibilityHidden(true)

            sheet
                .frame(width: screen.width, height: height)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: ZenMetric.sheetRadius,
                        topTrailingRadius: ZenMetric.sheetRadius,
                        style: .continuous
                    )
                )
                // Laid out where it rests, so what is inside gets the right safe areas (none
                // on top, the home indicator below); only the motion is an offset.
                .padding(.top, top)
                .offset(y: isPresented ? ZenSheetDrag.offset(for: drag) : hidden)
                .gesture(
                    SheetPan(
                        onChange: { drag = $0 },
                        onEnd: { translation, velocity in
                            release(translation: translation, velocity: velocity, height: height)
                        }
                    )
                )
                .allowsHitTesting(isPresented)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(isPresented ? .isModal : [])
                .accessibilityHidden(!isPresented)
                .accessibilityAction(.escape) { model.sheet = nil }
        }
        .frame(width: screen.width, height: screen.height, alignment: .top)
        .onChange(of: model.sheet, initial: true) { _, next in
            present(next)
        }
    }

    @ViewBuilder
    private var sheet: some View {
        switch shown {
        case .spaces:
            SpacesScreen()
        case .settings:
            SettingsScreen(start: .settings)
        case .siteSettings:
            SettingsScreen(start: .site)
        case .downloads:
            SettingsScreen(start: .downloads)
        case nil:
            Color.clear
        }
    }

    private func present(_ next: AppModel.Sheet?) {
        if let next {
            // The content changes while the sheet is still out of sight, so nothing animates
            // but the rise itself.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                shown = next
                if !isPresented { drag = 0 }
            }
            zenAnimate(ZenMotion.sheetOpen) { isPresented = true }
        } else if isPresented {
            zenAnimate(ZenMotion.sheetClose) {
                isPresented = false
            } completion: {
                // Only forget the content if nothing asked for a sheet in the meantime.
                if model.sheet == nil {
                    shown = nil
                    drag = 0
                }
            }
        }
    }

    private func release(translation: CGFloat, velocity: CGFloat, height: CGFloat) {
        if ZenSheetDrag.shouldDismiss(translation: translation, velocity: velocity, height: height) {
            let remaining = height - translation
            zenAnimate(ZenMotion.sheetFling(velocity: ZenSheetDrag.springVelocity(velocity, remaining: remaining))) {
                isPresented = false
            } completion: {
                if model.sheet == nil {
                    shown = nil
                    drag = 0
                }
            }
            // State follows the picture; the layer is already on its way out.
            model.sheet = nil
        } else {
            zenAnimate(ZenMotion.gesture) { drag = 0 }
        }
    }
}

/// The pull that takes a sheet away, shared with whatever scrolls inside it.
///
/// It only takes hold once the list under the finger is at its top and the finger is moving
/// down, exactly as the system's sheets behave: scroll a long list back up and keep pulling, and
/// the sheet follows on from where the list stopped. While it holds the sheet, the list is kept
/// at its top so the two never move at once. Sideways swipes (between Spaces) are left alone.
private struct SheetPan: UIGestureRecognizerRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (_ translation: CGFloat, _ velocity: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let state = context.coordinator
        let translation = pan.translation(in: nil).y

        switch pan.state {
        case .began:
            state.scrollView = Self.verticalScrollView(at: pan.location(in: pan.view), in: pan.view)
            state.holdsSheet = false
            fallthrough
        case .changed:
            if !state.holdsSheet {
                guard translation > 0, state.isScrollViewAtTop else { return }
                state.holdsSheet = true
                state.baseline = translation
                state.pinScrollViewToTop()
            }
            onChange(translation - state.baseline)
        case .ended, .cancelled, .failed:
            if state.holdsSheet {
                onEnd(translation - state.baseline, pan.velocity(in: nil).y)
            }
            state.reset()
        default:
            break
        }
    }

    /// The nearest scroll view under the finger that scrolls up and down, if any.
    private static func verticalScrollView(at point: CGPoint, in view: UIView?) -> UIScrollView? {
        var candidate = view?.hitTest(point, with: nil)
        while let current = candidate, current !== view {
            if let scrollView = current as? UIScrollView, scrollsVertically(scrollView) {
                return scrollView
            }
            candidate = current.superview
        }
        return nil
    }

    private static func scrollsVertically(_ scrollView: UIScrollView) -> Bool {
        let insets = scrollView.adjustedContentInset
        let room = scrollView.contentSize.height + insets.top + insets.bottom - scrollView.bounds.height
        let wide = scrollView.contentSize.width > scrollView.bounds.width + 1
        return room > 0 || (scrollView.alwaysBounceVertical && !wide)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var scrollView: UIScrollView?
        var holdsSheet = false
        var baseline: CGFloat = 0
        private var observation: NSKeyValueObservation?

        var isScrollViewAtTop: Bool {
            guard let scrollView else { return true }
            return scrollView.contentOffset.y <= -scrollView.adjustedContentInset.top + 0.5
        }

        /// While the sheet is being pulled, the list stays at its top instead of stretching.
        func pinScrollViewToTop() {
            guard let scrollView else { return }
            observation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] scrollView, _ in
                MainActor.assumeIsolated {
                    guard self?.holdsSheet == true else { return }
                    let top = -scrollView.adjustedContentInset.top
                    if scrollView.contentOffset.y != top {
                        scrollView.contentOffset.y = top
                    }
                }
            }
        }

        func reset() {
            observation = nil
            holdsSheet = false
            baseline = 0
            scrollView = nil
        }

        /// Starts only on a pull that is more down than sideways.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}
