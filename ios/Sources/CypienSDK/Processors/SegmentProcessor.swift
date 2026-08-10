import Foundation

/// Classifies user behavior into one of three segments.
/// Direct port of `segmentProcessor.ts` — identical scoring algorithm.
///
/// Segments:
///   QUICK_SCANNER    — many screens, fast navigation, low scroll, short session
///   DETAIL_ORIENTED  — few screens, long dwell, heavy scroll, high touch activity
///   SIMPLE_VISITOR   — default; fits users that don't match either above
///
/// Input replaces web types:
///   PageTrack[]       → [CypienScreenTrack]
///   MouseEventTrack[] → [CypienTouchTrack]
///   ScrollTrack[]     → [CypienScrollTrack]
internal enum SegmentProcessor {

    // MARK: - Segment rules
    // Mirror of `segmentRules` in constants.ts — identical numbers

    private struct SegmentRules {
        struct Rule {
            let min: Double
            let max: Double
        }

        // QUICK_SCANNER
        static let quickScanner: [String: Rule] = [
            "page_variety_score":       Rule(min: 2,    max: 5),
            "exploration_depth":        Rule(min: 0.5,  max: 2),
            "navigation_efficiency":    Rule(min: 1.2,  max: 2.0),
            "scroll_activity":          Rule(min: 0.3,  max: 0.6),
            "touch_movement":           Rule(min: 0.05, max: 0.2),
            "session_duration":         Rule(min: 10,   max: 180),
            "bounce_rate_threshold":    Rule(min: 0.3,  max: 0.7),
            "std_deviation_factor":     Rule(min: 0,    max: 1.5),
        ]

        // SIMPLE_VISITOR (is_default: true)
        static let simpleVisitor: [String: Rule] = [
            "page_variety_score":       Rule(min: 1,    max: 10),
            "exploration_depth":        Rule(min: 0.1,  max: 10),
            "navigation_efficiency":    Rule(min: 0.1,  max: 3.0),
            "scroll_activity":          Rule(min: 0.1,  max: 2.0),
            "touch_movement":           Rule(min: 0.01, max: 1.0),
            "session_duration":         Rule(min: 5,    max: 1800),
        ]
        static let simpleVisitorIsDefault = true

        // DETAIL_ORIENTED
        static let detailOriented: [String: Rule] = [
            "page_variety_score":       Rule(min: 5,    max: 15),
            "exploration_depth":        Rule(min: 3,    max: 20),
            "navigation_efficiency":    Rule(min: 0.2,  max: 0.8),
            "scroll_activity":          Rule(min: 0.7,  max: 1.0),
            "touch_movement":           Rule(min: 0.4,  max: 1.0),
            "session_duration":         Rule(min: 180,  max: 3600),
            "bounce_rate_threshold":    Rule(min: 0.1,  max: 0.3),
            "std_deviation_factor":     Rule(min: 1.4,  max: 2.0),
        ]
    }

    // MARK: - Metric weights
    // Mirror of `getMetricWeight()` in segmentProcessor.ts

    private static let weights: [String: Double] = [
        "page_variety_score":    0.20,
        "exploration_depth":     0.20,
        "navigation_efficiency": 0.15,
        "scroll_activity":       0.15,
        "touch_movement":        0.10,   // was mouse_movement on web
        "session_duration":      0.15,
        "bounce_rate_threshold": 0.03,
        "std_deviation_factor":  0.02,
    ]

    // MARK: - Public entry point
    // Mirror of `processSegmentScore(pageData, mouseData, scrollData, sessionStartTime)` in segmentProcessor.ts

    static func process(
        screens: [CypienScreenTrack],
        touches: [CypienTouchTrack],
        scrolls: [CypienScrollTrack],
        sessionStartTime: TimeInterval
    ) -> CypienSegmentData {
        let metrics = calculateMetrics(
            screens: screens,
            touches: touches,
            scrolls: scrolls,
            sessionStartTime: sessionStartTime
        )

        let qsScore = calculateSegmentMatch(metrics: metrics, rules: SegmentRules.quickScanner, isDefault: false)
        let svScore = calculateSegmentMatch(metrics: metrics, rules: SegmentRules.simpleVisitor, isDefault: true)
        let doScore = calculateSegmentMatch(metrics: metrics, rules: SegmentRules.detailOriented, isDefault: false)

        // Dominant selection — if scores within 0.1, prefer SIMPLE_VISITOR (mirror of web tie-break)
        var dominant = CypienSegment.simpleVisitor

        let scores: [(CypienSegment, Double)] = [
            (.quickScanner, qsScore),
            (.simpleVisitor, svScore),
            (.detailOriented, doScore),
        ]

        let sorted = scores.sorted { $0.1 > $1.1 }
        let topScore = sorted[0].1
        let runnerUp = sorted.count > 1 ? sorted[1].1 : 0

        if (topScore - runnerUp) >= 0.1 {
            dominant = sorted[0].0
        }
        // else: keep SIMPLE_VISITOR as tie-break default

        // Confidence = gap between top and second / top
        let confidence: Double
        if topScore > 0 {
            confidence = (topScore - runnerUp) / topScore
        } else {
            confidence = 0
        }

        return CypienSegmentData(
            detailOriented: doScore,
            quickScanner:   qsScore,
            simpleVisitor:  svScore,
            count:          screens.count,
            confidence:     (confidence * 100).rounded() / 100,
            dominantSegment: dominant,
            overrideSegment: nil,
            overrideEnd: nil
        )
    }

    // MARK: - Incremental update (EMA)
    // Mirror of `updateSegmentScore(currentScore, newMetrics, alpha)` in segmentProcessor.ts

