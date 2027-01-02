import Foundation
import SwiftUI
import UIKit
import WebKit

// MARK: - Models

public struct CypienStudioSlotRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double = 0, y: Double = 0, width: Double = 0, height: Double = 0) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    var roundedDictionary: [String: Int] {
        [
            "x": Int(x.rounded()),
            "y": Int(y.rounded()),
            "width": Int(width.rounded()),
            "height": Int(height.rounded()),
        ]
    }
}

public struct CypienMobileSlotDescriptor: Codable, Equatable, Sendable {
    public let slotTag: String
    public let screenName: String
    public let accessibilityId: String?
    public let rect: CypienStudioSlotRect
    /// True when the slot contains or borders sensitive input (masked on-device).
    public let sensitive: Bool

    public init(
        slotTag: String,
        screenName: String,
        accessibilityId: String? = nil,
        rect: CypienStudioSlotRect = CypienStudioSlotRect(),
        sensitive: Bool = false
    ) {
        self.slotTag = slotTag
        self.screenName = screenName
        self.accessibilityId = accessibilityId
        self.rect = rect
        self.sensitive = sensitive
    }
}

public struct CypienStudioPairingLink: Equatable, Sendable {
    public let pairingCode: String
    public let workspaceId: Int

    public init(pairingCode: String, workspaceId: Int) {
        self.pairingCode = pairingCode
        self.workspaceId = workspaceId
    }
}

public enum CypienStudioRelayStatus: Equatable, Sendable {
    case disconnected
    case connecting
    case connected(sessionId: String)
    case error(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

public enum CypienStudioPreviewPresentation: String, Codable, Equatable, Sendable {
    case inlineSlot = "inline_slot"
    case popup = "popup"
    case bottomSheet = "bottom_sheet"
    case banner = "banner"
    case toast = "toast"

    public static func from(rawValue: String?) -> CypienStudioPreviewPresentation? {
        guard let raw = rawValue?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        switch raw.lowercased() {
        case "popup", "modal", "dialog":
            return .popup
        case "bottom_sheet", "bottomsheet", "sheet":
            return .bottomSheet
        case "banner":
            return .banner
        case "toast":
            return .toast
        case "inline_slot", "inlineslot", "inline", "mobile-slot", "add", "replacelive":
            return .inlineSlot
        default:
            return nil
        }
    }
}

public struct CypienStudioPreviewItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let slotTag: String?
    public let html: String
    public let presentation: CypienStudioPreviewPresentation
    public let title: String?
    public let rawKind: String?

    public init(
        id: String,
        slotTag: String? = nil,
        html: String,
        presentation: CypienStudioPreviewPresentation = .inlineSlot,
        title: String? = nil,
        rawKind: String? = nil
    ) {
        self.id = id
        self.slotTag = slotTag
        self.html = html
        self.presentation = presentation
        self.title = title
        self.rawKind = rawKind
    }

    static func parse(from dict: [String: Any], index: Int) -> CypienStudioPreviewItem? {
        let html = (dict["html"] as? String) ?? ""
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        let id = firstNonEmptyString(
            dict["key"],
            dict["id"],
            dict["previewId"],
            dict["preview_id"],
            dict["uid"]
        ) ?? String(index)

        let rawKind = firstNonEmptyString(dict["kind"])

        let targeting = dict["targeting"] as? [String: Any]
        let rawSlotTag = firstNonEmptyString(
            dict["slotTag"],
            dict["slot_tag"],
            dict["slotKey"],
            dict["slot_key"],
            targeting?["slotTag"],
            targeting?["slot_tag"],
            targeting?["slotKey"],
            targeting?["slot_key"],
            dict["xpath"],
            dict["target"]
        )
        let slotTag: String? = {
            guard let candidate = rawSlotTag, candidate != "*", !candidate.hasPrefix("/") else {
                return nil
            }
            return candidate
        }()

        let explicitPresentation = CypienStudioPreviewPresentation.from(
            rawValue: firstNonEmptyString(dict["presentation"], dict["presentation_mode"], rawKind)
        )

        let presentation: CypienStudioPreviewPresentation
        if let explicitPresentation {
            presentation = explicitPresentation
        } else if slotTag != nil {
            presentation = .inlineSlot
        } else {
            presentation = .popup
        }

        let title = firstNonEmptyString(dict["title"], dict["name"], dict["note"])

        return CypienStudioPreviewItem(
            id: id,
            slotTag: slotTag,
            html: html,
            presentation: presentation,
            title: title,
            rawKind: rawKind
        )
    }

    private static func firstNonEmptyString(_ candidates: Any?...) -> String? {
        for candidate in candidates {
            if let str = candidate as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }
}

public struct CypienClspEnvelope {
    public let v: Int
    public let id: String
    public let sessionId: String
    public let ts: Int64
    public let from: String
    public let method: String
    public let params: [String: Any]?
    public let sig: String?

    public init(
        v: Int = 2,
        id: String,
        sessionId: String,
        ts: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        from: String,
        method: String,
        params: [String: Any]? = nil,
        sig: String? = nil
    ) {
        self.v = v
        self.id = id
        self.sessionId = sessionId
        self.ts = ts
        self.from = from
        self.method = method
        self.params = params
        self.sig = sig
    }

    public static func parse(from data: Data) -> CypienClspEnvelope? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let v = json["v"] as? Int,
            let id = json["id"] as? String,
            let sessionId = json["sessionId"] as? String,
            let from = json["from"] as? String,
            let method = json["method"] as? String
        else {
            return nil
        }

        let ts: Int64
        if let n = json["ts"] as? NSNumber {
            ts = n.int64Value
        } else {
            ts = 0
        }

        let params = json["params"] as? [String: Any]
        let sig = json["sig"] as? String

        return CypienClspEnvelope(
            v: v,
            id: id,
            sessionId: sessionId,
            ts: ts,
            from: from,
            method: method,
            params: params,
            sig: sig
        )
    }
}

public enum CypienStudioRelayError: LocalizedError, Equatable {
    case invalidDeepLink
    case claimFailed(statusCode: Int, message: String?)
    case malformedClaimResponse

