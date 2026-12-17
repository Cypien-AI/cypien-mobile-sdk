import Foundation

/// Implements the 3-tier backend emit strategy, mirroring `src/emitters/index.ts`.
internal final class Emitter {

    // MARK: - Tier

    enum Tier { case tier2, tier3 }

    // MARK: - State

    private let queue: DurableEventQueue
    private let sendLock = NSLock()
    private var sendInProgress = false
    private var activeTask: URLSessionDataTask?
    private var retryAttempt = 0
    private var retryWorkItem: DispatchWorkItem?

    private var timer: Timer?
    private let config: CypienConfig
    private let enqueueObserver: (([String: Any]) -> Void)?
    private let telemetryEnabled: () -> Bool
    private let flushIntervalProvider: () -> TimeInterval
    private let maxBatchSizeProvider: () -> Int
    private let diagnostics: CypienDiagnostics?

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 10
        return URLSession(configuration: cfg)
    }()

    // MARK: - Init

    init(
        config: CypienConfig,
        storage: StorageProvider = StorageProvider(),
        enqueueObserver: (([String: Any]) -> Void)? = nil,
        telemetryEnabled: @escaping () -> Bool = { true },
        flushIntervalProvider: (() -> TimeInterval)? = nil,
        maxBatchSizeProvider: (() -> Int)? = nil,
        diagnostics: CypienDiagnostics? = nil
    ) {
        self.config = config
        self.queue = DurableEventQueue(storage: storage.defaults)
        self.enqueueObserver = enqueueObserver
        self.telemetryEnabled = telemetryEnabled
        self.flushIntervalProvider = flushIntervalProvider ?? { config.emitInterval }
        self.maxBatchSizeProvider = maxBatchSizeProvider ?? { 50 }
        self.diagnostics = diagnostics
        if queue.evictionCount > 0 { log("Evicted \(queue.evictionCount) expired/capacity event(s) while loading") }
    }

    // MARK: - Timer

    func startPeriodicEmit() {
        timer?.invalidate()
        timer = nil
        retryWorkItem?.cancel()
        retryWorkItem = nil
        DispatchQueue.main.async { [weak self] in
            guard let self, self.telemetryEnabled() else { return }
            let interval = max(1.0, self.flushIntervalProvider())
            self.timer = Timer.scheduledTimer(
                withTimeInterval: interval,
                repeats: true
            ) { [weak self] _ in
                self?.flushBuffer()
            }
        }
    }

    func stopPeriodicEmit() {
        timer?.invalidate()
        timer = nil
        retryWorkItem?.cancel()
        retryWorkItem = nil
        sendLock.lock()
        let task = activeTask
        sendLock.unlock()
        task?.cancel()
    }

    // MARK: - Enqueue

    func enqueue(_ event: [String: Any], tier: Tier) {
        guard telemetryEnabled() else { return }
        guard let canonical = canonicalEvent(event) else {
            log("Dropped invalid event before persistence")
            return
        }
        let evicted = queue.append([canonical])
        if evicted > 0 { log("Evicted \(evicted) queued event(s)") }
        enqueueObserver?(canonical)
    }

    // MARK: - Tier 1: Immediate

    func emitImmediate(events: [[String: Any]]) {
        guard telemetryEnabled() else { return }
        let canonical = events.compactMap(canonicalEvent)
        let evicted = queue.append(canonical)
        if evicted > 0 { log("Evicted \(evicted) queued event(s)") }
        flushBuffer()
    }

    // MARK: - Tier 2/3: Periodic flush

    func flushBuffer(completion: (() -> Void)? = nil) {
        guard telemetryEnabled() else {
            completion?()
            return
        }
        startSend(completion: completion)
    }

    // MARK: - Background flush

    func flushBackground() {
        flushBuffer()
    }

    // MARK: - Termination flush (bounded synchronous sendBeacon equivalent)

    func flushImmediate(timeout: TimeInterval = 2.0) {
        let semaphore = DispatchSemaphore(value: 0)
        flushBuffer(completion: { semaphore.signal() })
        _ = semaphore.wait(timeout: .now() + timeout)
    }

    func clearQueue() { queue.clear() }

    // MARK: - HTTP Send

    private func startSend(completion: (() -> Void)? = nil) {
        guard telemetryEnabled() else {
            completion?()
            return
        }
        sendLock.lock()
        guard !sendInProgress else {
            sendLock.unlock()
            completion?()
            return
        }
        sendInProgress = true
        sendLock.unlock()

        let batchLimit = max(1, maxBatchSizeProvider())
        var events = queue.batch(maxEvents: batchLimit) { [weak self] candidate in self?.bodyBytes(events: candidate) }
        while events.isEmpty, let oversized = queue.events.first {
            queue.remove(events: [oversized])
            log("Removed queued event that exceeds the 256 KiB batch limit")
            events = queue.batch(maxEvents: batchLimit) { [weak self] candidate in self?.bodyBytes(events: candidate) }
        }
        guard !events.isEmpty else {
            finishSend()
            completion?()
            return
        }

        send(events: events) { [weak self] shouldRetry, retryAfter in
            guard let self else { completion?(); return }
            if shouldRetry {
                self.scheduleRetry(after: retryAfter)
                self.finishSend()
                completion?()
            } else {
                self.retryAttempt = 0
                self.finishSend()
                self.startSend(completion: completion)
            }
        }
    }

    private func send(
        events: [[String: Any]],
        completion: @escaping (Bool, TimeInterval?) -> Void
    ) {
        guard !events.isEmpty else { completion(false, nil); return }

        let eventNames = events.compactMap { ($0["event_name"] ?? $0["event"]) as? String }.joined(separator: ", ")
        log("📤 Sending \(events.count) event(s) [\(eventNames)]")

        guard let request = buildRequest(events: events) else {
            log("Could not encode queued events; retaining them")
            completion(true, nil)
            return
        }

        log("📤 Backend POST → \(request.url?.absoluteString ?? "?")")
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            if (error as? URLError)?.code == .cancelled {
                completion(false, nil)
            } else if let error = error {
                self?.log("❌ Backend send failed: \(error.localizedDescription)")
                self?.diagnostics?.report(
                    module: "emitter",
                    severity: .error,
                    errorCode: "COLLECT_NETWORK_ERROR",
                    message: "Collect batch failed: \(error.localizedDescription)"
                )
                completion(true, nil)
            } else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200...299).contains(status) {
                    if self?.applyResponse(data: data, events: events, request: request) == true {
                        self?.log("✅ Backend response HTTP \(status) — \(events.count) event(s)")
                        completion(false, nil)
                    } else {
                        self?.log("❌ Invalid backend result — retaining queued events")
                        self?.diagnostics?.report(
                            module: "emitter",
                            severity: .warn,
                            errorCode: "COLLECT_INVALID_RESPONSE",
                            message: "Collect batch returned HTTP \(status) with invalid response payload"
                        )
                        completion(true, nil)
                    }
                } else {
                    self?.log("❌ Backend response HTTP \(status) — retaining queued events")
                    self?.diagnostics?.report(
                        module: "emitter",
                        severity: status >= 500 ? .error : .warn,
                        errorCode: "COLLECT_HTTP_\(status)",
                        message: "Collect batch failed with HTTP \(status)"
                    )
                    completion(true, self?.retryAfter(response: response))
                }
            }
        }
        sendLock.lock()
        guard telemetryEnabled() else {
            sendLock.unlock()
            completion(false, nil)
            return
        }
        activeTask = task
        sendLock.unlock()
        task.resume()
    }

    internal func buildRequest(events: [[String: Any]]) -> URLRequest? {
        guard !events.isEmpty else { return nil }
        let canonicalEvents = events.compactMap(canonicalEvent)
        guard canonicalEvents.count == events.count else { return nil }

        let first = canonicalEvents[0]
        let batchId = UUID().uuidString
        let requestId = UUID().uuidString
        let sentAt = Int64(Date().timeIntervalSince1970 * 1000)

        let platform = first["platform"] as? String ?? "ios"
        let anonymousId = first["anonymous_id"] as? String ?? ""
        let appVersion = first["app_version"] as? String ?? "unknown"
        let appBuild = first["app_build"] as? String ?? "unknown"
        let sdkVersion = first["sdk_version"] as? String ?? "2.0.0"
        let osVersion = first["os_version"] as? String ?? DeviceTracker.shared.deviceTrack.osVersion
        let deviceModel = first["device_model"] as? String ?? DeviceTracker.shared.deviceTrack.model
        let sessionId = first["session_id"] as? String ?? ""

        var sessionContext: [String: Any] = [
            "platform": platform,
            "session_id": sessionId,
            "client_id": anonymousId,
            "anonymous_id": anonymousId,
            "app_version": appVersion,
            "app_build": appBuild,
            "sdk_version": sdkVersion,
            "os_version": osVersion,
            "device_model": deviceModel,
        ]
        if let sessionNumber = first["session_number"] {
            sessionContext["session_number"] = sessionNumber
        }

        let wireEvents: [[String: Any]] = canonicalEvents.map { ev in
            var params = (ev["properties"] as? [String: Any]) ?? [:]
            params["session_id"] = ev["session_id"]
            params["app_version"] = ev["app_version"]
            params["app_build"] = ev["app_build"]
            params["sdk_version"] = ev["sdk_version"]
            if let v = ev["os_version"] { params["os_version"] = v }
            if let v = ev["device_model"] { params["device_model"] = v }
            if let v = ev["session_number"] { params["session_number"] = v }
            if let v = ev["engagement_time_msec"] { params["engagement_time_msec"] = v }
            if let v = ev["screen_name"], params["screen_name"] == nil { params["screen_name"] = v }
            if let v = ev["screen_class"], params["screen_class"] == nil { params["screen_class"] = v }

            let timestampMicros: String = {
                if let micros = ev["timestamp_micros"] as? String, !micros.isEmpty { return micros }
                if let occurredAt = ev["occurred_at"] as? String,
                   let date = ISO8601DateFormatter().date(from: occurredAt) {
                    return String(Int64(date.timeIntervalSince1970 * 1_000_000))
                }
                return String(sentAt * 1000)
            }()

            var wire: [String: Any] = [
                "eventId": ev["event_id"] as? String ?? "",
                "name": ev["event_name"] as? String ?? "",
                "timestampMicros": timestampMicros,
                "params": PropertySanitizer.sanitize(params),
            ]
            if let userProps = ev["user_properties"] as? [String: Any], !userProps.isEmpty {
                wire["userProperties"] = PropertySanitizer.sanitize(userProps)
            }
            return wire
        }

        var body: [String: Any] = [
            "batchId": batchId,
            "clientId": anonymousId,
            "anonymousId": anonymousId,
            "platform": platform,
            "appVersion": appVersion,
            "appBuild": appBuild,
            "sdkVersion": sdkVersion,
            "osVersion": osVersion,
            "deviceModel": deviceModel,
            "request_id": requestId,
            "sent_at": sentAt,
            "sessionContext": sessionContext,
            "events": wireEvents,
        ]
        if let wsInt = Int(config.workspaceId) {
            body["workspaceId"] = wsInt
        } else if !config.workspaceId.isEmpty {
            body["workspaceId"] = config.workspaceId
        }
        if let userId = first["user_id"] as? String, !userId.isEmpty {
            body["userId"] = userId
        }

        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }

        var request = URLRequest(url: config.endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("mobile_sdk", forHTTPHeaderField: "X-Cypien-Client")
        if !config.apiKey.isEmpty {
            request.setValue(config.apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            request.setValue(bundleId, forHTTPHeaderField: "X-Cypien-App-Id")
        }
        request.httpBody = data
        return request
    }

    private func bodyBytes(events: [[String: Any]]) -> Int? {
        guard let request = buildRequest(events: events), let body = request.httpBody else { return nil }
        return body.count
    }

    private func finishSend() {
        sendLock.lock()
        sendInProgress = false
        activeTask = nil
        sendLock.unlock()
    }

    private func scheduleRetry(after serverDelay: TimeInterval?) {
        retryAttempt += 1
        let delay = serverDelay ?? RetryPolicy.delay(attempt: retryAttempt)
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.startSend() }
        retryWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    internal func applyResponse(
        data: Data?,
        events: [[String: Any]],
        request: URLRequest
    ) -> Bool {
        guard
            let data,
            let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let responseBatchId = body["batchId"] as? String,
            let requestBody = request.httpBody,
            let requestJSON = try? JSONSerialization.jsonObject(with: requestBody) as? [String: Any],
            let batchId = requestJSON["batchId"] as? String,
            responseBatchId == batchId,
            let results = body["results"] as? [[String: Any]],
            results.count == events.count
        else { return false }

        let eventKeys = Set(events.map(DurableEventQueue.key(for:)))
        var seen = Set<String>()
        var removable: [[String: Any]] = []
        var counts = ["accepted": 0, "duplicate": 0, "rejected": 0, "retryable": 0]
        for result in results {
            guard
                let eventId = result["eventId"] as? String,
                let status = result["status"] as? String,
                ["accepted", "duplicate", "rejected", "retryable"].contains(status),
                let event = events.first(where: { $0["event_id"] as? String == eventId }),
                eventKeys.contains(DurableEventQueue.key(for: event)),
                seen.insert(eventId).inserted
            else { return false }
            counts[status, default: 0] += 1
            if status != "retryable" { removable.append(event) }
        }

        let responseCounts = ["accepted", "duplicate", "rejected", "retryable"].map { body[$0] as? Int }
        let receivedCounts = responseCounts.compactMap({ $0 })
        let expectedCounts = [counts["accepted"]!, counts["duplicate"]!, counts["rejected"]!, counts["retryable"]!]
        guard responseCounts.allSatisfy({ $0 != nil }), receivedCounts.reduce(0, +) == events.count,
              receivedCounts == expectedCounts
        else { return false }

        queue.remove(events: removable)
        if counts["rejected"]! > 0 { log("Removed \(counts["rejected"]!) permanently rejected event(s)") }
        return true
    }

    internal func queuedEventCount() -> Int { queue.count }

    private func retryAfter(response: URLResponse?) -> TimeInterval? {
        guard let value = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After") else { return nil }
        if let seconds = TimeInterval(value.trimmingCharacters(in: .whitespacesAndNewlines)), seconds >= 0 {
            return min(max(seconds, 1), RetryPolicy.maxDelay)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: value) else { return nil }
        return min(max(date.timeIntervalSinceNow, 1), RetryPolicy.maxDelay)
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
            let properties = (event["properties"] as? [String: Any]).map(PropertySanitizer.sanitize)
        else { return nil }

        var canonical: [String: Any] = [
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
        if let userId = event["user_id"] as? String { canonical["user_id"] = userId }
        if let timestampMicros = event["timestamp_micros"] as? String { canonical["timestamp_micros"] = timestampMicros }
        if let osVersion = event["os_version"] as? String { canonical["os_version"] = osVersion }
        if let deviceModel = event["device_model"] as? String { canonical["device_model"] = deviceModel }
        if let screenName = event["screen_name"] as? String { canonical["screen_name"] = screenName }
        if let screenClass = event["screen_class"] as? String { canonical["screen_class"] = screenClass }
        if let sessionNumber = event["session_number"] { canonical["session_number"] = sessionNumber }
        if let engagementTime = event["engagement_time_msec"] { canonical["engagement_time_msec"] = engagementTime }
        if let userProps = event["user_properties"] as? [String: Any] {
            canonical["user_properties"] = PropertySanitizer.sanitize(userProps)
        }
        return canonical
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[Emitter] \(msg)")
    }
}

internal enum RetryPolicy {
    static let maxDelay: TimeInterval = 5 * 60

    static func delay(attempt: Int, random: Double = Double.random(in: 0...1)) -> TimeInterval {
        let exponent = min(max(attempt - 1, 0), 9)
        let base = min(maxDelay, pow(2, Double(exponent)))
        return min(maxDelay, max(1, base == 1 ? 1 : 1 + (base - 1) * min(max(random, 0), 1)))
    }
}
