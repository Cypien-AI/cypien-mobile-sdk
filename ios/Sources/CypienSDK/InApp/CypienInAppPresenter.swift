import Foundation
import UIKit
import SwiftUI
import WebKit

// MARK: - Notification

public extension Notification.Name {
    static let cypienInAppManifestDidUpdate = Notification.Name("io.cypien.sdk.inAppManifestDidUpdate")
    static let cypienInAppInlinePreviewDidUpdate = Notification.Name("io.cypien.sdk.inAppInlinePreviewDidUpdate")
}

// MARK: - Weak WKScriptMessageHandler Proxy

private final class CypienWeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    private weak var delegate: WKScriptMessageHandler?

    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
        super.init()
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}

// MARK: - Pass-Through Overlay Container (for Banner & Toast)

private final class CypienPassThroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// MARK: - Shared GenUI WebView Factory

internal enum CypienGenUiWebViewFactory {
    static let handlerName = "cypienGenUi"

    static let bridgeScriptSource: String = """
    (function() {
      if (window.cypienGenUi) { return; }
      function post(payload) {
        try {
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.cypienGenUi) {
            window.webkit.messageHandlers.cypienGenUi.postMessage(payload);
          }
        } catch (e) {}
      }
      window.cypienGenUi = {
        close: function() {
          post({ command: 'close' });
        },
        action: function(type, value) {
          post({ command: 'action', type: String(type || ''), value: value == null ? '' : String(value) });
        },
        resize: function(height) {
          var h = Number(height);
          if (isFinite(h) && h > 0) {
            post({ command: 'resize', height: h });
          }
        }
      };
      function reportHeight() {
        try {
          var h = Math.max(
            document.body ? document.body.scrollHeight : 0,
            document.documentElement ? document.documentElement.scrollHeight : 0
          );
          if (h > 0) { window.cypienGenUi.resize(h); }
        } catch (e) {}
      }
      document.addEventListener('DOMContentLoaded', reportHeight);
      window.addEventListener('load', reportHeight);
    })();
    """

    static func makeWebView(
        handler: WKScriptMessageHandler,
        scrollEnabled: Bool = true,
        bridgeOverrideJs: String? = nil,
        navigationDelegate: WKNavigationDelegate? = nil
    ) -> WKWebView {
        let userContent = WKUserContentController()
        let script = WKUserScript(
            source: bridgeScriptSource,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        userContent.addUserScript(script)
        if let override = bridgeOverrideJs?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
            let overrideScript = WKUserScript(
                source: override,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            userContent.addUserScript(overrideScript)
        }
        userContent.add(CypienWeakScriptMessageHandler(delegate: handler), name: handlerName)

        let config = WKWebViewConfiguration()
        config.userContentController = userContent
        config.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = navigationDelegate
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = scrollEnabled
        webView.scrollView.bounces = false
        webView.translatesAutoresizingMaskIntoConstraints = false
        return webView
    }

    static func wrapHTMLIfNeeded(_ html: String) -> String {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.contains("<html") || lower.contains("<!doctype") {
            return trimmed
        }
        return """
        <!doctype html>
        <html>
        <head>
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
        <style>
          html, body { margin: 0; padding: 0; background: transparent; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
        </style>
        </head>
        <body>\(trimmed)</body>
        </html>
        """
    }
}

// MARK: - Presenter

/// Fetches `/sdk/v1/in-app/manifest` and renders GenUI in-app messages across all 5 presentation modes.
public final class CypienInAppPresenter: NSObject, ObservableObject {

    public static let manifestPath = "/sdk/v1/in-app/manifest"
    public static let toastDuration: TimeInterval = 4.0
    public static let wildcardSlotKey = "*"

    @Published public private(set) var activeInlinePreviews: [String: CypienInAppMessage] = [:]

    private let workspaceId: String
    private let apiKey: String
    private let baseURL: URL
    private let eventEmitter: (String, [String: Any]) -> Void
    private let urlOpener: (URL) -> Void
    private let dataLoader: ((URLRequest) async -> (Data, Int)?)?
    private let isEnabledProvider: () -> Bool
    private let cooldownSecProvider: () -> Double
    private let bridgeOverrideJsProvider: () -> String?
    private let diagnostics: CypienDiagnostics?
    private let now: () -> TimeInterval

