import Foundation
import UIKit

public extension Notification.Name {
    static let cypienStudioPairingDidChange = Notification.Name("io.cypien.sdk.studioPairingDidChange")
}

// MARK: - Studio Session Models

public struct CypienStudioActivePreview: Codable, Equatable {
    public let previewId: String
    public let html: String
    public let presentation: CypienInAppPresentation
    public let layerUid: String?
    public let name: String?
    public let slotKey: String?

    public init(
        previewId: String,
        html: String,
        presentation: CypienInAppPresentation = .popup,
        layerUid: String? = nil,
        name: String? = nil,
        slotKey: String? = nil
    ) {
        self.previewId = previewId
        self.html = html
        self.presentation = presentation
        self.layerUid = layerUid
        self.name = name
        self.slotKey = slotKey
    }

    private struct TargetingPayload: Decodable {
        let slotKey: String?
        let slotKeySnake: String?

        private enum CodingKeys: String, CodingKey {
            case slotKey
            case slotKeySnake = "slot_key"
        }

        var resolvedSlotKey: String? {
            let candidate = slotKey ?? slotKeySnake
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    private enum CodingKeys: String, CodingKey {
        case previewId
        case previewIdSnake = "preview_id"
        case id
        case html
        case presentation
        case presentationMode = "presentation_mode"
        case layerUid
        case layerUidSnake = "layer_uid"
        case name
        case slotKey
        case slotKeySnake = "slot_key"
        case targeting
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.previewId = try c.decodeIfPresent(String.self, forKey: .previewId)
            ?? (try c.decodeIfPresent(String.self, forKey: .previewIdSnake))
            ?? (try c.decodeIfPresent(String.self, forKey: .id))
            ?? ""
        self.html = try c.decodeIfPresent(String.self, forKey: .html) ?? ""
        self.presentation = try c.decodeIfPresent(CypienInAppPresentation.self, forKey: .presentation)
            ?? (try c.decodeIfPresent(CypienInAppPresentation.self, forKey: .presentationMode))
            ?? .popup
        self.layerUid = try c.decodeIfPresent(String.self, forKey: .layerUid)
            ?? (try c.decodeIfPresent(String.self, forKey: .layerUidSnake))
        self.name = try c.decodeIfPresent(String.self, forKey: .name)
        let directSlotKey = try c.decodeIfPresent(String.self, forKey: .slotKey)
            ?? (try c.decodeIfPresent(String.self, forKey: .slotKeySnake))
        let trimmedDirect = directSlotKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedDirect, !trimmedDirect.isEmpty {
            self.slotKey = trimmedDirect
        } else {
            let targeting = try c.decodeIfPresent(TargetingPayload.self, forKey: .targeting)
            self.slotKey = targeting?.resolvedSlotKey
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(previewId, forKey: .previewId)
        try c.encode(html, forKey: .html)
        try c.encode(presentation, forKey: .presentation)
        try c.encodeIfPresent(layerUid, forKey: .layerUid)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(slotKey, forKey: .slotKey)
    }
}

public struct CypienStudioSessionResponse: Codable, Equatable {
    public let status: String?
    public let activePreview: CypienStudioActivePreview?

    private enum CodingKeys: String, CodingKey {
        case status
        case activePreview
        case activePreviewSnake = "active_preview"
    }

    public init(status: String? = nil, activePreview: CypienStudioActivePreview? = nil) {
        self.status = status
        self.activePreview = activePreview
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.status = try c.decodeIfPresent(String.self, forKey: .status)
        self.activePreview = try c.decodeIfPresent(CypienStudioActivePreview.self, forKey: .activePreview)
            ?? (try c.decodeIfPresent(CypienStudioActivePreview.self, forKey: .activePreviewSnake))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(activePreview, forKey: .activePreview)
    }
}

// MARK: - Studio Pair & Snap Manager

/// Zero-Upload Studio Pair & Snap coordinator.
/// - Handles deep link `cypien-studio?session=<token>`
/// - Captures privacy-safe JPEG window snapshots (masking UITextField/UITextView, <= 390pt width, 0.55 quality)
/// - Polls `GET /sdk/v1/studio/session/<token>` every 2.5s and presents live previews via `CypienInAppPresenter`.
public final class CypienStudioPairing {

    public static let snapPath = "/sdk/v1/studio/snap"
    public static let sessionBasePath = "/sdk/v1/studio/session/"
    public static let pollInterval: TimeInterval = 2.5
    public static let maxSnapshotWidth: CGFloat = 390.0
    public static let jpegQuality: CGFloat = 0.55

    private let workspaceId: String
    private let apiKey: String
    private let baseURL: URL
    private weak var presenter: CypienInAppPresenter?
    private let logHandler: ((String) -> Void)?
    private let requestExecutor: ((URLRequest) async -> (Data, Int)?)?
    private let isEnabledProvider: () -> Bool
    private let diagnostics: CypienDiagnostics?

    private let lock = NSLock()
    private var _sessionToken: String?
    private var _lastPreviewId: String?
    private var _currentScreenName: String = "Main"
    private var pollTimer: Timer?
    private var isPollingRequestInFlight = false

    public var sessionToken: String? {
        lock.lock()
        defer { lock.unlock() }
        return _sessionToken
    }

    public var isPaired: Bool {
        sessionToken != nil
    }

    public var lastPreviewId: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastPreviewId
    }

    internal init(
        config: CypienConfig,
        presenter: CypienInAppPresenter?,
        logHandler: ((String) -> Void)? = nil,
        requestExecutor: ((URLRequest) async -> (Data, Int)?)? = nil,
        isEnabledProvider: @escaping () -> Bool = { true },
        diagnostics: CypienDiagnostics? = nil
    ) {
        self.workspaceId = config.workspaceId
        self.apiKey = config.apiKey
        self.baseURL = CypienInAppPresenter.deriveBaseURL(from: config.workspaceBaseURL ?? config.endpointURL)
        self.presenter = presenter
        self.logHandler = logHandler
        self.requestExecutor = requestExecutor
        self.isEnabledProvider = isEnabledProvider
        self.diagnostics = diagnostics
    }

    public init(
        workspaceId: String,
        apiKey: String = "",
        baseURL: URL,
        presenter: CypienInAppPresenter?,
        logHandler: ((String) -> Void)? = nil,
        requestExecutor: ((URLRequest) async -> (Data, Int)?)? = nil,
        isEnabledProvider: @escaping () -> Bool = { true },
        diagnostics: CypienDiagnostics? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.baseURL = CypienInAppPresenter.deriveBaseURL(from: baseURL)
        self.presenter = presenter
        self.logHandler = logHandler
        self.requestExecutor = requestExecutor
        self.isEnabledProvider = isEnabledProvider
        self.diagnostics = diagnostics
    }

    // MARK: - Deep Link Parsing

    /// Extracts `<token>` from Studio pairing URLs such as:
    /// - `cypien-studio?session=<token>`
    /// - `cypien-studio://pair?session=<token>`
    /// - `myapp://cypien-studio?session=<token>`
    /// - `https://app.example.com/cypien-studio?session=<token>`
    public static func parseSessionToken(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        let schemeMatches = components.scheme?.lowercased() == "cypien-studio"
        let hostMatches = components.host?.lowercased() == "cypien-studio"
        let pathMatches = components.path
            .split(separator: "/")
            .contains { $0.lowercased() == "cypien-studio" }

        guard schemeMatches || hostMatches || pathMatches else {
            return nil
        }

        let token = components.queryItems?
            .first(where: { $0.name.lowercased() == "session" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let token = token, !token.isEmpty else {
            return nil
        }
        return token
    }

    /// Handles an incoming deep link URL. Returns `true` if it was a Studio pairing link.
    @discardableResult
    public func handleDeepLink(_ url: URL) -> Bool {
        guard isEnabledProvider() else { return false }
        guard let token = Self.parseSessionToken(from: url) else {
            return false
        }
        pair(sessionToken: token)
        return true
    }

    // MARK: - Pairing Lifecycle

    public func pair(sessionToken: String) {
        guard isEnabledProvider() else { return }
        let trimmed = sessionToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lock.lock()
        _sessionToken = trimmed
        _lastPreviewId = nil
        lock.unlock()

        logHandler?("🎨 Studio paired — session=\(trimmed)")
        startPolling()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .cypienStudioPairingDidChange, object: self)
        }
        // Delay initial auto-snap so deep-link / cold-launch UIWindow transition settles first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self, self.sessionToken == trimmed else { return }
            if CypienInAppPresenter.findKeyWindow() != nil {
                self.snapCurrentScreen()
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                    guard let self = self, self.sessionToken == trimmed else { return }
                    self.snapCurrentScreen()
                }
            }
        }
    }

