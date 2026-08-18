package io.cypien.sdk.processors

import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienTouchType
import io.cypien.sdk.trackers.TouchTracker
import io.cypien.sdk.trackers.ScrollTracker
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * Orchestrates all client-side processors on a 30-second background timer.
 * Android mirror of iOS `ProcessorManager.swift` — identical scheduling and payload contract.
 */
internal object ProcessorManager {

    private val executor = Executors.newSingleThreadScheduledExecutor { r ->
        Thread(r, "cypien-processor").also { it.isDaemon = true }
    }
    private var timerFuture: ScheduledFuture<*>? = null

    @Volatile private var lastSegmentData   = io.cypien.sdk.core.CypienSegmentData()
    @Volatile private var lastPatternData   = io.cypien.sdk.core.CypienPatternData()
    @Volatile private var lastBounceRisk    = 0.0
    @Volatile private var lastConvIntent    = 0.0
    @Volatile private var lastCartAbdomen   = 0.1
    @Volatile private var eventHistory      = mutableListOf<String>()
    @Volatile private var cartSkus          = mutableListOf<String>()
    @Volatile private var sessionStartMs    = System.currentTimeMillis()

    // MARK: - Lifecycle

    fun start() {
        sessionStartMs = System.currentTimeMillis()
        timerFuture?.cancel(false)
        timerFuture = executor.scheduleWithFixedDelay(::runAll, 30, 30, TimeUnit.SECONDS)
        CypienSDK.log("[ProcessorManager] Started (30s timer)")
    }

    /** Returns the dominant segment name, or null if no data yet. Used by ContentManager. */
    fun latestSegmentName(): String? {
        val seg = lastSegmentData
        return if (seg.count == 0) null else seg.dominantSegment.name
    }

    /** Override dominant segment from UTM deep link rules. */
    fun setSegmentOverride(segment: String) {
        val segType = try {
            io.cypien.sdk.core.CypienSegment.valueOf(segment)
        } catch (_: Exception) {
            CypienSDK.log("[ProcessorManager] Unknown segment override: $segment")
            return
        }
        val current = lastSegmentData
        lastSegmentData = io.cypien.sdk.core.CypienSegmentData(
            quickScanner = current.quickScanner,
            simpleVisitor = current.simpleVisitor,
            detailOriented = current.detailOriented,
            dominantSegment = segType,
            confidence = 1.0,
            count = maxOf(current.count, 1)
        )
        CypienSDK.log("[ProcessorManager] Segment overridden to: $segment")
    }

    fun resetForNewSession() {
        sessionStartMs  = System.currentTimeMillis()
        lastSegmentData = io.cypien.sdk.core.CypienSegmentData()
        lastPatternData = io.cypien.sdk.core.CypienPatternData()
        lastBounceRisk    = 0.0
        lastConvIntent    = 0.0
        lastCartAbdomen   = 0.1
        synchronized(this) { eventHistory.clear(); cartSkus.clear() }
        CypienSDK.log("[ProcessorManager] Reset for new session")
    }

    fun stop() {
        timerFuture?.cancel(false)
        timerFuture = null
    }

    // MARK: - Event registration

    fun registerEvent(event: String, sku: String? = null) {
        synchronized(this) {
            eventHistory.add(event)
            if (event == "add_to_cart" && sku != null) {
                cartSkus.add(sku)
            }
        }
    }

    fun hasFiredEvent(event: String): Boolean = synchronized(this) { event in eventHistory }

    // MARK: - Analytics payload (merged into every ConversionManager event)

    fun analyticsPayload(): Map<String, Any> {
        val seg = lastSegmentData
        val pat = lastPatternData
        return mapOf(
            // Segment
            "segment_quick_scanner"   to seg.quickScanner,
            "segment_simple_visitor"  to seg.simpleVisitor,
            "segment_detail_oriented" to seg.detailOriented,
            "segment_dominant"        to seg.dominantSegment.name,
            "segment_confidence"      to seg.confidence,
            // Pattern
            "pattern_f"               to pat.fPattern,
            "pattern_z"               to pat.zPattern,
            "pattern_layer_cake"      to pat.layerCakePattern,
            "pattern_spotted"         to pat.spottedPattern,
            "pattern_marking"         to pat.markingPattern,
            "pattern_bypassing"       to pat.bypassingPattern,
            "pattern_dominant"        to pat.dominantPattern.name,
            "pattern_confidence"      to pat.confidence,
            // Risk / intent / cart
            "bounce_risk"             to lastBounceRisk,
            "conversion_intent"       to lastConvIntent,
            "cart_abdomen"            to lastCartAbdomen
        )
    }

    // MARK: - TrackEventDto-compatible payloads (calculation engine format)

    /** Segment scores in calculation engine `TrackEventDto.segmentScores` format. */
    fun segmentPayload(): Map<String, Any>? {
        val seg = lastSegmentData
        if (seg.count == 0) return null
        return mapOf(
            "QUICK_SCANNER"    to seg.quickScanner,
            "SIMPLE_VISITOR"   to seg.simpleVisitor,
            "DETAIL_ORIENTED"  to seg.detailOriented,
            "dominant_segment" to seg.dominantSegment.name,
            "confidence"       to seg.confidence,
            "count"            to seg.count
        )
    }

    /** Pattern scores in calculation engine `TrackEventDto.patternScores` format. */
    fun patternPayload(): Map<String, Any>? {
        val pat = lastPatternData
        if (pat.count == 0) return null
        return mapOf(
            "F_PATTERN"            to pat.fPattern,
            "Z_PATTERN"            to pat.zPattern,
            "LAYER_CAKE_PATTERN"   to pat.layerCakePattern,
            "SPOTTED_PATTERN"      to pat.spottedPattern,
            "MARKING_PATTERN"      to pat.markingPattern,
            "BYPASSING_PATTERN"    to pat.bypassingPattern,
            "dominant_pattern"     to pat.dominantPattern.name,
            "confidence"           to pat.confidence
        )
    }

    // MARK: - Processing cycle

    private fun runAll() {
        try {
            val screenMgr  = CypienSDK.screenManager  ?: return
            val sessionMgr = CypienSDK.sessionManager ?: return

            val screens = screenMgr.screenHistory
            val touches = TouchTracker.getTracks()
            val scrolls = ScrollTracker.getTracks()
            val events  = synchronized(this) { eventHistory.toList() }

            // Segment — incremental update
            val processed = TouchMoveProcessor.process(touches)
            lastSegmentData = if (lastSegmentData.count == 0) {
                SegmentProcessor.process(screens, processed, scrolls, sessionStartMs)
            } else {
                SegmentProcessor.update(lastSegmentData, screens, processed, scrolls, sessionStartMs)
            }

            // Pattern
            lastPatternData = PatternProcessor.process(processed)

            // Risk / intent
            lastBounceRisk  = BounceRiskCalculator.calculate(screens)
            lastConvIntent  = ConversionIntentCalculator.calculate(screens, events)

            CypienSDK.log("[ProcessorManager] Cycle done — segment=${lastSegmentData.dominantSegment} " +
                          "pattern=${lastPatternData.dominantPattern} bounce=$lastBounceRisk intent=$lastConvIntent")
        } catch (e: Exception) {
            CypienSDK.log("[ProcessorManager] Error: ${e.message}")
        }
    }
}