    public let frequencyStore: CypienInAppFrequencyStore

    private let lock = NSLock()
    private var cachedMessages: [CypienInAppMessage] = []
    private var inlinePreviewCache: [String: CypienInAppMessage] = [:]
    private var mountedInlineSlotCounts: [String: Int] = [:]
    private var lastGlobalShownAt: TimeInterval?

    // Active overlay state (MainActor / main thread only)
    private var activeOverlayView: UIView?
    private var activeWebView: WKWebView?
    private var activeWebViewHeightConstraint: NSLayoutConstraint?
    private var activeMessage: CypienInAppMessage?
    private var activeToastWorkItem: DispatchWorkItem?
    private var activeSheetContainerBottomConstraint: NSLayoutConstraint?

    internal init(
        config: CypienConfig,
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        frequencyStore: CypienInAppFrequencyStore = CypienInAppFrequencyStore(),
        urlOpener: @escaping (URL) -> Void = { url in
            DispatchQueue.main.async {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        },
        dataLoader: ((URLRequest) async -> (Data, Int)?)? = nil,
        isEnabledProvider: @escaping () -> Bool = { true },
        cooldownSecProvider: @escaping () -> Double = { 0 },
        bridgeOverrideJsProvider: @escaping () -> String? = { nil },
        diagnostics: CypienDiagnostics? = nil,
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.workspaceId = config.workspaceId
        self.apiKey = config.apiKey
        self.baseURL = Self.deriveBaseURL(from: config.workspaceBaseURL ?? config.endpointURL)
        self.eventEmitter = eventEmitter
        self.frequencyStore = frequencyStore
        self.urlOpener = urlOpener
        self.dataLoader = dataLoader
        self.isEnabledProvider = isEnabledProvider
        self.cooldownSecProvider = cooldownSecProvider
        self.bridgeOverrideJsProvider = bridgeOverrideJsProvider
        self.diagnostics = diagnostics
        self.now = now
        super.init()
    }

    public init(
        workspaceId: String,
        apiKey: String = "",
        baseURL: URL,
        eventEmitter: @escaping (String, [String: Any]) -> Void,
        frequencyStore: CypienInAppFrequencyStore = CypienInAppFrequencyStore(),
        urlOpener: @escaping (URL) -> Void = { url in
            DispatchQueue.main.async {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
            }
        },
        dataLoader: ((URLRequest) async -> (Data, Int)?)? = nil,
        isEnabledProvider: @escaping () -> Bool = { true },
        cooldownSecProvider: @escaping () -> Double = { 0 },
        bridgeOverrideJsProvider: @escaping () -> String? = { nil },
        diagnostics: CypienDiagnostics? = nil,
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.baseURL = Self.deriveBaseURL(from: baseURL)
        self.eventEmitter = eventEmitter
        self.frequencyStore = frequencyStore
        self.urlOpener = urlOpener
        self.dataLoader = dataLoader
        self.isEnabledProvider = isEnabledProvider
        self.cooldownSecProvider = cooldownSecProvider
        self.bridgeOverrideJsProvider = bridgeOverrideJsProvider
        self.diagnostics = diagnostics
        self.now = now
        super.init()
    }

    // MARK: - Manifest

    /// Builds `GET {baseURL}/sdk/v1/in-app/manifest`.
    public func manifestURL() -> URL? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.manifestPath
        var items = [URLQueryItem(name: "platform", value: "ios")]
        if !workspaceId.isEmpty {
            items.append(URLQueryItem(name: "workspaceId", value: workspaceId))
        }
        comps?.queryItems = items
        return comps?.url
    }