    public var errorDescription: String? {
        switch self {
        case .invalidDeepLink:
            return "Invalid Cypien Studio pairing link. Expected cypien://cypien-studio?code=...&ws=..."
        case .claimFailed(let code, let message):
            if let message, !message.isEmpty {
                return "Studio pairing claim failed (HTTP \(code)): \(message)"
            }
            return "Studio pairing claim failed (HTTP \(code))."
        case .malformedClaimResponse:
            return "Studio relay returned a malformed claim response."
        }
    }
}

// MARK: - Claim Response

private struct StudioClaimResponse: Decodable {
    let sessionId: String
    let workspaceId: Int?
    let agentToken: String
    let expiresInSeconds: Int?
}

// MARK: - Client

@MainActor
public final class CypienStudioRelayClient: ObservableObject {
    public typealias RequestExecutor = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    public static let shared = CypienStudioRelayClient()

    @Published public private(set) var status: CypienStudioRelayStatus = .disconnected
    @Published public private(set) var activeSessionId: String?
    @Published public private(set) var activePreviews: [CypienStudioPreviewItem] = []
    @Published public private(set) var inlinePreviewsBySlot: [String: CypienStudioPreviewItem] = [:]
    @Published public private(set) var overlayPreview: CypienStudioPreviewItem?
    @Published public private(set) var currentScreen: String = "Unknown"

    /// Optional hook returning `(dataUrl, width, height)` in UIKit points for True Live Mirror.
    /// Defaults to capturing the active foreground `UIWindow` scaled to max `390px` width (JPEG 0.55).
    public var screenshotProvider: (() -> (dataUrl: String, width: Double, height: Double)?)?

