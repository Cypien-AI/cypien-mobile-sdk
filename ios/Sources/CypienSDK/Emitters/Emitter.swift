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

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    /// Resolved emit mode — ga4Only falls back to backendOnly if Firebase unavailable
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
        default:
            log("EmitMode: \(config.emitMode)")
            return config.emitMode
        }
    }()

    private var shouldSendGA4: Bool { resolvedMode == .dual || resolvedMode == .ga4Only }
    private var shouldSendBackend: Bool { resolvedMode == .dual || resolvedMode == .backendOnly }

    // MARK: - Init

    init(config: CypienConfig, storage: StorageProvider) {
        self.config = config
        self.storage = storage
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
        log("Enqueued \(tier) event: \(event["event"] ?? "?")")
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

            let task = session.dataTask(with: request) { [weak self] _, response, error in
                if let error = error {
                    self?.log("Send failed: \(error.localizedDescription)")
                    self?.requeue(events: events)
                } else {
                    self?.log("Sent \(events.count) event(s)")
                }
                completion?()
            }
            task.resume()
        } else {
            log("\(events.count) event(s) sent to GA4 only")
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

        let body: [String: Any] = [
            "events": events,
            "sent_at": Date().timeIntervalSince1970 * 1000,
            "workspace_id": config.workspaceId,
            "api_key": config.apiKey,
            "device": DeviceTracker.shared.payloadDict(),
            "mobile": true
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: config.endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(config.apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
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
        CypienSDK.shared.log("[Emitter] \(msg)")
    }
}
