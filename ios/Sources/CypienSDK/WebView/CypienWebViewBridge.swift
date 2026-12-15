import Foundation
import WebKit

/// Bridges native iOS SDK identity, session, and consent state into a `WKWebView`
/// so `cro.js` running inside the WebView shares the same `anonymousId`, `sessionId`,
/// `userId`, `trackingConsent`, and `webview_ios` platform without splitting sessions.
public final class CypienWebViewBridge {

    public static let messageHandlerName = "cypien"
    public static let protocolVersion = 1
    public static let sdkVersion = "2.0.0"

    /// Weak proxy preventing a retain cycle between `WKUserContentController` and the handler.
    private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
        private weak var sdk: Cypien?

        init(sdk: Cypien) {
            self.sdk = sdk
        }

        func userContentController(
            _ userContentController: WKUserContentController,
            didReceive message: WKScriptMessage
        ) {
            guard message.name == CypienWebViewBridge.messageHandlerName,
                  let sdk else { return }
            CypienWebViewBridge.handleMessageBody(message.body, sdk: sdk)
        }
    }

    /// Returns the dictionary payload exposed as `window.__cypienNativeBridge`.
    public static func bridgePayload(sdk: Cypien = .shared) -> [String: Any] {
        let device = DeviceTracker.shared.deviceTrack
        var payload: [String: Any] = [
            "protocol": protocolVersion,
            "platform": "webview_ios",
            "anonymousId": sdk.anonymousId ?? "",
            "sessionId": sdk.currentSessionId ?? "",
            "trackingConsent": sdk.trackingConsentGranted && !sdk.isOptedOut,
            "appVersion": device.appVersion,
            "sdkVersion": sdkVersion,
            "apiKey": sdk.config?.apiKey ?? "",
        ]
        if let userId = sdk.currentUserId, !userId.isEmpty {
            payload["userId"] = userId
        }
        return payload
    }

    /// Builds the JavaScript snippet injected at `.atDocumentStart` to expose `window.__cypienNativeBridge`.
    public static func buildInjectedScript(sdk: Cypien = .shared) -> String {
        let payload = bridgePayload(sdk: sdk)
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else {
            return ""
        }
        return """
        (function() {
          try {
            window.__cypienNativeBridge = Object.freeze(\(json));
          } catch (e) {}
        })();
        """
    }

    /// Attaches the Cypien bridge to a `WKWebView`:
    /// 1. Injects `window.__cypienNativeBridge` via `WKUserScript` at `.atDocumentStart`.
    /// 2. Registers a `WKScriptMessageHandler` named `"cypien"` to sync consent/userId updates back to native.
    public static func attach(to webView: WKWebView, sdk: Cypien = .shared) {
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: messageHandlerName)
        controller.add(WeakScriptMessageHandler(sdk: sdk), name: messageHandlerName)

        let scriptSource = buildInjectedScript(sdk: sdk)
        if !scriptSource.isEmpty {
            let userScript = WKUserScript(
                source: scriptSource,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            controller.addUserScript(userScript)
            webView.evaluateJavaScript(scriptSource, completionHandler: nil)
        }
        sdk.log("[WebViewBridge] Attached to WKWebView (platform=webview_ios)")
    }

    /// Detaches the `"cypien"` message handler from a `WKWebView`.
    public static func detach(from webView: WKWebView) {
        webView.configuration.userContentController.removeScriptMessageHandler(forName: messageHandlerName)
    }

    /// Processes messages sent via `window.webkit.messageHandlers.cypien.postMessage(...)`.
    internal static func handleMessageBody(_ body: Any, sdk: Cypien) {
        let dict: [String: Any]?
        if let map = body as? [String: Any] {
            dict = map
        } else if let str = body as? String,
                  let data = str.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = parsed
        } else {
            dict = nil
        }

        guard let message = dict, let action = message["type"] as? String ?? message["action"] as? String else {
            return
        }

        switch action {
        case "setTrackingConsent":
            if let granted = message["granted"] as? Bool ?? message["trackingConsent"] as? Bool {
                sdk.setTrackingConsent(granted)
            }
        case "setLocationConsent":
            if let granted = message["granted"] as? Bool {
                sdk.setLocationConsent(granted)
            }
        case "setUserId":
            if let userId = message["userId"] as? String, !userId.isEmpty {
                sdk.setUserId(userId)
            }
        case "resetUser":
            sdk.resetUser()
        default:
            break
        }
    }
}

public extension Cypien {
    /// Attach the Cypien native-to-WebView bridge to a `WKWebView`.
    func attachWebView(_ webView: WKWebView) {
        CypienWebViewBridge.attach(to: webView, sdk: self)
    }

    /// Detach the Cypien native-to-WebView bridge from a `WKWebView`.
    func detachWebView(_ webView: WKWebView) {
        CypienWebViewBridge.detach(from: webView)
    }
}