    /// Optional callback for surfacing Studio Relay protocol activity (e.g. `stage.discover`, `preview.apply`, `preview.clear`) in app debug logs.
    public var onLog: ((String) -> Void)?

    private var agentToken: String?
    private var gatewayBaseUrl: URL?
    private var slots: [String: CypienMobileSlotDescriptor] = [:]
    private var sseTask: Task<Void, Never>?
    private let executeRequest: RequestExecutor
    private let enableSSEStream: Bool

    private static let sensitiveFieldRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: "(?:password|passcode|pin|cvv|cvc|card|iban|ssn|otp|secret|token)",
            options: [.caseInsensitive]
        )
    }()

    public init(
        requestExecutor: RequestExecutor? = nil,
        enableSSEStream: Bool = true
    ) {
        self.executeRequest = requestExecutor ?? { request in
            if #available(iOS 15.0, *) {
                return try await URLSession.shared.data(for: request)
            }
            return try await withCheckedThrowingContinuation { continuation in
                let task = URLSession.shared.dataTask(with: request) { data, response, error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else if let data, let response {
                        continuation.resume(returning: (data, response))
                    } else {
                        continuation.resume(throwing: URLError(.unknown))
                    }
                }
                task.resume()
            }
        }
        self.enableSSEStream = enableSSEStream
        self.screenshotProvider = {
            CypienStudioRelayClient.captureActiveWindowScreenshot()
        }
    }

    // MARK: - Live Mirror Screenshot Capture

    /// Captures the active foreground `UIWindow` scaled to `maxWidthPx` width as a compact JPEG data URL.
    /// Returned `width` and `height` are in UIKit points, matching `GeometryReader` `.global` coordinates.
    public static func captureActiveWindowScreenshot(
        maxWidthPx: CGFloat = 390,
        compressionQuality: CGFloat = 0.55
    ) -> (dataUrl: String, width: Double, height: Double)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        guard let window = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first else {
            return nil
        }

        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else {
            return nil
        }

        let scaleFactor = bounds.width > maxWidthPx ? (maxWidthPx / bounds.width) : 1.0
        let targetSize = CGSize(
            width: max(1, (bounds.width * scaleFactor).rounded()),
            height: max(1, (bounds.height * scaleFactor).rounded())
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let image = renderer.image { ctx in
            let drawRect = CGRect(origin: .zero, size: targetSize)
            if !window.drawHierarchy(in: drawRect, afterScreenUpdates: false) {
                ctx.cgContext.scaleBy(
                    x: targetSize.width / bounds.width,
                    y: targetSize.height / bounds.height
                )
                window.layer.render(in: ctx.cgContext)
            }
        }

        guard let jpegData = image.jpegData(compressionQuality: compressionQuality) else {
            return nil
        }
        let dataUrl = "data:image/jpeg;base64,\(jpegData.base64EncodedString())"
        return (dataUrl: dataUrl, width: Double(bounds.width), height: Double(bounds.height))
    }

    // MARK: - Static Helpers

    /// Parses `<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`.
    /// Returns nil for any non-studio deep link so normal app routing is untouched.
    public static func parseDeepLink(_ url: URL) -> CypienStudioPairingLink? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let isStudioHost = components.host == "cypien-studio"
        let isStudioPath = components.path == "/cypien-studio"
        guard isStudioHost || isStudioPath else {
            return nil
        }

        let queryItems = components.queryItems ?? []
        let rawCode = queryItems.first(where: { $0.name == "code" })?.value ?? ""
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, code.count <= 256 else {
            return nil
        }

        guard
            let rawWs = queryItems.first(where: { $0.name == "ws" })?.value,
            let ws = Int(rawWs.trimmingCharacters(in: .whitespacesAndNewlines)),
            ws > 0
        else {
            return nil
        }

        return CypienStudioPairingLink(pairingCode: code, workspaceId: ws)
    }

    /// On-device PII guard: strips sensitive slots and redacts any sensitive accessibilityId before leaving the device.
    public static func sanitizeSlots(_ slots: [CypienMobileSlotDescriptor]) -> [CypienMobileSlotDescriptor] {
        slots.compactMap { slot in
            guard !slot.sensitive, !isSensitiveIdentifier(slot.slotTag) else {
                return nil
            }
            let safeAccessibilityId: String?
            if let acc = slot.accessibilityId, !acc.isEmpty, !isSensitiveIdentifier(acc) {
                safeAccessibilityId = acc
            } else {
                safeAccessibilityId = nil
            }
            return CypienMobileSlotDescriptor(
                slotTag: slot.slotTag,
                screenName: slot.screenName,
                accessibilityId: safeAccessibilityId,
                rect: CypienStudioSlotRect(
                    x: slot.rect.x.rounded(),
                    y: slot.rect.y.rounded(),
                    width: slot.rect.width.rounded(),
                    height: slot.rect.height.rounded()
                ),
                sensitive: false
            )
        }
    }

    private static func isSensitiveIdentifier(_ value: String) -> Bool {
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return sensitiveFieldRegex.firstMatch(in: value, options: [], range: range) != nil
    }

    // MARK: - Slot & Screen Registration

    public func registerSlot(_ slot: CypienMobileSlotDescriptor) {
        slots[slot.slotTag] = slot
    }

    public func unregisterSlot(_ slotTag: String) {
        slots.removeValue(forKey: slotTag)
    }

    public func setCurrentScreen(_ name: String) {
        currentScreen = name
        sendLiveSnapshot()
    }

    /// Pushes a fresh Live Mirror snapshot (`stage.navigated` with `items`, `screenshotDataUrl`, `viewport`) to the Dashboard.
    public func sendLiveSnapshot() {
        guard activeSessionId != nil, agentToken != nil else { return }
        let params = buildStageSnapshotParams(screenName: currentScreen, includeLegacySlots: true)
        Task { [weak self] in
            await self?.postAgentMessage(
                method: "stage.navigated",
                params: params
            )
        }
    }

    private func buildStageSnapshotParams(screenName: String, includeLegacySlots: Bool) -> [String: Any] {
        let safeSlots = Self.sanitizeSlots(Array(slots.values)).sorted { $0.slotTag < $1.slotTag }
        let items: [[String: Any]] = safeSlots.map { slot in
            [
                "kind": "mobile-slot",
                "id": slot.slotTag,
                "baseId": slot.slotTag,
                "rect": slot.rect.roundedDictionary,
            ]
        }
        var params: [String: Any] = [
            "screenName": screenName,
            "items": items,
        ]
        if includeLegacySlots {
            params["slots"] = safeSlots.map { slot -> [String: Any] in
                var dict: [String: Any] = [
                    "slotTag": slot.slotTag,
                    "screenName": slot.screenName,
                    "rect": slot.rect.roundedDictionary,
                ]
                if let acc = slot.accessibilityId {
                    dict["accessibilityId"] = acc
                }
                return dict
            }
        }
        if let snapshot = screenshotProvider?(),
           !snapshot.dataUrl.isEmpty,
           snapshot.width > 0,
           snapshot.height > 0 {
            params["screenshotDataUrl"] = snapshot.dataUrl
            params["viewport"] = [
                "width": Int(snapshot.width.rounded()),
                "height": Int(snapshot.height.rounded()),
            ]
        }
        return params
    }

    // MARK: - Pairing & SSE Lifecycle

    @discardableResult
    public func pair(
        from url: URL,
        gatewayBaseUrl: URL,
        bundleId: String = Bundle.main.bundleIdentifier ?? "io.cypien.app"
    ) async throws -> String {
        guard let link = Self.parseDeepLink(url) else {
            status = .error(CypienStudioRelayError.invalidDeepLink.localizedDescription)
            throw CypienStudioRelayError.invalidDeepLink
        }

        // Cleanly tear down any previous relay connection before claiming a new session.
        sseTask?.cancel()
        sseTask = nil
        clearPreviews()
        status = .connecting

        let normalizedBase = Self.stripTrailingSlash(gatewayBaseUrl)
        let claimUrl = normalizedBase.appendingPathComponent("studio-relay/sessions/claim")

        var request = URLRequest(url: claimUrl)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 15

        let body: [String: Any] = [
            "pairingCode": link.pairingCode,
            "workspaceId": link.workspaceId,
            "bundleId": bundleId,
            "deviceInfo": [
                "platform": "ios",
                "screenName": currentScreen,
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await executeClaimWithTransientRetry(request)
        } catch {
            status = .error(error.localizedDescription)
            throw error
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let msg = String(data: data, encoding: .utf8)
            let err = CypienStudioRelayError.claimFailed(statusCode: http.statusCode, message: msg)
            status = .error(err.localizedDescription)
            throw err
        }

        guard
            let claimed = try? JSONDecoder().decode(StudioClaimResponse.self, from: data),
            !claimed.sessionId.isEmpty,
            !claimed.agentToken.isEmpty
        else {
            status = .error(CypienStudioRelayError.malformedClaimResponse.localizedDescription)
            throw CypienStudioRelayError.malformedClaimResponse
        }

        self.gatewayBaseUrl = normalizedBase
        self.activeSessionId = claimed.sessionId
        self.agentToken = claimed.agentToken
        self.status = .connected(sessionId: claimed.sessionId)

        if enableSSEStream {
            startSSEListener(sessionId: claimed.sessionId, agentToken: claimed.agentToken, baseUrl: normalizedBase)
        }

        return claimed.sessionId
    }

    public func disconnect() {
        sseTask?.cancel()
        sseTask = nil
        activeSessionId = nil
        agentToken = nil
        clearPreviews()
        status = .disconnected
    }

    public func dismissOverlayPreview() {
        overlayPreview = nil
    }

    public func dismissInlinePreview(for slotTag: String) {
        inlinePreviewsBySlot.removeValue(forKey: slotTag)
    }

    private func preferredMountedSlotTag() -> String? {
        let activeScreenSlots = slots.values.filter { $0.screenName == currentScreen }
        let candidates = activeScreenSlots.isEmpty ? Array(slots.values) : activeScreenSlots
        return candidates.min { lhs, rhs in
            if lhs.rect.y != rhs.rect.y {
                return lhs.rect.y < rhs.rect.y
            }
            return lhs.slotTag < rhs.slotTag
        }?.slotTag
    }

    // MARK: - Envelope Handling

    @discardableResult
    public func handleInboundEnvelope(_ envelope: CypienClspEnvelope) async -> Bool {
        guard
            let currentSessionId = activeSessionId,
            envelope.v == 2,
            envelope.sessionId == currentSessionId
        else {
            return false
        }

        switch envelope.method {
        case "stage.discover":
            let params = buildStageSnapshotParams(screenName: currentScreen, includeLegacySlots: false)
            let slotCount = (params["items"] as? [[String: Any]])?.count ?? 0
            await postAgentMessage(
                method: "stage.discovered",
                params: params,
                id: envelope.id
            )
            onLog?("Studio Relay: stage.discover yanıtlandı (\(currentScreen), \(slotCount) slot)")
            return true

        case "preview.apply":
            // Zero-Trust: reject unsigned preview commands.
            guard let sig = envelope.sig?.trimmingCharacters(in: .whitespacesAndNewlines), !sig.isEmpty else {
                onLog?("Studio Relay: preview.apply reddedildi (imzasız)")
                return false
            }
            let rawItems = (envelope.params?["items"] as? [[String: Any]]) ?? []
            var parsedItems: [CypienStudioPreviewItem] = []
            var newInline: [String: CypienStudioPreviewItem] = [:]
            var newOverlay: CypienStudioPreviewItem?
            var appliedIds: [String] = []
            let missingIds: [String] = []

            for (index, rawItem) in rawItems.enumerated() {
                guard let item = CypienStudioPreviewItem.parse(from: rawItem, index: index) else {
                    continue
                }
                parsedItems.append(item)

                switch item.presentation {
                case .popup, .bottomSheet, .banner, .toast:
                    newOverlay = item
                    appliedIds.append(item.id)
                case .inlineSlot:
                    if let slotTag = item.slotTag, !slotTag.isEmpty, slots[slotTag] != nil {
                        newInline[slotTag] = item
                        appliedIds.append(item.id)
                    } else if let fallbackSlotTag = preferredMountedSlotTag() {
                        // Prefer rendering inline in the top-most mounted slot on the active screen instead of falling back to a modal overlay.
                        newInline[fallbackSlotTag] = item
                        appliedIds.append(item.id)
                    } else {
                        // Active screen has zero mounted slots (e.g. Config/Events): fall back to overlay so "Show on Phone" still renders.
                        if let slotTag = item.slotTag, !slotTag.isEmpty {
                            newInline[slotTag] = item
                        }
                        if newOverlay == nil {
                            newOverlay = item
                        }
                        appliedIds.append(item.id)
                    }
                }
            }

            if rawItems.isEmpty {
                clearPreviews()
            } else {
                activePreviews = parsedItems
                inlinePreviewsBySlot = newInline
                overlayPreview = newOverlay
            }

            await postAgentMessage(
                method: "preview.applied",
                params: [
                    "applied": appliedIds,
                    "missing": missingIds,
                ],
                id: envelope.id
            )
            onLog?("Studio Relay: preview.apply alındı (\(parsedItems.count) öğe)")
            return true

        case "preview.clear":
            // Zero-Trust: reject unsigned clear commands.
            guard let sig = envelope.sig?.trimmingCharacters(in: .whitespacesAndNewlines), !sig.isEmpty else {
                onLog?("Studio Relay: preview.clear reddedildi (imzasız)")
                return false
            }
            clearPreviews()
            onLog?("Studio Relay: preview.clear alındı")
            return true

        case "session.closed":
            onLog?("Studio Relay: session.closed alındı")
            disconnect()
            return true

        default:
            return false
        }
    }

    // MARK: - Internal / Private Helpers

    /// Retries transient background-to-foreground socket drops (`NSURLErrorNetworkConnectionLost`
    /// when iOS delivers `.onOpenURL` from Camera before suspended HTTP/2 sockets recover).
    private func executeClaimWithTransientRetry(_ request: URLRequest) async throws -> (Data, URLResponse) {
        var lastError: Error?
        for attempt in 0..<3 {
            do {
                return try await executeRequest(request)
            } catch let urlError as URLError where
                urlError.code == .networkConnectionLost ||
                urlError.code == .notConnectedToInternet ||
                urlError.code == .timedOut
            {
                lastError = urlError
                if attempt < 2 {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    continue
                }
                throw urlError
            } catch {
                throw error
            }
        }
        throw lastError ?? URLError(.networkConnectionLost)
    }

    private func clearPreviews() {
        activePreviews = []
        inlinePreviewsBySlot = [:]
        overlayPreview = nil
    }

    private func startSSEListener(sessionId: String, agentToken: String, baseUrl: URL) {
        sseTask?.cancel()
        sseTask = Task { [weak self] in
            guard let self else { return }
            if #available(iOS 15.0, *) {
                await self.runSSELoop(sessionId: sessionId, agentToken: agentToken, baseUrl: baseUrl)
            }
        }
    }

    @available(iOS 15.0, *)
    private func runSSELoop(sessionId: String, agentToken: String, baseUrl: URL) async {
        var components = URLComponents(
            url: baseUrl.appendingPathComponent("studio-relay/sessions/\(sessionId)/agent-events"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "token", value: agentToken)]
        guard let streamUrl = components?.url else { return }

        var request = URLRequest(url: streamUrl)
        request.httpMethod = "GET"
        request.setValue("Bearer \(agentToken)", forHTTPHeaderField: "Authorization")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.timeoutInterval = 60 * 35

        var reconnectAttempt = 0
        while !Task.isCancelled && self.activeSessionId == sessionId {
            do {
                let (bytes, response) = try await URLSession.shared.bytes(for: request)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    if http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 404 {
                        self.disconnect()
                        return
                    }
                    throw URLError(.badServerResponse)
                }

                reconnectAttempt = 0
                for try await line in bytes.lines {
                    if Task.isCancelled || self.activeSessionId != sessionId { return }
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard trimmed.hasPrefix("data:") else { continue }
                    let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                    guard !payload.isEmpty, let data = payload.data(using: .utf8) else { continue }
                    if let envelope = CypienClspEnvelope.parse(from: data) {
                        _ = await self.handleInboundEnvelope(envelope)
                    }
                }
            } catch {
                if Task.isCancelled || self.activeSessionId != sessionId { return }
            }

            reconnectAttempt += 1
            if reconnectAttempt > 5 {
                self.status = .error("Studio relay connection lost.")
                return
            }
            let delayNs = UInt64(min(reconnectAttempt * 2, 10)) * 1_000_000_000
            try? await Task.sleep(nanoseconds: delayNs)
        }
    }

    private func postAgentMessage(
        method: String,
        params: [String: Any],
        id: String? = nil
    ) async {
        guard
            let sessionId = activeSessionId,
            let token = agentToken,
            let baseUrl = gatewayBaseUrl
        else {
            return
        }

        let url = baseUrl.appendingPathComponent("studio-relay/sessions/\(sessionId)/agent-messages")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        var payload: [String: Any] = [
            "method": method,
            "params": params,
        ]
        if let id, !id.isEmpty {
            payload["id"] = id
        }

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            return
        }
        request.httpBody = body
        _ = try? await executeRequest(request)
    }

    private static func stripTrailingSlash(_ url: URL) -> URL {
        var str = url.absoluteString
        while str.hasSuffix("/") {
            str.removeLast()
        }
        return URL(string: str) ?? url
    }
}

