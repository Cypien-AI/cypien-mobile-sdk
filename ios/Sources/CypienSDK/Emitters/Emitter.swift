import Foundation

/// Implements the 3-tier emit strategy, mirroring `src/emitters/index.ts`.
///
/// Supports 3 emit modes via `EmitMode`:
/// - `.dual`: Send to both Firebase GA4 and Cypien backend (default)
/// - `.ga4Only`: Send only to Firebase GA4 (auto-fallback to `.backendOnly` if Firebase unavailable)
/// - `.backendOnly`: Send only to Cypien backend
internal final class Emitter {

    // MARK: - Tier

    enum Tier { case tier2, tier3 }

    // MARK: - State

    private var buffer: [[String: Any]] = []
    private let bufferLock = NSLock()

    private var timer: Timer?
    private let config: CypienConfig
    private let storage: StorageProvider
    private let enqueueObserver: (([String: Any]) -> Void)?

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    /// Resolved emit mode — ga4Only falls back to backendOnly if Firebase unavailable.
    /// Can be updated at runtime via `updateEmitMode(_:)` when moduleSettings are received.
    private lazy var resolvedMode: EmitMode = {
        switch config.emitMode {
        case .ga4Only:
            if GA4Bridge.shared.isAvailable() {
                log("EmitMode: ga4Only — Firebase available")
                return .ga4Only
            } else {
                log("EmitMode: ga4Only requested but Firebase unavailable — falling back to backendOnly")
                return .backendOnly
            }
        case .dual:
            let ga4ok = GA4Bridge.shared.isAvailable()
            log("EmitMode: dual — GA4=\(ga4ok ? "✅ found" : "⚠️ not found"), backend=✅")
            return .dual
        default:
            log("EmitMode: \(config.emitMode)")
            return config.emitMode
        }
    }()

    private var shouldSendGA4: Bool { resolvedMode == .dual || resolvedMode == .ga4Only }
    private var shouldSendBackend: Bool { resolvedMode == .dual || resolvedMode == .backendOnly }

    /// Update emit mode at runtime — called by SDK after moduleSettings are fetched from backend.
    /// Applies the same ga4Only→backendOnly fallback logic as the initial resolution.
    internal func updateEmitMode(_ mode: EmitMode) {
        let effective: EmitMode
        switch mode {
        case .ga4Only:
            effective = GA4Bridge.shared.isAvailable() ? .ga4Only : .backendOnly
        default:
            effective = mode
        }
        resolvedMode = effective
        log("📡 Emit mode updated from moduleSettings → \(effective)")
    }

    // MARK: - Init

    init(
        config: CypienConfig,
        storage: StorageProvider,
        enqueueObserver: (([String: Any]) -> Void)? = nil
    ) {
        self.config = config
        self.storage = storage
        self.enqueueObserver = enqueueObserver
    }

    // MARK: - Timer

