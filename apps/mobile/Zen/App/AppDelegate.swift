import SwiftUI
import UIKit
import ZenDesign

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        true
    }
}

/// The app uses a scene delegate instead of SwiftUI's `App` for one reason: the status bar has
/// to turn light over a dark page and dark over a light one, and only a view controller can say so.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let model = AppModel()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        model.start()

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = RootHostingController(model: model)
        window.backgroundColor = UIColor(ZenColor.canvas)
        // No brand colour on controls, as in Arc: buttons, links and checkmarks are plain ink.
        window.tintColor = .label
        window.makeKeyAndVisible()
        self.window = window

        open(options.urlContexts)
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        open(URLContexts)
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        model.didBecomeActive()
        importHandedOverSignIns()
    }

    /// Picks up sign-ins a Mac handed over with scripts/transfer-cookies.py, if any are waiting.
    private func importHandedOverSignIns() {
        Task { @MainActor [model] in
            guard let sites = await CookieImport.run() else { return }
            if sites == 0 {
                model.show(Notice(symbol: "exclamationmark.triangle", text: "Those sign-ins couldn't be read. Send them again from your Mac."))
            } else {
                // Open pages were loaded signed out; load them again with the new cookies.
                for tab in model.tabs.tabs where !tab.isPrivate { tab.webView?.reload() }
                model.show(Notice(symbol: "person.crop.circle.badge.checkmark", text: "Signed in to \(sites) \(sites == 1 ? "site" : "sites") from your Mac"))
            }
        }
    }

    func sceneWillResignActive(_ scene: UIScene) {
        model.willResignActive()
    }

    private func open(_ contexts: Set<UIOpenURLContext>) {
        for context in contexts where ["http", "https"].contains(context.url.scheme?.lowercased() ?? "") {
            model.open(context.url)
        }
    }
}

private final class RootHostingController: UIHostingController<AnyView> {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init(rootView: AnyView(RootView().environment(model)))
        model.onStatusBarChange = { [weak self] in
            UIView.animate(withDuration: 0.2) { self?.setNeedsStatusBarAppearanceUpdate() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("RootHostingController is created in code")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        model.statusBarStyle
    }
}
