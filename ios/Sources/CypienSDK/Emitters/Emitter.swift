import Foundation

/// Implements the 3-tier backend emit strategy, mirroring `src/emitters/index.ts`.
internal final class Emitter {

    // MARK: - Tier

    enum Tier { case tier2, tier3 }

    // MARK: - State

    private var buffer: [[String: Any]] = []
    private let bufferLock = NSLock()

    private var timer: Timer?
    private let config: CypienConfig
    private let enqueueObserver: (([String: Any]) -> Void)?

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    // MARK: - Init

    init(
        config: CypienConfig,
        enqueueObserver: (([String: Any]) -> Void)? = nil
    ) {
        self.config = config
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

        sendBackground(events: toSend)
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

        let eventNames = events.compactMap { ($0["event_name"] ?? $0["event"]) as? String }.joined(separator: ", ")
        log("📤 Sending \(events.count) event(s) [\(eventNames)]")

        guard let request = buildRequest(events: events) else {
            requeue(events: events)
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
                if (200...299).contains(status) {
                    self?.log("✅ Backend response HTTP \(status) — \(events.count) event(s)")
                } else {
                    self?.log("❌ Backend response HTTP \(status) — re-queuing")
                    self?.requeue(events: events)
                }
            }
            completion?()
        }
        task.resume()
    }

    private func sendBackground(events: [[String: Any]]) {
        guard let request = buildRequest(events: events) else {
            requeue(events: events)
            return
        }

        let bgConfig = URLSessionConfiguration.background(
            withIdentifier: "io.cypien.sdk.bg.\(UUID().uuidString)"
        )
        bgConfig.isDiscretionary = false
        bgConfig.sessionSendsLaunchEvents = true

        let bgSession = URLSession(configuration: bgConfig)
        bgSession.uploadTask(with: request, from: request.httpBody ?? Data()).resume()
        log("Background send: \(events.count) event(s)")
    }

    internal func buildRequest(events: [[String: Any]]) -> URLRequest? {
        guard !events.isEmpty else { return nil }
        let canonicalEvents = events.compactMap(canonicalEvent)
        guard canonicalEvents.count == events.count else { return nil }

        let body: [String: Any] = [
            "protocolVersion": 3,
            "batchId": UUID().uuidString,
            "events": canonicalEvents,
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: config.endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("mobile_sdk", forHTTPHeaderField: "X-Cypien-Client")
        if !config.apiKey.isEmpty {
            request.setValue(config.apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        request.httpBody = data
        return request
    }

    private func canonicalEvent(_ event: [String: Any]) -> [String: Any]? {
        guard
            let eventId = event["event_id"] as? String,
            let eventName = event["event_name"] as? String,
            let occurredAt = event["occurred_at"] as? String,
            let sessionId = event["session_id"] as? String,
            let anonymousId = event["anonymous_id"] as? String,
            let platform = event["platform"] as? String,
            let appVersion = event["app_version"] as? String,
            let appBuild = event["app_build"] as? String,
            let sdkVersion = event["sdk_version"] as? String,
            let properties = event["properties"] as? [String: Any]
        else { return nil }

        return [
            "event_id": eventId,
            "event_name": eventName,
            "occurred_at": occurredAt,
            "session_id": sessionId,
            "anonymous_id": anonymousId,
            "platform": platform,
            "app_version": appVersion,
            "app_build": appBuild,
            "sdk_version": sdkVersion,
            "properties": properties,
        ]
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
