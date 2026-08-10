import Foundation

/// Orchestrates all processor runs on a background timer.
/// Equivalent of `dataBuilderManager.ts` on web — periodically aggregates
/// touch, scroll, screen data and runs segment + pattern scoring.
///
/// Results are:
///   1. Stored in memory (fast read by Emitter)
///   2. Merged into every emit payload as `segment`, `pattern`, `bounce_risk`, `conversion_intent`
///
/// Runs every 30 seconds (configurable) on a background queue.
internal final class ProcessorManager {

    static let shared = ProcessorManager()
    private init() {}

    // MARK: - State

    private var storedSegment: CypienSegmentData?
    private var storedPattern: CypienPatternData?
    private var storedBounceRisk: Double = 0.0
    private var storedConversionIntent: Double = 0.0
    private var storedCartAbdomen: Double = 0.1

    var latestSegment: CypienSegmentData? { queue.sync { storedSegment } }
    var latestPattern: CypienPatternData? { queue.sync { storedPattern } }
    var latestBounceRisk: Double { queue.sync { storedBounceRisk } }
    var latestConversionIntent: Double { queue.sync { storedConversionIntent } }
    var latestCartAbdomen: Double { queue.sync { storedCartAbdomen } }

    private var firedEvents: [String] = []   // event names accumulated for intent calculation
    private var cartSkus: Set<String> = []   // SKU membership in the current cart

    private var timer: Timer?
    private let queue = DispatchQueue(label: "io.cypien.sdk.processors", qos: .utility)
    private let processInterval: TimeInterval = 30

    // MARK: - Start / Stop