// MARK: - SwiftUI HTML WebView Helper

/// Lightweight reusable SwiftUI wrapper around `WKWebView` for rendering live Mobile Studio HTML previews.
public struct CypienStudioHtmlWebView: UIViewRepresentable {
    public let html: String
    public let isScrollEnabled: Bool
    public let minHeight: CGFloat
    public let maxHeight: CGFloat
    private let contentHeight: Binding<CGFloat>?

    public init(
        html: String,
        isScrollEnabled: Bool = false,
        contentHeight: Binding<CGFloat>? = nil,
        minHeight: CGFloat = 120,
        maxHeight: CGFloat = 520
    ) {
        self.html = html
        self.isScrollEnabled = isScrollEnabled
        self.contentHeight = contentHeight
        self.minHeight = minHeight
        self.maxHeight = maxHeight
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = isScrollEnabled
        webView.scrollView.bounces = isScrollEnabled
        return webView
    }

    public func updateUIView(_ uiView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastLoadedHtml != html {
            uiView.scrollView.isScrollEnabled = isScrollEnabled
            uiView.scrollView.bounces = isScrollEnabled
            context.coordinator.lastLoadedHtml = html
            uiView.loadHTMLString(Self.wrapIfNeeded(html), baseURL: nil)
        }
    }

    public final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: CypienStudioHtmlWebView
        var lastLoadedHtml: String?

