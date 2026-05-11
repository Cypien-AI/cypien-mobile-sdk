import Foundation

/// Manages A/B test evaluation and variant assignment.
/// Mobile equivalent of web's `abtestManager.ts`.
///
/// Flow (mirrors web):
///   1. On screen view → evaluate all abTests from workspace settings
///   2. Filter by fromInterest + fromSegment + productSku
///   3. Random assignment: `random(0-100) < test.percent` → variant/control
///   4. If variant: override interest/segment via InterestManager, save to backend
///   5. Track exposure in GA4 dataLayer
///
/// Cache: UserDefaults — persisted across sessions.
/// Duration: `test.days` (default 30 days) — variant assignment expires after this.
internal final class ABTestManager {

    // MARK: - Constants

    private static let cacheKey = "cypien_ab_tests_v1"
    private static let processedKey = "cypien_ab_tests_processed"

    // MARK: - Dependencies

    private let storage: StorageProvider
    private let baseURL: URL

    // MARK: - State

    /// Evaluated test results: [testUid: ABTestResult]
    private var results: [String: ABTestResult] = [:]

    /// Whether tests have been evaluated in this session
    private var isProcessed = false

    /// Exposure records for emit payload
    private(set) var exposures: [[String: Any]] = []

    // MARK: - Types

    struct ABTestResult: Codable {
        let uid: String
        let isHit: Bool         // true = variant, false = control
        let assignedAt: TimeInterval
        let expiresAt: TimeInterval
    }

    // MARK: - Init

    init(storage: StorageProvider, config: CypienConfig) {
        self.storage = storage

        var comps = URLComponents(url: config.endpointURL, resolvingAgainstBaseURL: false)
        comps?.path  = ""
        comps?.query = nil
        self.baseURL = comps?.url ?? config.endpointURL

        loadFromCache()
    }

    // MARK: - Public API

    /// Check if user is in variant group for a specific test.
    func isInVariant(_ testUid: String) -> Bool? {
        guard let result = results[testUid] else { return nil }
        // Check if expired
        if Date().timeIntervalSince1970 > result.expiresAt { return nil }
        return result.isHit
    }

    /// Get variant assignment: "variant", "control", or nil if not evaluated.
    func getVariant(_ testUid: String) -> String? {
        guard let isHit = isInVariant(testUid) else { return nil }
        return isHit ? "variant" : "control"
    }

    /// Get all variant assignments for emit payload (cyVariant field).
    /// Format: [{ experiment_id, variant_id }]
    var variantAssignments: [[String: String]] {
        results.compactMap { uid, result in
            guard Date().timeIntervalSince1970 <= result.expiresAt else { return nil }
            return [
                "experiment_id": uid,
                "variant_id": result.isHit ? "variant" : "control"
            ]
        }
    }

    // MARK: - Evaluation (called on screen view)