    func start() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.timer = Timer.scheduledTimer(
                withTimeInterval: self.processInterval,
                repeats: true
            ) { [weak self] _ in
                self?.runAll()
            }
        }
        log("ProcessorManager started (interval=\(processInterval)s)")
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Event registration (called by ConversionManager)

    func registerEvent(_ eventName: String, skus: [String] = []) {
        queue.sync {
            firedEvents.append(eventName)
            switch eventName {
            case "add_to_cart":
                cartSkus.formUnion(skus)
            case "remove_from_cart":
                cartSkus.subtract(skus)
            case "view_cart":
                cartSkus = Set(skus)
            case "purchase":
                cartSkus.removeAll()
            default:
                break
            }
        }
    }

    func hasFiredEvent(_ eventName: String) -> Bool {
        queue.sync { firedEvents.contains(eventName) }
    }

    var currentCartSkus: Set<String> { queue.sync { cartSkus } }

    // MARK: - Full processing run

    func runAll() {
        let sdk = Cypien.shared
        guard sdk.isInitialized, let session = sdk.sessionManager?.currentSession else { return }
        let touches = TouchTracker.shared.getTracks()
        let scrolls = ScrollTracker.shared.getTracks()
        let screens = sdk.screenManager?.screenHistory ?? []

        queue.async { [weak self] in
            guard let message = self?.process(
                session: session,
                touches: touches,
                scrolls: scrolls,
                screens: screens
            ) else { return }
            DispatchQueue.global(qos: .utility).async {
                Cypien.shared.log("[ProcessorManager] \(message)")
            }
        }
    }

    private func process(
        session: CypienUserSession,
        touches: [CypienTouchTrack],
        scrolls: [CypienScrollTrack],
        screens: [CypienScreenTrack]
    ) -> String {
        // ── Touch move aggregation ──────────────────────────────────────────
        let aggregatedTouches = TouchMoveProcessor.process(touches, method: .adaptive)

        // ── Segment scoring ─────────────────────────────────────────────────
        if let existing = storedSegment {
            // Incremental update (EMA) — mirror of updateSegmentScore
            storedSegment = SegmentProcessor.update(
                current: existing,
                screens: screens,
                touches: aggregatedTouches,
                scrolls: scrolls,
                sessionStartTime: session.sessionStart
            )
        } else {
            storedSegment = SegmentProcessor.process(
                screens: screens,
                touches: aggregatedTouches,
                scrolls: scrolls,
                sessionStartTime: session.sessionStart
            )
        }

        // ── Pattern scoring ─────────────────────────────────────────────────
        storedPattern = PatternProcessor.process(aggregatedTouches)

        // ── Bounce risk ─────────────────────────────────────────────────────
        storedBounceRisk = BounceRiskCalculator.calculate(screens: screens)

        // ── Conversion intent ────────────────────────────────────────────────
        storedConversionIntent = ConversionIntentCalculator.calculate(
            screens: screens,
            events: firedEvents
        )

        // ── Cart abandonment risk ────────────────────────────────────────────
        let hasPurchase = firedEvents.contains("purchase")
        let cartScreenTimeMs = screens
            .filter { $0.screenType == .cart }
            .compactMap { $0.sessionTimeMS }
            .reduce(0, +)
        storedCartAbdomen = CartAbandonmentCalculator.calculate(
            cartSkus: Array(cartSkus),
            hasPurchase: hasPurchase,
            cartScreenTimeMs: cartScreenTimeMs
        )

        return "Processed: segment=\(storedSegment?.dominantSegment.rawValue ?? "—") pattern=\(storedPattern?.dominantPattern.rawValue ?? "—") bounce=\(String(format: "%.2f", storedBounceRisk)) intent=\(String(format: "%.2f", storedConversionIntent)) cart=\(String(format: "%.2f", storedCartAbdomen))"
    }

    // MARK: - Payload dict (merged into every emit payload)

    func analyticsPayload() -> [String: Any] {
        queue.sync { analyticsPayloadLocked() }
    }

    private func analyticsPayloadLocked() -> [String: Any] {
        var dict: [String: Any] = [
            "bounce_risk": storedBounceRisk,
            "conversion_intent": storedConversionIntent,
            "cart_abdomen": storedCartAbdomen,
        ]

        if let seg = storedSegment {
            dict["segment"] = [
                "dominant": seg.dominantSegment.rawValue,
                "detail_oriented": seg.detailOriented,
                "quick_scanner":   seg.quickScanner,
                "simple_visitor":  seg.simpleVisitor,
                "confidence":      seg.confidence,
            ]
        }

        if let pat = storedPattern {
            dict["pattern"] = [
                "dominant":      pat.dominantPattern.rawValue,
                "f_pattern":     pat.fPattern,
                "z_pattern":     pat.zPattern,
                "layer_cake":    pat.layerCakePattern,
                "spotted":       pat.spottedPattern,
                "marking":       pat.markingPattern,
                "bypassing":     pat.bypassingPattern,
                "confidence":    pat.confidence,
            ]
        }

        return dict
    }

    // MARK: - TrackEventDto-compatible payloads (calculation engine format)

    /// Segment scores in calculation engine `TrackEventDto.segmentScores` format.
    func segmentPayload() -> [String: Any]? {
        queue.sync {
            guard let seg = storedSegment else { return nil }
            return [
                "QUICK_SCANNER": seg.quickScanner,
                "SIMPLE_VISITOR": seg.simpleVisitor,
                "DETAIL_ORIENTED": seg.detailOriented,
                "dominant_segment": seg.dominantSegment.rawValue,
                "confidence": seg.confidence,
                "count": seg.count
            ]
        }
    }

    /// Pattern scores in calculation engine `TrackEventDto.patternScores` format.
    func patternPayload() -> [String: Any]? {
        queue.sync {
            guard let pat = storedPattern else { return nil }
            return [
                "F_PATTERN": pat.fPattern,
                "Z_PATTERN": pat.zPattern,
                "LAYER_CAKE_PATTERN": pat.layerCakePattern,
                "SPOTTED_PATTERN": pat.spottedPattern,
                "MARKING_PATTERN": pat.markingPattern,
                "BYPASSING_PATTERN": pat.bypassingPattern,
                "dominant_pattern": pat.dominantPattern.rawValue,
                "confidence": pat.confidence
            ]
        }
    }

    // MARK: - Segment Override (Phase 4 — UTM override)

    /// Override dominant segment from UTM deep link rules.
    /// Web equivalent: `segmentManager.registerSegmentData({ override_segment })`.
    func setSegmentOverride(_ segment: String) {
        guard let segType = CypienSegment(rawValue: segment) else {
            Cypien.shared.log("[ProcessorManager] Unknown segment override: \(segment)")
            return
        }
        queue.sync {
            let current = storedSegment
            storedSegment = CypienSegmentData(
                detailOriented: current?.detailOriented ?? 0,
                quickScanner: current?.quickScanner ?? 0,
                simpleVisitor: current?.simpleVisitor ?? 0,
                count: max(current?.count ?? 1, 1),
                confidence: 1.0,
                dominantSegment: segType,
                overrideSegment: segType,
                overrideEnd: nil
            )
        }
        Cypien.shared.log("[ProcessorManager] Segment overridden to: \(segment)")
    }

    // MARK: - Session reset

    func resetForNewSession() {
        queue.sync {
            storedSegment = nil
            storedPattern = nil
            storedBounceRisk = 0.0
            storedConversionIntent = 0.0
            storedCartAbdomen = 0.1
            firedEvents.removeAll()
            cartSkus.removeAll()
        }
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[ProcessorManager] \(msg)")
    }
}