    func startPeriodicEmit() {
        stopPeriodicEmit()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.timer = Timer.scheduledTimer(
                withTimeInterval: self.config.emitInterval,
                repeats: true
            ) { [weak self] _ in
                self?.flushBuffer()
            }
        }
    }

    func stopPeriodicEmit() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Enqueue

    func enqueue(_ event: [String: Any], tier: Tier) {
        bufferLock.lock()
        buffer.append(event)
        bufferLock.unlock()
        enqueueObserver?(event)
    }

    // MARK: - Tier 1: Immediate

    func emitImmediate(events: [[String: Any]]) {
        var toSend = events
        bufferLock.lock()
        toSend.append(contentsOf: buffer)
        buffer.removeAll()
        bufferLock.unlock()

        send(events: toSend)
    }

    // MARK: - Tier 2/3: Periodic flush

    func flushBuffer() {
        bufferLock.lock()
        guard !buffer.isEmpty else {
            bufferLock.unlock()
            return
        }
        let toSend = buffer
        buffer.removeAll()
        bufferLock.unlock()

        send(events: toSend)
    }

    // MARK: - Background flush

    func flushBackground() {
        bufferLock.lock()
        guard !buffer.isEmpty else {
            bufferLock.unlock()
            return
        }
        let toSend = buffer
        buffer.removeAll()
        bufferLock.unlock()

        // GA4
        if shouldSendGA4 {
            GA4Bridge.shared.logEvents(toSend)
        }

        // Backend
        if shouldSendBackend {
            sendBackground(events: toSend)
        } else {
            log("Background: \(toSend.count) event(s) sent to GA4 only")
        }
    }

    // MARK: - Termination flush (synchronous sendBeacon equivalent)

    func flushImmediate() {
        bufferLock.lock()
        let toSend = buffer
        buffer.removeAll()
        bufferLock.unlock()

        guard !toSend.isEmpty else { return }

        let semaphore = DispatchSemaphore(value: 0)
        send(events: toSend, completion: { semaphore.signal() })
        semaphore.wait()
    }

    // MARK: - HTTP Send

    private func send(events: [[String: Any]], completion: (() -> Void)? = nil) {
        guard !events.isEmpty else { completion?(); return }

        let eventNames = events.compactMap { $0["event"] as? String }.joined(separator: ", ")
        log("📤 Sending \(events.count) event(s) [\(eventNames)] mode=\(resolvedMode)")

        // GA4
        if shouldSendGA4 {
            GA4Bridge.shared.logEvents(events)
        }

        // Backend
        if shouldSendBackend {
            guard let request = buildRequest(events: events) else {
                completion?()
                return
            }

            log("📤 Backend POST → \(request.url?.absoluteString ?? "?")")
            let task = session.dataTask(with: request) { [weak self] _, response, error in
                if let error = error {
                    self?.log("❌ Backend send failed: \(error.localizedDescription)")
                    self?.requeue(events: events)
                } else {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    self?.log("✅ Backend response HTTP \(status) — \(events.count) event(s)")
                }
                completion?()
            }
            task.resume()
        } else {
            log("✅ \(events.count) event(s) sent to GA4 only (backendOnly=false)")
            completion?()
        }
    }

    private func sendBackground(events: [[String: Any]]) {
        guard let request = buildRequest(events: events) else { return }

        let bgConfig = URLSessionConfiguration.background(
            withIdentifier: "io.cypien.sdk.bg.\(UUID().uuidString)"
        )
        bgConfig.isDiscretionary = false
        bgConfig.sessionSendsLaunchEvents = true

        let bgSession = URLSession(configuration: bgConfig)
        bgSession.uploadTask(with: request, from: request.httpBody ?? Data()).resume()
        log("Background send: \(events.count) event(s)")
    }

    private func buildRequest(events: [[String: Any]]) -> URLRequest? {
        guard !events.isEmpty else { return nil }

        let sdk = Cypien.shared
        let processor = ProcessorManager.shared
        let userId = storage.getUserId() ?? ""
        let sessionId = sdk.sessionManager?.currentSession?.sessionId ?? ""

        // Build one payload item per flush — mirrors web dataBuilderManager.buildData()
        // Web sends: POST /user-watch/register with body = [{temp_uid, userId, session, conversionData, ...}]
        var item: [String: Any] = [
            "temp_uid":    UUID().uuidString,
            "userId":      userId,
            "sessionId":   sessionId,
            // Mobile-specific fields so backend can identify platform
            "workspace_id": config.workspaceId,
            "mobile":      true,
            "platform":    "ios",
            "device":      DeviceTracker.shared.payloadDict(),
            "sent_at":     Date().timeIntervalSince1970 * 1000,
            // conversionData mirrors web's conversionData array
            "conversionData": events,
        ]

        // session — mirrors web session object
        if let session = sdk.sessionManager?.currentSession {
            item["session"] = [
                "session_id":     session.sessionId,
                "is_new_session": session.isNewSession,
                "session_source": session.sessionSource.rawValue,
                "session_number": session.sessionNumber,
                "session_start":  session.sessionStart,
                "last_activity_time": session.lastActivityTime,
                "engagement_time_ms": session.engagementTimeMs,
                "engagement_event_count": session.engagementEventCount,
                "ga4_event_count": session.ga4EventCount,
            ]
            item["sessionMetrics"] = [
                "total_duration_ms":      session.engagementTimeMs,
                "engagement_time_ms":     session.engagementTimeMs,
                "engagement_event_count": session.engagementEventCount,
                "ga4_event_count":        session.ga4EventCount,
                "session_start_time":     session.sessionStart,
                "session_last_activity_time": session.lastActivityTime,
            ]
        }

        // Processor scores — mirrors web segmentScores, patternScores, etc.
        if let segmentScores = processor.segmentPayload() { item["segmentScores"] = segmentScores }
        if let patternScores = processor.patternPayload() { item["patternScores"] = patternScores }
        item["bounceRisk"]       = processor.latestBounceRisk
        item["cartAbdomen"]      = processor.latestCartAbdomen
        item["conversionIntent"] = processor.latestConversionIntent

        // Search data — mirrors web searchData
        if let searchData = sdk.searchManager?.getSearchTracks(), !searchData.isEmpty {
            item["searchData"] = searchData
        }

        // Interest — mirrors web interest field
        if let interest = sdk.interestManager?.effectiveInterest, !interest.isEmpty {
            item["interest"] = interest
        }

        // A/B test variant data — mirrors web cyVariant / abTestExposures
        if let assignments = sdk.abTestManager?.variantAssignments, !assignments.isEmpty {
            item["cyVariant"] = assignments
        }
        if let exposures = sdk.abTestManager?.exposures, !exposures.isEmpty {
            item["abTestExposures"] = exposures
        }

        // Wrap as array — web sends [{...}] to /user-watch/register
        let body: [[String: Any]] = [item]

        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: config.endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !config.apiKey.isEmpty {
            request.setValue(config.apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        request.httpBody = data
        return request
    }

    private func requeue(events: [[String: Any]]) {
        bufferLock.lock()
        buffer.insert(contentsOf: events, at: 0)
        bufferLock.unlock()
        log("Re-queued \(events.count) failed event(s)")
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[Emitter] \(msg)")
    }
}