        init(parent: CypienStudioHtmlWebView) {
            self.parent = parent
        }

        public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            measureContentHeight(in: webView, htmlSnapshot: lastLoadedHtml)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self, weak webView] in
                guard let self, let webView else { return }
                self.measureContentHeight(in: webView, htmlSnapshot: self.lastLoadedHtml)
            }
        }

        private func measureContentHeight(in webView: WKWebView, htmlSnapshot: String?) {
            guard htmlSnapshot == lastLoadedHtml else { return }
            let js = """
            (function() {
              var body = document.body;
              var docEl = document.documentElement;
              if (!body) return 0;
              var maxBottom = 0;
              var children = body.children;
              for (var i = 0; i < children.length; i++) {
                var r = children[i].getBoundingClientRect();
                if (r && r.bottom > maxBottom) maxBottom = r.bottom;
              }
              var style = window.getComputedStyle(body);
              var pb = parseFloat(style.paddingBottom) || 0;
              var bodyScroll = body.scrollHeight || 0;
              var docScroll = docEl ? (docEl.scrollHeight || 0) : 0;
              var natural = maxBottom > 0 ? Math.ceil(maxBottom + pb) : Math.ceil(Math.max(bodyScroll, docScroll));
              return Math.ceil(Math.max(natural, bodyScroll));
            })();
            """
            webView.evaluateJavaScript(js) { [weak self, weak webView] result, _ in
                guard let self, let webView, htmlSnapshot == self.lastLoadedHtml else { return }
                let rawHeight: CGFloat
                if let num = result as? NSNumber {
                    rawHeight = CGFloat(num.doubleValue)
                } else if let dbl = result as? Double {
                    rawHeight = CGFloat(dbl)
                } else {
                    return
                }
                guard rawHeight > 0 else { return }
                let clamped = min(max(rawHeight, self.parent.minHeight), self.parent.maxHeight)
                let needsScroll = self.parent.isScrollEnabled || rawHeight > self.parent.maxHeight + 2
                DispatchQueue.main.async {
                    webView.scrollView.isScrollEnabled = needsScroll
                    webView.scrollView.bounces = needsScroll
                    if let binding = self.parent.contentHeight, abs(binding.wrappedValue - clamped) > 1 {
                        binding.wrappedValue = clamped
                    }
                }
            }
        }
    }

    public static func wrapHtmlForMobile(_ raw: String) -> String {
        let viewportMeta = "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no\">"
        let lower = raw.lowercased()
        let hasViewport = lower.contains("name=\"viewport\"") || lower.contains("name='viewport'")

        if lower.contains("<html") || lower.contains("<!doctype") {
            if hasViewport {
                return raw
            }
            if let headRegex = try? NSRegularExpression(pattern: "<head[^>]*>", options: [.caseInsensitive]),
               let match = headRegex.firstMatch(in: raw, options: [], range: NSRange(raw.startIndex..<raw.endIndex, in: raw)),
               let range = Range(match.range, in: raw) {
                var result = raw
                result.insert(contentsOf: "\n\(viewportMeta)", at: range.upperBound)
                return result
            }
            if let htmlRegex = try? NSRegularExpression(pattern: "<html[^>]*>", options: [.caseInsensitive]),
               let match = htmlRegex.firstMatch(in: raw, options: [], range: NSRange(raw.startIndex..<raw.endIndex, in: raw)),
               let range = Range(match.range, in: raw) {
                var result = raw
                result.insert(contentsOf: "\n<head>\(viewportMeta)</head>", at: range.upperBound)
                return result
            }
            return "\(viewportMeta)\n\(raw)"
        }

        return """
        <!doctype html>
        <html>
        <head>
        \(viewportMeta)
        <style>
          * { box-sizing: border-box; }
          html, body { margin: 0; padding: 0; background: transparent; font-family: -apple-system, BlinkMacSystemFont, sans-serif; }
        </style>
        </head>
        <body>\(raw)</body>
        </html>
        """
    }

    private static func wrapIfNeeded(_ raw: String) -> String {
        wrapHtmlForMobile(raw)
    }
}