    /// Fetches `GET /sdk/v1/in-app/manifest` with `X-Cypien-Api-Key` and updates the local cache.
    @discardableResult
    public func refreshManifest() async -> [CypienInAppMessage] {
        guard isEnabledProvider() else { return [] }
        guard let url = manifestURL() else { return cachedMessagesSnapshot() }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        let response: (Data, Int)?
        if let loader = dataLoader {
            response = await loader(request)
        } else {
            response = await Self.defaultLoad(request: request)
        }

        guard let (data, statusCode) = response, (200..<300).contains(statusCode) else {
            diagnostics?.report(
                module: "inAppGenUi",
                severity: .warn,
                errorCode: "INAPP_MANIFEST_HTTP_\(response?.1 ?? 0)",
                message: "In-App manifest fetch failed (status=\(response?.1 ?? 0))"
            )
            return cachedMessagesSnapshot()
        }
        guard let manifest = try? JSONDecoder().decode(CypienInAppManifest.self, from: data) else {
            diagnostics?.report(
                module: "inAppGenUi",
                severity: .error,
                errorCode: "INAPP_MANIFEST_DECODE_ERROR",
                message: "Failed to decode In-App manifest JSON"
            )
            return cachedMessagesSnapshot()
        }

        lock.lock()
        cachedMessages = manifest.messages
        lock.unlock()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .cypienInAppManifestDidUpdate, object: self)
        }
        return manifest.messages
    }

    /// Returns the currently cached manifest messages.
    public func cachedMessagesSnapshot() -> [CypienInAppMessage] {
        lock.lock()
        defer { lock.unlock() }
        return cachedMessages
    }

    /// Replaces cached messages (useful for testing or offline seeding).
    public func setMessages(_ messages: [CypienInAppMessage]) {
        lock.lock()
        cachedMessages = messages
        lock.unlock()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .cypienInAppManifestDidUpdate, object: self)
        }
    }

    /// Returns the first active inline preview or cached manifest message matching `slotKey`
    /// (used by `CypienGenUiInlineView` and `CypienGenUiSlot`).
    public func message(forSlotKey slotKey: String) -> CypienInAppMessage? {
        let trimmed = slotKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        lock.lock()
        let preview = inlinePreviewCache[trimmed] ?? inlinePreviewCache[Self.wildcardSlotKey]
        lock.unlock()
        if let preview {
            return preview
        }

        let snapshot = cachedMessagesSnapshot()
        return snapshot.first(where: {
            $0.slotKey == trimmed && ($0.presentation == .inlineSlot || $0.slotKey != nil)
        })
    }

    /// Registers a mounted inline slot view so live `.inlineSlot` previews render directly in-feed.
    public func registerInlineSlot(_ slotKey: String) {
        let trimmed = slotKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        mountedInlineSlotCounts[trimmed, default: 0] += 1
        lock.unlock()
        // If a cold-start modal fallback is currently showing for this inline slot, dismiss it now that the slot mounted.
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  let active = self.activeMessage,
                  active.presentation == .inlineSlot,
                  active.slotKey == trimmed || active.slotKey == nil else { return }
            self.dismissOnMainThread(emitCloseEvent: false)
        }
    }

    /// Unregisters a mounted inline slot view when it leaves the view hierarchy.
    public func unregisterInlineSlot(_ slotKey: String) {
        let trimmed = slotKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        let next = (mountedInlineSlotCounts[trimmed] ?? 0) - 1
        if next > 0 {
            mountedInlineSlotCounts[trimmed] = next
        } else {
            mountedInlineSlotCounts.removeValue(forKey: trimmed)
        }
        lock.unlock()
    }

    /// Returns true if an inline slot view matching `slotKey` (or any slot when nil / `"*"`) is currently mounted.
    public func hasMountedInlineSlot(for slotKey: String? = nil) -> Bool {
        let trimmed = slotKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        lock.lock()
        defer { lock.unlock() }
        if trimmed.isEmpty || trimmed == Self.wildcardSlotKey {
            return mountedInlineSlotCounts.values.contains(where: { $0 > 0 })
        }
        return (mountedInlineSlotCounts[trimmed] ?? 0) > 0
    }

    /// Returns a thread-safe snapshot of currently active live inline previews keyed by slotKey (or `"*"`).
    public func activeInlinePreviewsSnapshot() -> [String: CypienInAppMessage] {
        lock.lock()
        defer { lock.unlock() }
        return inlinePreviewCache
    }

    /// Clears the live inline preview for `slotKey` (and wildcard `"*"`), or all inline previews when `slotKey` is nil.
    public func clearInlinePreview(forSlotKey slotKey: String? = nil) {
        lock.lock()
        if let raw = slotKey?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            inlinePreviewCache.removeValue(forKey: raw)
            inlinePreviewCache.removeValue(forKey: Self.wildcardSlotKey)
        } else {
            inlinePreviewCache.removeAll()
        }
        let updated = inlinePreviewCache
        lock.unlock()
        publishInlinePreviews(updated)
    }

    private func publishInlinePreviews(_ updated: [String: CypienInAppMessage]) {
        let apply = { [weak self] in
            guard let self = self else { return }
            self.activeInlinePreviews = updated
            NotificationCenter.default.post(name: .cypienInAppInlinePreviewDidUpdate, object: self)
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    /// Evaluates cached manifest messages for `screenName` and presents the first eligible overlay.
    public func evaluateForScreen(_ screenName: String) {
        guard isEnabledProvider() else { return }
        let snapshot = cachedMessagesSnapshot()
        guard let candidate = snapshot.first(where: { msg in
            msg.presentation != .inlineSlot
                && msg.matchesScreen(screenName)
                && frequencyStore.canShow(msg)
        }) else {
            return
        }
        present(candidate, ignoreFrequencyCap: false)
    }

    // MARK: - Presentation

    /// Presents any `CypienInAppMessage` using its `presentation` mode.
    public func present(_ message: CypienInAppMessage, ignoreFrequencyCap: Bool = false) {
        guard isEnabledProvider() else { return }
        guard ignoreFrequencyCap || frequencyStore.canShow(message) else { return }

        if !ignoreFrequencyCap {
            let cooldown = cooldownSecProvider()
            if cooldown > 0 {
                lock.lock()
                let last = lastGlobalShownAt
                let current = now()
                if let last, (current - last) < cooldown {
                    lock.unlock()
                    return
                }
                lastGlobalShownAt = current
                lock.unlock()
            }
            frequencyStore.recordImpression(layerUid: message.layerUid)
        }

        emitImpression(for: message)

        if message.presentation == .inlineSlot {
            let trimmedSlot = message.slotKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let targetKey = trimmedSlot.isEmpty ? Self.wildcardSlotKey : trimmedSlot
            lock.lock()
            inlinePreviewCache[targetKey] = message
            let updated = inlinePreviewCache
            lock.unlock()
            publishInlinePreviews(updated)

            if hasMountedInlineSlot(for: targetKey) {
                dismiss(emitCloseEvent: false)
                return
            }
        }

        DispatchQueue.main.async { [weak self] in
            self?.presentOnMainThread(message)
        }
    }

    /// Convenience helper for live Studio previews or ad-hoc HTML overlays.
    public func presentPreview(
        html: String,
        presentation: CypienInAppPresentation = .popup,
        layerUid: String = "studio_preview",
        name: String = "Studio Preview",
        slotKey: String? = nil
    ) {
        let msg = CypienInAppMessage(
            layerUid: layerUid,
            name: name,
            presentation: presentation,
            html: html,
            slotKey: slotKey
        )
        present(msg, ignoreFrequencyCap: true)
    }

    /// Dismisses the currently visible overlay, if any.
    public func dismiss(emitCloseEvent: Bool = false) {
        DispatchQueue.main.async { [weak self] in
            self?.dismissOnMainThread(emitCloseEvent: emitCloseEvent)
        }
    }

    /// Clears cached messages, live inline previews, and frequency caps.
    public func reset() {
        lock.lock()
        cachedMessages = []
        inlinePreviewCache = [:]
        lastGlobalShownAt = nil
        lock.unlock()
        publishInlinePreviews([:])
        frequencyStore.reset()
        dismiss(emitCloseEvent: false)
    }

    // MARK: - Telemetry & Bridge Handling

    internal func emitImpression(for message: CypienInAppMessage) {
        eventEmitter("cypien_content_impression", [
            "layer_uid": message.layerUid,
            "layer_name": message.name,
            "presentation": message.presentation.rawValue,
        ])
    }

    internal func handleBridgeEvent(_ event: CypienGenUiBridgeEvent, for message: CypienInAppMessage, dismissOnClose: Bool = true) {
        switch event {
        case .close:
            eventEmitter("cypien_content_close", [
                "layer_uid": message.layerUid,
                "layer_name": message.name,
                "presentation": message.presentation.rawValue,
            ])
            if dismissOnClose {
                dismiss(emitCloseEvent: false)
            }
        case .action(let type, let value):
            eventEmitter("cypien_content_click", [
                "layer_uid": message.layerUid,
                "layer_name": message.name,
                "presentation": message.presentation.rawValue,
                "action_type": type,
                "action_value": value,
            ])
            let normalized = type.lowercased()
            if (normalized == "deep_link" || normalized == "deeplink" || normalized == "url" || normalized == "open_url"),
               let url = URL(string: value), !value.isEmpty {
                urlOpener(url)
            } else if normalized == "close" || normalized == "dismiss" {
                if dismissOnClose {
                    dismiss(emitCloseEvent: false)
                }
            }
        case .resize(let height):
            DispatchQueue.main.async { [weak self] in
                self?.updateActiveWebViewHeight(height, presentation: message.presentation)
            }
        }
    }

    // MARK: - UIKit Overlay Presentation (Main Thread)

    private func presentOnMainThread(_ message: CypienInAppMessage) {
        dismissOnMainThread(emitCloseEvent: false)

        guard let window = Self.findKeyWindow() else { return }

        let webView = CypienGenUiWebViewFactory.makeWebView(
            handler: self,
            scrollEnabled: true,
            bridgeOverrideJs: bridgeOverrideJsProvider(),
            navigationDelegate: self
        )
        webView.loadHTMLString(CypienGenUiWebViewFactory.wrapHTMLIfNeeded(message.html), baseURL: nil)

        activeMessage = message
        activeWebView = webView

        switch message.presentation {
        case .popup, .inlineSlot:
            mountPopup(webView: webView, in: window)
        case .bottomSheet:
            mountBottomSheet(webView: webView, in: window)
        case .banner:
            mountBanner(webView: webView, in: window)
        case .toast:
            mountToast(webView: webView, in: window)
        }
    }

    private func mountPopup(webView: WKWebView, in window: UIWindow) {
        let backdrop = UIView(frame: window.bounds)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.5)
        backdrop.alpha = 0

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        tap.delegate = self
        backdrop.addGestureRecognizer(tap)

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .clear
        card.layer.cornerRadius = 18
        card.layer.masksToBounds = true

        card.addSubview(webView)
        backdrop.addSubview(card)
        window.addSubview(backdrop)

        let heightConstraint = webView.heightAnchor.constraint(equalToConstant: 320)
        activeWebViewHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: window.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: window.trailingAnchor),

            card.centerXAnchor.constraint(equalTo: backdrop.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: backdrop.centerYAnchor),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: backdrop.leadingAnchor, constant: 20),
            card.trailingAnchor.constraint(lessThanOrEqualTo: backdrop.trailingAnchor, constant: -20),
            card.widthAnchor.constraint(equalTo: backdrop.widthAnchor, constant: -40).withPriority(.defaultHigh),

            webView.topAnchor.constraint(equalTo: card.topAnchor),
            webView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            heightConstraint,
        ])

        activeOverlayView = backdrop
        card.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            backdrop.alpha = 1
            card.transform = .identity
        }
    }

    private func mountBottomSheet(webView: WKWebView, in window: UIWindow) {
        let backdrop = UIView(frame: window.bounds)
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        backdrop.alpha = 0

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleBackdropTap))
        tap.delegate = self
        backdrop.addGestureRecognizer(tap)

        let sheet = UIView()
        sheet.translatesAutoresizingMaskIntoConstraints = false
        sheet.backgroundColor = .clear
        sheet.layer.cornerRadius = 20
        sheet.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        sheet.layer.masksToBounds = true

        webView.scrollView.contentInsetAdjustmentBehavior = .never

        let handle = UIView()
        handle.translatesAutoresizingMaskIntoConstraints = false
        handle.backgroundColor = UIColor.secondaryLabel.withAlphaComponent(0.45)
        handle.layer.cornerRadius = 2.5
        handle.isUserInteractionEnabled = false

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleSheetPan(_:)))
        sheet.addGestureRecognizer(pan)

        sheet.addSubview(webView)
        sheet.addSubview(handle)
        backdrop.addSubview(sheet)
        window.addSubview(backdrop)

        let heightConstraint = webView.heightAnchor.constraint(equalToConstant: 320)
        activeWebViewHeightConstraint = heightConstraint

        let bottomConstraint = sheet.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor, constant: 400)
        activeSheetContainerBottomConstraint = bottomConstraint

        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: window.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: window.trailingAnchor),

            sheet.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
            sheet.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
            bottomConstraint,

            handle.topAnchor.constraint(equalTo: sheet.topAnchor, constant: 10),
            handle.centerXAnchor.constraint(equalTo: sheet.centerXAnchor),
            handle.widthAnchor.constraint(equalToConstant: 36),
            handle.heightAnchor.constraint(equalToConstant: 5),

            webView.topAnchor.constraint(equalTo: sheet.topAnchor),
            webView.leadingAnchor.constraint(equalTo: sheet.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: sheet.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: sheet.bottomAnchor),
            heightConstraint,
        ])

        activeOverlayView = backdrop
        backdrop.layoutIfNeeded()
        bottomConstraint.constant = 0
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0.4, options: [.curveEaseOut]) {
            backdrop.alpha = 1
            backdrop.layoutIfNeeded()
        }
    }

    private func mountBanner(webView: WKWebView, in window: UIWindow) {
        let container = CypienPassThroughView(frame: window.bounds)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .clear
        card.layer.cornerRadius = 14
        card.layer.masksToBounds = true

        card.addSubview(webView)
        container.addSubview(card)
        window.addSubview(container)

        let heightConstraint = webView.heightAnchor.constraint(equalToConstant: 88)
        activeWebViewHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: window.topAnchor),
            container.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: window.trailingAnchor),

            card.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 8),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),

            webView.topAnchor.constraint(equalTo: card.topAnchor),
            webView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            heightConstraint,
        ])

        activeOverlayView = container
        card.transform = CGAffineTransform(translationX: 0, y: -120)
        card.alpha = 0
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut]) {
            card.transform = .identity
            card.alpha = 1
        }
    }

    private func mountToast(webView: WKWebView, in window: UIWindow) {
        let container = CypienPassThroughView(frame: window.bounds)
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = .clear
        card.layer.cornerRadius = 14
        card.layer.masksToBounds = true

        card.addSubview(webView)
        container.addSubview(card)
        window.addSubview(container)

        let heightConstraint = webView.heightAnchor.constraint(equalToConstant: 68)
        activeWebViewHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: window.topAnchor),
            container.bottomAnchor.constraint(equalTo: window.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: window.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: window.trailingAnchor),

            card.bottomAnchor.constraint(equalTo: container.safeAreaLayoutGuide.bottomAnchor, constant: -16),
            card.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),

            webView.topAnchor.constraint(equalTo: card.topAnchor),
            webView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            heightConstraint,
        ])

        activeOverlayView = container
        card.transform = CGAffineTransform(translationX: 0, y: 80)
        card.alpha = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
            card.transform = .identity
            card.alpha = 1
        }

        let workItem = DispatchWorkItem { [weak self] in
            self?.dismissOnMainThread(emitCloseEvent: false)
        }
        activeToastWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.toastDuration, execute: workItem)
    }

    private func updateActiveWebViewHeight(_ height: CGFloat, presentation: CypienInAppPresentation) {
        let maxH: CGFloat
        switch presentation {
        case .banner: maxH = 180
        case .toast: maxH = 140
        case .bottomSheet: maxH = UIScreen.main.bounds.height * 0.72
        case .popup, .inlineSlot: maxH = UIScreen.main.bounds.height * 0.75
        }
        let clamped = min(max(height, 48), maxH)
        activeWebViewHeightConstraint?.constant = clamped
        UIView.animate(withDuration: 0.18) {
            self.activeOverlayView?.layoutIfNeeded()
        }
    }

    private func dismissOnMainThread(emitCloseEvent: Bool) {
        activeToastWorkItem?.cancel()
        activeToastWorkItem = nil

        if emitCloseEvent, let msg = activeMessage {
            eventEmitter("cypien_content_close", [
                "layer_uid": msg.layerUid,
                "layer_name": msg.name,
                "presentation": msg.presentation.rawValue,
            ])
        }

        activeWebView?.configuration.userContentController.removeScriptMessageHandler(forName: CypienGenUiWebViewFactory.handlerName)
        activeOverlayView?.removeFromSuperview()
        activeOverlayView = nil
        activeWebView = nil
        activeWebViewHeightConstraint = nil
        activeSheetContainerBottomConstraint = nil
        activeMessage = nil
    }

    @objc private func handleBackdropTap() {
        dismissOnMainThread(emitCloseEvent: true)
    }

    @objc private func handleSheetPan(_ gesture: UIPanGestureRecognizer) {
        guard let sheet = gesture.view else { return }
        let translation = gesture.translation(in: sheet)
        switch gesture.state {
        case .changed:
            if translation.y > 0 {
                sheet.transform = CGAffineTransform(translationX: 0, y: translation.y)
            }
        case .ended, .cancelled:
            if translation.y > 90 || gesture.velocity(in: sheet).y > 600 {
                dismissOnMainThread(emitCloseEvent: true)
            } else {
                UIView.animate(withDuration: 0.2) {
                    sheet.transform = .identity
                }
            }
        default:
            break
        }
    }

    internal static func findKeyWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        return activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first
    }

    internal static func deriveBaseURL(from url: URL) -> URL {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        comps?.fragment = nil
        return comps?.url ?? url
    }

    private static func defaultLoad(request: URLRequest) async -> (Data, Int)? {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, code)
        } catch {
            return nil
        }
    }
}