    static func update(
        current: CypienSegmentData,
        screens: [CypienScreenTrack],
        touches: [CypienTouchTrack],
        scrolls: [CypienScrollTrack],
        sessionStartTime: TimeInterval,
        alpha: Double = 0.3
    ) -> CypienSegmentData {
        let fresh = process(screens: screens, touches: touches, scrolls: scrolls, sessionStartTime: sessionStartTime)

        let qsNew = current.quickScanner   * (1 - alpha) + fresh.quickScanner   * alpha
        let svNew = current.simpleVisitor  * (1 - alpha) + fresh.simpleVisitor  * alpha
        let doNew = current.detailOriented * (1 - alpha) + fresh.detailOriented * alpha

        let sorted: [(CypienSegment, Double)] = [
            (.quickScanner, qsNew), (.simpleVisitor, svNew), (.detailOriented, doNew)
        ].sorted { $0.1 > $1.1 }

        let topScore   = sorted[0].1
        let runnerUp   = sorted.count > 1 ? sorted[1].1 : 0
        let confidence = topScore > 0 ? (topScore - runnerUp) / topScore : 0

        return CypienSegmentData(
            detailOriented: doNew,
            quickScanner:   qsNew,
            simpleVisitor:  svNew,
            count:          current.count + screens.count,
            confidence:     (confidence * 100).rounded() / 100,
            dominantSegment: current.overrideSegment ?? sorted[0].0,
            overrideSegment: current.overrideSegment,
            overrideEnd:     current.overrideEnd
        )
    }

    // MARK: - Metric calculation
    // Mirror of `calculateMetrics()` in segmentProcessor.ts

    private static func calculateMetrics(
        screens: [CypienScreenTrack],
        touches: [CypienTouchTrack],
        scrolls: [CypienScrollTrack],
        sessionStartTime: TimeInterval
    ) -> [String: Double] {
        let currentTime = Date().timeIntervalSince1970 * 1000
        let sessionDuration = (currentTime - sessionStartTime) / 1000  // seconds

        // Page variety score — unique screen names (mirror: uniquePages)
        let uniqueScreens = Double(Set(screens.map { $0.screen }).count)

        // Exploration depth — avg minutes per screen (mirror: avgTimePerPage)
        let avgTimePerScreen = screens.isEmpty ? 0.0
            : (sessionDuration / Double(screens.count)) / 60.0

        // Navigation efficiency — screens per minute (mirror: navigationEfficiency)
        let navEfficiency = sessionDuration > 0
            ? Double(screens.count) / (sessionDuration / 60.0)
            : 0

        // Scroll activity — scroll events per minute (mirror: scrollActivity)
        let totalScrollEvents = scrolls.reduce(0) { $0 + $1.totalScrollEvents }
        let scrollActivity = min(
            sessionDuration > 0 ? Double(totalScrollEvents) / (sessionDuration / 60.0) : 0,
            2.0
        )

        // Touch movement — touch moves per minute (mirror: mouseMovementActivity)
        let touchMoves = touches.filter { $0.type == .touchMove }.count
        let touchMovement = min(
            sessionDuration > 0 ? Double(touchMoves) / (sessionDuration / 60.0) : 0,
            1.0
        )

        // Bounce rate threshold — 1 if only 1 screen (mirror: bounceRateThreshold)
        let bounceRateThreshold = screens.count == 1 ? 1.0 : 0.0

        // Std deviation factor — time consistency across screens (mirror: stdDeviationFactor)
        let pageTimes = screens.map { screen in
            (screen.sessionTimeMS ?? max(0, currentTime - screen.startTime)) / 1000
        }
        let avgTime = pageTimes.isEmpty ? 0 : pageTimes.reduce(0, +) / Double(pageTimes.count)
        let variance = pageTimes.isEmpty ? 0
            : pageTimes.reduce(0) { $0 + pow($1 - avgTime, 2) } / Double(pageTimes.count)
        let stdDevFactor = avgTime > 0 ? sqrt(variance) / avgTime : 0

        return [
            "page_variety_score":    uniqueScreens,
            "exploration_depth":     avgTimePerScreen,
            "navigation_efficiency": navEfficiency,
            "scroll_activity":       scrollActivity,
            "touch_movement":        touchMovement,
            "session_duration":      sessionDuration,
            "bounce_rate_threshold": bounceRateThreshold,
            "std_deviation_factor":  stdDevFactor,
        ]
    }

    // MARK: - Segment match score
    // Mirror of `calculateSegmentMatch()` in segmentProcessor.ts

    private static func calculateSegmentMatch(
        metrics: [String: Double],
        rules: [String: SegmentRules.Rule],
        isDefault: Bool
    ) -> Double {
        let baseScore = isDefault ? 0.5 : 0.0
        var totalScore  = 0.0
        var totalWeight = 0.0

        for (metric, range) in rules {
            let value  = metrics[metric] ?? 0.0
            let weight = weights[metric] ?? 0.1
            let score:  Double

            if value >= range.min && value <= range.max {
                score = 1.0
            } else if value < range.min {
                let dist = (range.min - value) / (range.min == 0 ? 1 : range.min)
                score = max(0, 1 - dist)
            } else {
                let dist = (value - range.max) / (range.max == 0 ? 1 : range.max)
                score = max(0, 1 - dist)
            }

            totalScore  += score * weight
            totalWeight += weight
        }

        let finalScore = totalWeight > 0 ? totalScore / totalWeight : 0
        return min(1.0, finalScore + baseScore)
    }
}
