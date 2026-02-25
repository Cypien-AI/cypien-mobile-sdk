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
    @Volatile private var eventHistory      = mutableListOf<String>()
    @Volatile private var sessionStartMs    = System.currentTimeMillis()

    // MARK: - Lifecycle

    fun start() {
        sessionStartMs = System.currentTimeMillis()
        timerFuture?.cancel(false)
        timerFuture = executor.scheduleAtFixedRate(::runAll, 30, 30, TimeUnit.SECONDS)
        CypienSDK.log("[ProcessorManager] Started (30s timer)")
    }

    fun resetForNewSession() {
        sessionStartMs  = System.currentTimeMillis()
        lastSegmentData = io.cypien.sdk.core.CypienSegmentData()
        lastPatternData = io.cypien.sdk.core.CypienPatternData()
        lastBounceRisk  = 0.0
        lastConvIntent  = 0.0
        synchronized(this) { eventHistory.clear() }
        CypienSDK.log("[ProcessorManager] Reset for new session")
    }

    fun stop() {
        timerFuture?.cancel(false)
        timerFuture = null
    }

    // MARK: - Event registration

    fun registerEvent(event: String) {
        synchronized(this) { eventHistory.add(event) }
    }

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
            // Risk / intent
            "bounce_risk"             to lastBounceRisk,
            "conversion_intent"       to lastConvIntent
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
