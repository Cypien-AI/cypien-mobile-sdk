import Foundation

/// Implements the 3-tier emit strategy, mirroring `src/emitters/index.ts`.
///
/// Tier 1 — Immediate: `emitImmediate()` — no buffering, fire-and-forget right now.
///           Web equivalent: direct `fetch()` call for critical events.
///
/// Tier 2 — Buffer + 15s: `enqueue(.tier2)` — event is built now and placed in buffer.
///           Flushed with Tier 3 on the 15s timer, or immediately on Tier 1 flush.
///           Web equivalent: events added to queue, sent in next 15s cycle.
///
/// Tier 3 — 15s periodic: `enqueue(.tier3)` — collected and flushed every 15s.
///           Web equivalent: setInterval 15s flush + sendBeacon on unload.
///
/// iOS-specific additions:
/// - URLSession background task for app-backgrounding flush
/// - `willTerminate` synchronous flush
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

    /// Fire-and-forget for critical events (purchase, begin_checkout, add_to_cart).
    /// Also drains the Tier 2/3 buffer alongside the critical event.
    func emitImmediate(events: [[String: Any]]) {
        // Drain current buffer alongside the critical event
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

    // MARK: - Background flush (iOS URLSession background task)

    func flushBackground() {
        bufferLock.lock()
        guard !buffer.isEmpty else {
            bufferLock.unlock()
            return
        }
        let toSend = buffer
        buffer.removeAll()
        bufferLock.unlock()

        sendBackground(events: toSend)
    }

    // MARK: - Termination flush (synchronous sendBeacon equivalent)

    func flushImmediate() {
        bufferLock.lock()
        let toSend = buffer
        buffer.removeAll()
        bufferLock.unlock()

        guard !toSend.isEmpty else { return }

        // Synchronous send using semaphore — mirror of sendBeacon on unload
        let semaphore = DispatchSemaphore(value: 0)
        send(events: toSend, completion: { semaphore.signal() })
        semaphore.wait()
    }

    // MARK: - HTTP Send

    private func send(events: [[String: Any]], completion: (() -> Void)? = nil) {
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
    }

    /// Uses URLSession background configuration for app-backgrounded sends.
    /// Mirror of iOS `URLSession` background task pattern.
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

    /// Re-enqueue failed events back to buffer (best-effort retry)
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