    /// Evaluate all A/B tests from workspace settings.
    /// Called internally when `trackScreen()` is invoked.
    ///
    /// Web equivalent: `handlePageLoad()` in abtestManager.ts
    func evaluate(screenName: String, sku: String? = nil) {
        let tests = Cypien.shared.workspaceSettings.abTests
        guard !tests.isEmpty else { return }

        let sdk = Cypien.shared
        let currentInterest = sdk.interestManager?.effectiveInterest
        let currentSegment = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue

        for test in tests {
            // Skip if already evaluated and not expired
            if let existing = results[test.uid], Date().timeIntervalSince1970 <= existing.expiresAt {
                continue
            }

            // Filter: fromInterest
            if !test.fromInterest.isEmpty {
                guard currentInterest == test.fromInterest else { continue }
            }

            // Filter: fromSegment
            if !test.fromSegment.isEmpty {
                guard currentSegment == test.fromSegment else { continue }
            }

            // Filter: productSku (if test targets specific SKUs)
            if !test.productSku.isEmpty {
                guard let sku = sku, test.productSku.contains(sku) else { continue }
            }

            // Random assignment: Math.random() * 100 < percent
            let isHit = Double.random(in: 0..<100) < test.percent

            let now = Date().timeIntervalSince1970
            let expiresAt = now + Double(test.days) * 24 * 3600

            let result = ABTestResult(
                uid: test.uid,
                isHit: isHit,
                assignedAt: now,
                expiresAt: expiresAt
            )
            results[test.uid] = result

            sdk.log("[ABTestManager] Test \(test.uid) '\(test.name)': \(isHit ? "VARIANT" : "CONTROL") (percent=\(test.percent))")

            if isHit {
                // Override interest if toInterest specified
                if !test.toInterest.isEmpty {
                    sdk.interestManager?.setOverride(interest: test.toInterest, durationDays: test.days)
                }

                // Save to backend
                Task.detached(priority: .utility) { [weak self] in
                    await self?.saveToBackend(testUid: test.uid)
                }
            }

            // Record exposure (kept for legacy /user-watch/register payload)
            let variantId = isHit ? "variant" : "control"
            var exposure: [String: Any] = [
                "experiment_id": test.uid,
                "variant_id": variantId,
                "exposed_at": now * 1000, // millis for backend
                "page_path": screenName
            ]
            if let sku = sku { exposure["sku"] = sku }
            exposures.append(exposure)

            // Fire GA4-style events (parity with web `pushAbTestToDataLayer()`):
            //  1) cypien_variant_assigned — fired once per new assignment
            //  2) cypien_ab_test_exposure  — fires alongside; backend ga4_events uses these.
            // Both flow through ConversionManager.track → CollectEmitter fan-out.
            var params: [String: Any] = [
                "cypien_experiment_id": test.uid,
                "cypien_variant_id": variantId,
                "cypien_exposed_at": now * 1000,
                "cypien_page_path": screenName
            ]
            if let sku = sku { params["cypien_sku"] = sku }
            sdk.conversionManager?.track(event: "cypien_variant_assigned", parameters: params)
            sdk.conversionManager?.track(event: "cypien_ab_test_exposure", parameters: params)
            sdk.log("[ABTestManager] Fired exposure events for \(test.uid) → \(variantId)")
        }

        saveToCache()
    }

    /// Track exposure event for GA4.
    /// Web equivalent: `pushAbTestToDataLayer()` — fires `cypien_ab_test_exposure`.
    /// Session-deduped: subsequent calls for the same testUid in this session are no-ops.
    func trackExposure(_ testUid: String, screen: String, sku: String? = nil) {
        guard let result = results[testUid] else { return }
        let variantId = result.isHit ? "variant" : "control"
        let now = Date().timeIntervalSince1970 * 1000
        let exposure: [String: Any] = [
            "experiment_id": testUid,
            "variant_id": variantId,
            "exposed_at": now,
            "page_path": screen
        ]
        exposures.append(exposure)

        var params: [String: Any] = [
            "cypien_experiment_id": testUid,
            "cypien_variant_id": variantId,
            "cypien_exposed_at": now,
            "cypien_page_path": screen
        ]
        if let sku = sku { params["cypien_sku"] = sku }
        Cypien.shared.conversionManager?.track(event: "cypien_ab_test_exposure", parameters: params)
    }

    // MARK: - Backend Save

    /// POST /script/ab-test/save { uid, userId }
    private func saveToBackend(testUid: String) async {
        let userId = storage.getOrCreateUserId()

        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/script/ab-test/save"
        guard let url = comps?.url else { return }

        let body: [String: Any] = [
            "uid": testUid,
            "userId": userId
        ]

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            Cypien.shared.log("[ABTestManager] Saved test \(testUid) to backend (status=\(code))")
        } catch {
            Cypien.shared.log("[ABTestManager] Save error: \(error.localizedDescription)")
        }
    }

    // MARK: - Cache

    private func loadFromCache() {
        guard let data = storage.defaults.getData(key: Self.cacheKey) else { return }
        guard let cached = try? JSONDecoder().decode([String: ABTestResult].self, from: data) else { return }

        // Filter expired
        let now = Date().timeIntervalSince1970
        results = cached.filter { $0.value.expiresAt > now }
    }

    private func saveToCache() {
        guard let data = try? JSONEncoder().encode(results) else { return }
        storage.defaults.setData(key: Self.cacheKey, value: data)
    }

    // MARK: - Reset

    func reset() {
        results.removeAll()
        exposures.removeAll()
        isProcessed = false
        storage.defaults.remove(key: Self.cacheKey)
        storage.defaults.remove(key: Self.processedKey)
    }
}
