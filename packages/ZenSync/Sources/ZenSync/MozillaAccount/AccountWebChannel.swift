import Foundation

/// The message bridge between Mozilla's sign-in page and the browser that embeds it.
///
/// The page announces itself with `WebChannelMessageToChrome` events and waits for replies as
/// `WebChannelMessageToContent`. Without an answer to its status question it never shows the
/// sign-in form, so this is required, not optional.
public enum AccountWebChannel {
    public static let handlerName = "accountsCommandHandler"

    /// A Firefox for iOS user agent. The page decides which flow to offer from it.
    public static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) FxiOS/146.0 Mobile/15E148 Safari/605.1.15"

    /// Injected at document start so no early message is missed.
    public static let userScript = """
    (function () {
      window.addEventListener("WebChannelMessageToChrome", function (event) {
        var detail = event.detail;
        if (typeof detail === "string") {
          try { detail = JSON.parse(detail); } catch (error) { return; }
        }
        window.webkit.messageHandlers.\(handlerName).postMessage({ type: event.type, detail: detail });
      });
    })();
    """

    public enum Command: Sendable, Equatable {
        /// The page asks what this browser can sync. It waits for the answer.
        case status(messageID: Int)
        /// The page asks whether it may attach this browser to the account.
        case canLinkAccount(messageID: Int)
        /// Sign-in finished. Exchange the code for tokens.
        case signedIn(code: String, state: String)
        case other(name: String)
    }

    public static func command(fromMessageBody body: Any) -> Command? {
        guard let envelope = body as? [String: Any],
              let detail = envelope["detail"] as? [String: Any],
              let message = detail["message"] as? [String: Any],
              let name = message["command"] as? String
        else { return nil }

        let messageID = (message["messageId"] as? Int) ?? (message["messageId"] as? String).flatMap(Int.init)
        let data = message["data"] as? [String: Any]

        switch name {
        case "fxaccounts:fxa_status":
            return messageID.map { .status(messageID: $0) }
        case "fxaccounts:can_link_account":
            return messageID.map { .canLinkAccount(messageID: $0) }
        case "fxaccounts:oauth_login":
            guard let code = data?["code"] as? String, let state = data?["state"] as? String else { return nil }
            return .signedIn(code: code, state: state)
        default:
            return .other(name: name)
        }
    }

    /// JavaScript that answers `command`, or nil when the command needs no answer.
    public static func replyScript(for command: Command) -> String? {
        switch command {
        case .status(let messageID):
            reply(
                messageID: messageID,
                command: "fxaccounts:fxa_status",
                data: #"{"capabilities":{"choose_what_to_sync":true,"engines":["bookmarks","history","tabs"]},"signedInUser":null}"#
            )
        case .canLinkAccount(let messageID):
            reply(messageID: messageID, command: "fxaccounts:can_link_account", data: #"{"ok":true}"#)
        case .signedIn, .other:
            nil
        }
    }

    private static func reply(messageID: Int, command: String, data: String) -> String {
        """
        window.dispatchEvent(new CustomEvent("WebChannelMessageToContent", {
          detail: JSON.stringify({
            id: "account_updates",
            message: { messageId: \(messageID), command: "\(command)", data: \(data) }
          })
        }));
        """
    }
}
