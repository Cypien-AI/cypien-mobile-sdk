import Foundation
import Network

/// Sends GA4-style events to `POST {collectBaseURL}/script/collect`.
///
/// Parity goal: mirror `cypien-cro-client-script/src/trackers/collectTracker.ts` so the
/// backend's `ga4_events` ingest treats web and mobile rows identically.
///
/// Key guarantees (data-loss is unacceptable per product requirements):
/// - Each `enqueue` is persisted to disk via `CollectQueue` before being buffered.
/// - Lifecycle flush on background / terminate (caller wires `UIApplication.beginBackgroundTask`).
/// - Retry with exponential backoff on network / 5xx; 4xx responses are ack'd (terminal).
/// - Reachability-driven flush via `NWPathMonitor`.
/// - Server dedups by `eventId` so retries do not create duplicates.
internal final class CollectEmitter {

    static let shared = CollectEmitter()
    private init() {}

    // MARK: - Config

    private let batchMax = 20
    private let batchIntervalSeconds: TimeInterval = 2.0
    private let maxRetries = 3

    // MARK: - State

    private var config: CypienConfig?
    private var clientId: String = ""
    private var userIdOverride: String?
    private var userProperties: [String: CollectValue] = [:]

    private let queue = CollectQueue()
    private let serial = DispatchQueue(label: "io.cypien.sdk.collect.emitter")
    private var batchTimer: DispatchSourceTimer?
    private var pathMonitor: NWPathMonitor?
    private var isReachable: Bool = true

    private var lastEventAt: Date?
    private var eventCounter: Int = 0
    private var sessionIdAtLastEvent: String?
    private(set) var landingScreen: String?

