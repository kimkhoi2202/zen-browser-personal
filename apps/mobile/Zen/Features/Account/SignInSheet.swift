import SwiftUI
import WebKit
import ZenDesign
import ZenSync

/// Mozilla's own sign-in page, shown in a web view that shares nothing with browsing.
///
/// The password is typed into Mozilla's page and never passes through this app. What comes
/// back is a one-time code, which is exchanged for a refresh token and the key that decrypts
/// synced data; both go straight into the Keychain.
struct SignInSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Phase: Equatable {
        case loading, ready, finishing
        case failed(String)
    }

    @State private var pending: PendingSignIn?
    @State private var phase: Phase = .loading
    @State private var attempt = 0

    private let config = MozillaAccountConfig.firefoxIOS

    var body: some View {
        NavigationStack {
            ZStack {
                ZenColor.surface.ignoresSafeArea()

                if let pending {
                    AccountWebView(
                        url: pending.url,
                        allowedHost: config.contentServer.host ?? "",
                        onLoaded: { if phase == .loading { phase = .ready } },
                        onFailed: { phase = .failed($0) },
                        onCommand: handle
                    )
                    .id(attempt)
                    .opacity(phase == .ready ? 1 : 0)
                    .ignoresSafeArea(.container, edges: .bottom)
                }

                switch phase {
                case .ready:
                    EmptyView()
                case .loading:
                    ProgressView()
                case .finishing:
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Fetching your Spaces…")
                            .font(.subheadline)
                            .foregroundStyle(ZenColor.textSecondary)
                    }
                case .failed(let reason):
                    failure(reason)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text("Sign in to sync")
                            .font(.subheadline.weight(.semibold))
                        // Says where the password is going before it is typed.
                        Label(config.contentServer.host ?? "", systemImage: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(ZenColor.textSecondary)
                            .labelStyle(.titleAndIcon)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .interactiveDismissDisabled(phase == .finishing)
        .task { begin() }
    }

    private func failure(_ reason: String) -> some View {
        VStack(spacing: 12) {
            Text("Sign-in didn’t finish")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(ZenColor.textPrimary)
            Text(reason)
                .font(.subheadline)
                .foregroundStyle(ZenColor.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try again") { begin() }
                .buttonStyle(.primary)
                .padding(.top, 8)
        }
        .padding(32)
    }

    private func begin() {
        do {
            pending = try MozillaOAuth.begin(config: config)
            phase = .loading
            attempt += 1
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    private func handle(_ command: AccountWebChannel.Command) {
        guard case .signedIn(let code, let state) = command, let pending, phase != .finishing else { return }
        phase = .finishing
        Task {
            do {
                try await model.account.completeSignIn(pending, code: code, state: state)
                ZenHaptics.success()
                dismiss()
            } catch {
                phase = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }
}

private struct AccountWebView: UIViewRepresentable {
    let url: URL
    let allowedHost: String
    let onLoaded: () -> Void
    let onFailed: (String) -> Void
    let onCommand: (AccountWebChannel.Command) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    /// Labels Mozilla's fields for iOS AutoFill, so the keyboard offers what fits each one: the
    /// saved login (not Hide My Email) for the address, the password, and the six-digit code
    /// that a password app such as 1Password keeps for the account. Mozilla draws its pages as
    /// it goes, so fields are labelled whenever they appear.
    static let autoFillHints = """
    (() => {
      const label = () => {
        for (const input of document.querySelectorAll('input')) {
          const type = (input.getAttribute('type') || '').toLowerCase();
          const name = ((input.name || '') + ' ' + (input.id || '')).toLowerCase();
          let hint = null;
          if (type === 'email' || name.includes('email')) hint = 'username';
          else if (type === 'password') hint = name.includes('new') ? 'new-password' : 'current-password';
          else if (name.includes('code') || input.getAttribute('inputmode') === 'numeric') hint = 'one-time-code';
          if (hint && input.getAttribute('autocomplete') !== hint) input.setAttribute('autocomplete', hint);
        }
      };
      label();
      new MutationObserver(label).observe(document.documentElement, { childList: true, subtree: true });
    })();
    """

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Its own throwaway storage: the account's cookies never mix with browsing.
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: AccountWebChannel.userScript, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.autoFillHints, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )
        configuration.userContentController.add(context.coordinator, name: AccountWebChannel.handlerName)

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.customUserAgent = AccountWebChannel.userAgent
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.backgroundColor = .clear
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
    }

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.configuration.userContentController.removeScriptMessageHandler(forName: AccountWebChannel.handlerName)
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: AccountWebView

        init(_ parent: AccountWebView) {
            self.parent = parent
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            // Only the account server's own top-level page may speak for the account. A frame
            // or a page it linked to could otherwise forge "sign-in finished".
            let origin = message.frameInfo.securityOrigin
            guard message.frameInfo.isMainFrame,
                  origin.protocol == "https",
                  origin.host == parent.allowedHost,
                  let command = AccountWebChannel.command(fromMessageBody: message.body)
            else { return }

            if let reply = AccountWebChannel.replyScript(for: command) {
                message.webView?.evaluateJavaScript(reply)
            }
            parent.onCommand(command)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            parent.onLoaded()
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            parent.onFailed(error.localizedDescription)
        }
    }
}
