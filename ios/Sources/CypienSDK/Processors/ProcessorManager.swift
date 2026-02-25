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

    private(set) var latestSegment: CypienSegmentData?
    private(set) var latestPattern: CypienPatternData?
    private(set) var latestBounceRisk: Double = 0.0
    private(set) var latestConversionIntent: Double = 0.0

    private var firedEvents: [String] = []   // GA4 event names accumulated for intent calc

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

    func registerEvent(_ eventName: String) {
        queue.async { [weak self] in
            self?.firedEvents.append(eventName)
        }
    }

    // MARK: - Full processing run

    func runAll() {
        queue.async { [weak self] in
            self?.process()
        }
    }

    private func process() {
        guard let sdk = Optional(CypienSDK.shared), sdk.isInitialized else { return }
        guard let session = sdk.sessionManager?.currentSession else { return }

        // Gather raw data
        let allTouches = TouchTracker.shared.getTracks()
        let allScrolls = ScrollTracker.shared.getTracks()
        let allScreens = sdk.screenManager?.screenHistory ?? []

        // ── Touch move aggregation ──────────────────────────────────────────
        let aggregatedTouches = TouchMoveProcessor.process(allTouches, method: .adaptive)

        // ── Segment scoring ─────────────────────────────────────────────────
        if let existing = latestSegment {
            // Incremental update (EMA) — mirror of updateSegmentScore
            latestSegment = SegmentProcessor.update(
                current: existing,
                screens: allScreens,
                touches: aggregatedTouches,
                scrolls: allScrolls,
                sessionStartTime: session.sessionStart
            )
        } else {
            latestSegment = SegmentProcessor.process(
                screens: allScreens,
                touches: aggregatedTouches,
                scrolls: allScrolls,
                sessionStartTime: session.sessionStart
            )
        }

        // ── Pattern scoring ─────────────────────────────────────────────────
        latestPattern = PatternProcessor.process(aggregatedTouches)

        // ── Bounce risk ─────────────────────────────────────────────────────
        latestBounceRisk = BounceRiskCalculator.calculate(screens: allScreens)

        // ── Conversion intent ────────────────────────────────────────────────
        latestConversionIntent = ConversionIntentCalculator.calculate(
            screens: allScreens,
            events: firedEvents
        )

        log("Processed: segment=\(latestSegment?.dominantSegment.rawValue ?? "—") pattern=\(latestPattern?.dominantPattern.rawValue ?? "—") bounce=\(String(format: "%.2f", latestBounceRisk)) intent=\(String(format: "%.2f", latestConversionIntent))")
    }

    // MARK: - Payload dict (merged into every emit payload)

    func analyticsPayload() -> [String: Any] {
        var dict: [String: Any] = [
            "bounce_risk": latestBounceRisk,
            "conversion_intent": latestConversionIntent,
        ]

        if let seg = latestSegment {
            dict["segment"] = [
                "dominant": seg.dominantSegment.rawValue,
                "detail_oriented": seg.detailOriented,
                "quick_scanner":   seg.quickScanner,
                "simple_visitor":  seg.simpleVisitor,
                "confidence":      seg.confidence,
            ]
        }

        if let pat = latestPattern {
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

    // MARK: - Session reset

    func resetForNewSession() {
        queue.async { [weak self] in
            self?.latestSegment = nil
            self?.latestPattern = nil
            self?.latestBounceRisk = 0.0
            self?.latestConversionIntent = 0.0
            self?.firedEvents.removeAll()
        }
    }

    private func log(_ msg: String) {
        CypienSDK.shared.log("[ProcessorManager] \(msg)")
    }
}