    public func unpair() {
        lock.lock()
        _sessionToken = nil
        _lastPreviewId = nil
        lock.unlock()

        stopPolling()
        logHandler?("🎨 Studio unpaired")
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .cypienStudioPairingDidChange, object: self)
        }
    }

    // MARK: - Screen Tracking Hook

    public func onScreenTracked(_ screenName: String) {
        guard isEnabledProvider() else { return }
        let trimmed = screenName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lock.lock()
        _currentScreenName = trimmed
        let paired = _sessionToken != nil
        lock.unlock()

        guard paired else { return }
        // Brief settle delay so navigation transition finishes before snapshot capture
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.snapCurrentScreen(screenName: trimmed)
        }
    }

    // MARK: - Privacy-Safe Window Snapshot & Upload

    /// Captures a privacy-safe JPEG snapshot of the active key window (masking UITextField/UITextView)
    /// scaled to `<= 390pt` width at `0.55` JPEG quality and POSTs it to `/sdk/v1/studio/snap`.
    public func snapCurrentScreen(screenName: String? = nil) {
        guard isEnabledProvider() else { return }
        lock.lock()
        let token = _sessionToken
        let resolvedScreen = screenName ?? _currentScreenName
        lock.unlock()

        guard let token = token, !token.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  let window = CypienInAppPresenter.findKeyWindow(),
                  let snapshot = Self.capturePrivacySafeSnapshot(of: window) else {
                return
            }

            Task.detached(priority: .utility) { [weak self] in
                await self?.uploadSnapshot(
                    token: token,
                    screenName: resolvedScreen,
                    jpegData: snapshot.jpegData,
                    width: Int(snapshot.size.width.rounded()),
                    height: Int(snapshot.size.height.rounded())
                )
            }
        }
    }

    /// Renders `window` scaled to `<= 390pt` width, paints opaque masks over every visible
    /// `UITextField` and `UITextView`, and returns JPEG data at `0.55` quality.
    public static func capturePrivacySafeSnapshot(of window: UIWindow) -> (jpegData: Data, size: CGSize)? {
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scaleFactor = min(1.0, maxSnapshotWidth / bounds.width)
        let targetSize = CGSize(
            width: floor(bounds.width * scaleFactor),
            height: floor(bounds.height * scaleFactor)
        )
        guard targetSize.width > 0, targetSize.height > 0 else { return nil }

        let sensitiveRects = collectSensitiveRects(in: window, rootWindow: window)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            cg.saveGState()
            cg.scaleBy(x: scaleFactor, y: scaleFactor)
            if !window.drawHierarchy(in: bounds, afterScreenUpdates: false) {
                window.layer.render(in: cg)
            }
            // Mask all text inputs before JPEG encoding
            cg.setFillColor(UIColor.systemGray4.cgColor)
            for rect in sensitiveRects {
                let path = UIBezierPath(roundedRect: rect, cornerRadius: 4)
                cg.addPath(path.cgPath)
                cg.fillPath()
            }
            cg.restoreGState()
        }

        guard let jpeg = image.jpegData(compressionQuality: jpegQuality) else {
            return nil
        }
        return (jpeg, targetSize)
    }

    /// Collects window-coordinate rectangles of all visible `UITextField` and `UITextView` descendants.
    public static func collectSensitiveRects(in view: UIView, rootWindow: UIWindow) -> [CGRect] {
        guard !view.isHidden, view.alpha > 0.01 else { return [] }
        var rects: [CGRect] = []
        if view is UITextField || view is UITextView {
            let converted = view.convert(view.bounds, to: rootWindow)
            if !converted.isEmpty {
                rects.append(converted)
            }
        }
        for subview in view.subviews {
            rects.append(contentsOf: collectSensitiveRects(in: subview, rootWindow: rootWindow))
        }
        return rects
    }

    // MARK: - Networking

    public func snapURL() -> URL? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.snapPath
        return comps?.url
    }

    public func sessionURL(token: String) -> URL? {
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? token
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.sessionBasePath + encoded
        return comps?.url
    }

    private func uploadSnapshot(
        token: String,
        screenName: String,
        jpegData: Data,
        width: Int,
        height: Int
    ) async {
        guard let url = snapURL() else { return }

        var payload: [String: Any] = [
            "token": token,
            "sessionToken": token,
            "screenName": screenName,
            "platform": "ios",
            "width": width,
            "height": height,
            "mimeType": "image/jpeg",
            "imageBase64": jpegData.base64EncodedString(),
        ]
        if !workspaceId.isEmpty {
            payload["workspaceId"] = workspaceId
        }

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 10
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        let result = await execute(request)
        if let (_, code) = result, (200..<300).contains(code) {
            logHandler?("📸 Studio snap uploaded — screen=\(screenName) (\(width)x\(height), \(jpegData.count)B)")
        } else {
            logHandler?("⚠️ Studio snap upload failed — screen=\(screenName)")
            diagnostics?.report(
                module: "studioPairing",
                severity: .warn,
                errorCode: "STUDIO_SNAP_HTTP_\(result?.1 ?? 0)",
                message: "Studio snap upload failed (status=\(result?.1 ?? 0))",
                screenName: screenName
            )
        }
    }

    // MARK: - Preview Polling (2.5s)

    private func startPolling() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pollTimer?.invalidate()
            self.pollTimer = Timer.scheduledTimer(
                withTimeInterval: Self.pollInterval,
                repeats: true
            ) { [weak self] _ in
                self?.triggerPoll()
            }
            self.triggerPoll()
        }
    }

    private func stopPolling() {
        DispatchQueue.main.async { [weak self] in
            self?.pollTimer?.invalidate()
            self?.pollTimer = nil
        }
    }

    private func triggerPoll() {
        lock.lock()
        guard let token = _sessionToken, !isPollingRequestInFlight else {
            lock.unlock()
            return
        }
        isPollingRequestInFlight = true
        lock.unlock()

        Task.detached(priority: .utility) { [weak self] in
            await self?.pollOnce(token: token)
        }
    }

    /// Performs a single poll against `GET /sdk/v1/studio/session/<token>`.
    public func pollOnce(token: String) async {
        defer {
            lock.lock()
            isPollingRequestInFlight = false
            lock.unlock()
        }
        guard isEnabledProvider() else {
            unpair()
            return
        }

        guard let url = sessionURL(token: token) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        guard let (data, statusCode) = await execute(request) else { return }

        if statusCode == 404 || statusCode == 410 {
            unpair()
            return
        }
        guard (200..<300).contains(statusCode),
              let session = try? JSONDecoder().decode(CypienStudioSessionResponse.self, from: data) else {
            return
        }

        if let status = session.status?.lowercased(), status == "closed" || status == "expired" {
            unpair()
            return
        }

        if let preview = session.activePreview, !preview.previewId.isEmpty {
            lock.lock()
            let isNew = _lastPreviewId != preview.previewId
            if isNew {
                _lastPreviewId = preview.previewId
            }
            lock.unlock()

            if isNew {
                logHandler?("✨ Studio live preview received — id=\(preview.previewId) mode=\(preview.presentation.rawValue)")
                presenter?.presentPreview(
                    html: preview.html,
                    presentation: preview.presentation,
                    layerUid: preview.layerUid ?? preview.previewId,
                    name: preview.name ?? "Studio Preview",
                    slotKey: preview.slotKey
                )
            }
        }
    }

    private func execute(_ request: URLRequest) async -> (Data, Int)? {
        if let executor = requestExecutor {
            return await executor(request)
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (data, code)
        } catch {
            return nil
        }
    }
}