// MARK: - WKScriptMessageHandler & UIGestureRecognizerDelegate

extension CypienInAppPresenter: WKScriptMessageHandler, WKNavigationDelegate, UIGestureRecognizerDelegate {
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        diagnostics?.report(
            module: "inAppGenUi",
            severity: .error,
            errorCode: "WEBVIEW_NAVIGATION_ERROR",
            message: "GenUI WebView navigation failed: \(error.localizedDescription)"
        )
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        diagnostics?.report(
            module: "inAppGenUi",
            severity: .error,
            errorCode: "WEBVIEW_PROVISIONAL_ERROR",
            message: "GenUI WebView provisional navigation failed: \(error.localizedDescription)"
        )
    }
    public func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == CypienGenUiWebViewFactory.handlerName,
              let active = activeMessage,
              let event = CypienGenUiBridgeEvent.parse(message.body) else {
            return
        }
        handleBridgeEvent(event, for: active, dismissOnClose: true)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return touch.view === activeOverlayView
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}

// MARK: - SwiftUI Inline Slot Views (iOS 14+)

/// SwiftUI view that renders a GenUI `inlineSlot` campaign or live Studio preview for `slotKey`
/// directly in-feed with auto-height, falling back to `placeholder` when no inline message is active.
public struct CypienGenUiInlineView<Placeholder: View>: View {
    public let slotKey: String
    private let fallbackHeight: CGFloat
    private let placeholder: () -> Placeholder