    private var isFlushing = false

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }()

    // MARK: - Lifecycle

    func start(config: CypienConfig, clientId: String) {
        serial.async { [weak self] in
            guard let self = self else { return }
            self.config = config
            self.clientId = clientId
            self.startTimerLocked()
            self.startPathMonitorLocked()
            self.log("started — endpoint=\(self.endpoint?.absoluteString ?? "?") pending=\(self.queue.count)")
            // Drain any pending events from previous launches
            if self.queue.count > 0 {
                self.flushLocked(reason: "startup")
            }
        }
    }

    func setUserId(_ userId: String?) {
        serial.async { [weak self] in self?.userIdOverride = userId }
    }

    func setUserProperties(_ props: [String: Any]) {
        serial.async { [weak self] in
            guard let self = self else { return }
            for (k, v) in props { self.userProperties[k] = CollectValue(v) }
        }
    }

    func setLandingScreen(_ screen: String?) {
        serial.async { [weak self] in
            guard let self = self else { return }
            if self.landingScreen == nil { self.landingScreen = screen }
        }
    }

    /// Called from `SessionManager` when a new session begins — resets per-session counters
    /// and clears landing screen so the next `screen_view` sets it.
    func onNewSession() {
        serial.async { [weak self] in
            guard let self = self else { return }
            self.lastEventAt = nil
            self.eventCounter = 0
            self.landingScreen = nil
            self.sessionIdAtLastEvent = nil
        }
    }

    // MARK: - Enqueue

    /// Enqueue a single event. `rawParams` come from `ConversionManager.buildPayload`
    /// (already includes screen_name, session_id, session_number, items, etc.).
    func enqueue(eventName: String, rawParams: [String: Any], userProperties extraUserProps: [String: Any]? = nil) {
        // Skip if SDK is mid-init
        serial.async { [weak self] in
            guard let self = self else { return }
            guard let config = self.config, config.collectEnabled else { return }
            guard !self.clientId.isEmpty else { return }

            // Compute engagement_time_msec (web: clamp to 30s)
            let now = Date()
            let engagementMs: Int
            if let last = self.lastEventAt {
                let delta = now.timeIntervalSince(last) * 1000
                engagementMs = min(max(Int(delta), 0), 30_000)
            } else {
                engagementMs = 0
            }
            self.lastEventAt = now
            self.eventCounter += 1

            // Track landing screen the first time we see a screen_view in this session
            if self.landingScreen == nil,
               eventName == "screen_view",
               let sname = rawParams["screen_name"] as? String, !sname.isEmpty {
                self.landingScreen = sname
            }

            let workspaceIdStr = config.workspaceId
            let params = CollectParamBuilder.build(
                eventName: eventName,
                rawParams: rawParams,
                clientId: self.clientId,
                workspaceId: workspaceIdStr,
                engagementTimeMsec: engagementMs,
                eventCount: self.eventCounter,
                landingScreen: self.landingScreen
            )

            let sanitized = CollectParamSanitizer.sanitize(params)

            // Merge user properties (stored + per-call)
            var mergedUserProps: [String: CollectValue] = self.userProperties
            if let extra = extraUserProps {
                for (k, v) in extra { mergedUserProps[k] = CollectValue(v) }
            }
            let userPropsOut: [String: CollectValue]? = mergedUserProps.isEmpty ? nil : mergedUserProps

            let evt = CollectEvent(
                eventId: UUID().uuidString,
                name: eventName,
                timestampMicros: String(Int64(now.timeIntervalSince1970 * 1_000_000)),
                params: sanitized.toCollectValue(),
                userProperties: userPropsOut
            )

            self.queue.append(evt)

            if self.queue.count >= self.batchMax {
                self.flushLocked(reason: "batchFull")
            }
        }
    }

    // MARK: - Flush

    /// Force flush from outside (e.g. lifecycle hooks).
    func flush(reason: String) {
        serial.async { [weak self] in
            self?.flushLocked(reason: reason)
        }
    }

    /// Synchronous flush — used on app terminate. Blocks up to 5s waiting for the
    /// in-flight request to finish so events don't get lost mid-send.
    func flushSync(timeout: TimeInterval = 5.0) {
        let semaphore = DispatchSemaphore(value: 0)
        serial.async { [weak self] in
            self?.flushLocked(reason: "terminate", completion: { semaphore.signal() })
        }
        _ = semaphore.wait(timeout: .now() + timeout)
    }

    private func flushLocked(reason: String, completion: (() -> Void)? = nil) {
        guard let config = config, config.collectEnabled else { completion?(); return }
        guard isReachable else {
            log("flush(\(reason)) skipped — offline (\(queue.count) pending)")
            completion?()
            return
        }
        guard !isFlushing else { completion?(); return }

        let batch = queue.peek(max: batchMax)
        guard !batch.isEmpty else { completion?(); return }

        isFlushing = true
        send(batch: batch, attempt: 0) { [weak self] success in
            guard let self = self else { completion?(); return }
            self.serial.async {
                if success {
                    self.queue.ack(batch)
                    self.log("✅ flush(\(reason)) sent=\(batch.count) remaining=\(self.queue.count)")
                }
                self.isFlushing = false
                if success && self.queue.count > 0 {
                    self.flushLocked(reason: "drain", completion: completion)
                } else {
                    completion?()
                }
            }
        }
    }

    // MARK: - HTTP send

    private func send(batch: [CollectEvent], attempt: Int, completion: @escaping (Bool) -> Void) {
        guard let config = config, let url = endpoint else { completion(false); return }
        guard let workspaceIdInt = Int(config.workspaceId) else {
            log("❌ workspaceId is not numeric: '\(config.workspaceId)' — dropping batch")
            completion(true) // ack (terminal — never recoverable)
            return
        }

        let payload = CollectBatch(
            workspaceId: workspaceIdInt,
            clientId: clientId,
            userId: userIdOverride ?? Cypien.shared.storage?.getUserId(),
            events: batch
        )

        guard let body = try? JSONEncoder().encode(payload) else {
            log("❌ failed to encode batch — dropping")
            completion(true)
            return
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        if let bodyStr = String(data: body, encoding: .utf8) {
            log("📦 payload: \(bodyStr)")
        }
        log("📤 POST \(url.absoluteString) batch=\(batch.count) attempt=\(attempt + 1)")

        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self = self else { completion(false); return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let error = error {
                self.log("❌ network error: \(error.localizedDescription) attempt=\(attempt + 1)")
                self.scheduleRetry(batch: batch, attempt: attempt, completion: completion)
                return
            }
            if (200..<300).contains(status) {
                let bodyStr = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                self.log("✅ HTTP \(status) — batch=\(batch.count) accepted response=\(bodyStr)")
                completion(true)
                return
            }
            if (400..<500).contains(status) {
                self.log("⚠️ HTTP \(status) — terminal (ack'd to avoid loop)")
                completion(true) // ack — retry won't help
                return
            }
            self.log("❌ HTTP \(status) attempt=\(attempt + 1)")
            self.scheduleRetry(batch: batch, attempt: attempt, completion: completion)
        }
        task.resume()
    }

    private func scheduleRetry(batch: [CollectEvent], attempt: Int, completion: @escaping (Bool) -> Void) {
        if attempt + 1 >= maxRetries {
            log("⏸️ retries exhausted — leaving \(batch.count) event(s) on disk for next flush")
            completion(false)
            return
        }
        let delay = pow(4.0, Double(attempt)) // 1s, 4s, 16s
        serial.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.send(batch: batch, attempt: attempt + 1, completion: completion)
        }
    }

    private var endpoint: URL? {
        guard let base = config?.collectBaseURL else { return nil }
        return base.appendingPathComponent("/collect")
    }

    // MARK: - Timer

    private func startTimerLocked() {
        batchTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: serial)
        t.schedule(deadline: .now() + batchIntervalSeconds, repeating: batchIntervalSeconds)
        t.setEventHandler { [weak self] in
            self?.flushLocked(reason: "timer")
        }
        t.resume()
        batchTimer = t
    }

    // MARK: - Reachability

    private func startPathMonitorLocked() {
        pathMonitor?.cancel()
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            guard let self = self else { return }
            let nowReachable = path.status == .satisfied
            self.serial.async {
                let wasReachable = self.isReachable
                self.isReachable = nowReachable
                if nowReachable && !wasReachable {
                    self.log("🌐 reachable again — forcing flush")
                    self.flushLocked(reason: "reachability")
                }
            }
        }
        m.start(queue: serial)
        pathMonitor = m
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[CollectEmitter] \(msg)")
    }
}