    @State private var message: CypienInAppMessage?
    @State private var contentHeight: CGFloat
    @State private var isDismissed: Bool = false

    public init(
        slotKey: String,
        fallbackHeight: CGFloat = 140,
        @ViewBuilder placeholder: @escaping () -> Placeholder
    ) {
        self.slotKey = slotKey
        self.fallbackHeight = fallbackHeight
        self.placeholder = placeholder
        self._contentHeight = State(initialValue: fallbackHeight)
    }

    public var body: some View {
        Group {
            if let message = message, !isDismissed {
                CypienGenUiInlineWebView(
                    message: message,
                    onResize: { newHeight in
                        contentHeight = min(max(newHeight, 44), 600)
                    },
                    onClose: {
                        Cypien.shared.inAppPresenter?.clearInlinePreview(forSlotKey: slotKey)
                        isDismissed = true
                    }
                )
                .frame(height: contentHeight)
            } else {
                placeholder()
            }
        }
        .onAppear {
            Cypien.shared.inAppPresenter?.registerInlineSlot(slotKey)
            refreshMessage()
        }
        .onDisappear {
            Cypien.shared.inAppPresenter?.unregisterInlineSlot(slotKey)
        }
        .onReceive(NotificationCenter.default.publisher(for: .cypienInAppManifestDidUpdate)) { _ in
            refreshMessage()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cypienInAppInlinePreviewDidUpdate)) { _ in
            refreshMessage()
        }
    }

    private func refreshMessage() {
        let found = Cypien.shared.inAppPresenter?.message(forSlotKey: slotKey)
        if found?.layerUid != message?.layerUid || found?.html != message?.html {
            isDismissed = false
            contentHeight = fallbackHeight
        }
        message = found
    }
}

public extension CypienGenUiInlineView where Placeholder == EmptyView {
    init(slotKey: String, fallbackHeight: CGFloat = 140) {
        self.init(slotKey: slotKey, fallbackHeight: fallbackHeight) {
            EmptyView()
        }
    }
}

/// SwiftUI view that renders a GenUI `inlineSlot` message for `slotKey`.
public struct CypienGenUiSlot: View {
    public let slotKey: String
    private let fallbackHeight: CGFloat

    public init(slotKey: String, fallbackHeight: CGFloat = 140) {
        self.slotKey = slotKey
        self.fallbackHeight = fallbackHeight
    }

    public var body: some View {
        CypienGenUiInlineView(slotKey: slotKey, fallbackHeight: fallbackHeight)
    }
}

private struct CypienGenUiInlineWebView: UIViewRepresentable {
    let message: CypienInAppMessage
    let onResize: (CGFloat) -> Void
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(message: message, onResize: onResize, onClose: onClose)
    }

    func makeUIView(context: Context) -> WKWebView {
        let overrideJs = Cypien.shared.workspaceSettings.remoteConfig.webViewBridgeOverrideJs
        let webView = CypienGenUiWebViewFactory.makeWebView(
            handler: context.coordinator,
            scrollEnabled: false,
            bridgeOverrideJs: overrideJs
        )
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        context.coordinator.didLoadLayerUid = message.layerUid
        context.coordinator.didLoadHtml = message.html
        webView.loadHTMLString(CypienGenUiWebViewFactory.wrapHTMLIfNeeded(message.html), baseURL: nil)
        if let presenter = Cypien.shared.inAppPresenter, presenter.frequencyStore.canShow(message) {
            presenter.frequencyStore.recordImpression(layerUid: message.layerUid)
            presenter.emitImpression(for: message)
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.message = message
        context.coordinator.onResize = onResize
        context.coordinator.onClose = onClose
        if context.coordinator.didLoadLayerUid != message.layerUid || context.coordinator.didLoadHtml != message.html {
            context.coordinator.didLoadLayerUid = message.layerUid
            context.coordinator.didLoadHtml = message.html
            uiView.loadHTMLString(CypienGenUiWebViewFactory.wrapHTMLIfNeeded(message.html), baseURL: nil)
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var message: CypienInAppMessage
        var onResize: (CGFloat) -> Void
        var onClose: () -> Void
        var didLoadLayerUid: String?
        var didLoadHtml: String?

        init(message: CypienInAppMessage, onResize: @escaping (CGFloat) -> Void, onClose: @escaping () -> Void) {
            self.message = message
            self.onResize = onResize
            self.onClose = onClose
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive scriptMessage: WKScriptMessage) {
            guard scriptMessage.name == CypienGenUiWebViewFactory.handlerName,
                  let event = CypienGenUiBridgeEvent.parse(scriptMessage.body) else {
                return
            }
            switch event {
            case .resize(let height):
                DispatchQueue.main.async { self.onResize(height) }
            case .close:
                Cypien.shared.inAppPresenter?.handleBridgeEvent(.close, for: message, dismissOnClose: false)
                DispatchQueue.main.async { self.onClose() }
            case .action:
                Cypien.shared.inAppPresenter?.handleBridgeEvent(event, for: message, dismissOnClose: false)
            }
        }
    }
}
