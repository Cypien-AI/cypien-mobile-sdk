package io.cypien.sdk.content

import android.os.Handler
import android.os.Looper
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienTriggerCondition
import io.cypien.sdk.core.CypienTriggerConfig
import io.cypien.sdk.core.CypienTriggerContent
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.trackers.ScrollTracker
import io.cypien.sdk.trackers.TouchTracker

/**
 * Trigger event delivered to developer — popup, banner, toast, bottomSheet, ghostDiv.
 */
data class CypienTriggerEvent(
    val uid: String,
    val type: String,
    val content: CypienTriggerContent
)

/**
 * Manages condition-based trigger evaluation and delivery.
 * Android equivalent of iOS `TriggerManager`.
 *
 * Flow:
 *   1. On screen view → evaluate trigger configs from workspace settings
 *   2. Check conditions (sessionTime, screenView, scrollDepth, inactivity, rageTap, segment, interest)
 *   3. Check display limits (maxShowCount, cooldownHours)
 *   4. If all pass → deliver CypienTriggerEvent via callback
 */
internal class TriggerManager {

    companion object {
        private const val SHOW_COUNT_PREFIX = "cypien_trigger_count_"
        private const val LAST_SHOWN_PREFIX = "cypien_trigger_shown_"
    }

    private val triggerCallbacks = mutableListOf<(CypienTriggerEvent) -> Unit>()
    private val firedThisSession = mutableSetOf<String>()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var isRunning = true
    private val reevaluation = object : Runnable {
        override fun run() {
            if (!isRunning || !requiresClockReevaluation()) return
            reevaluate()
            mainHandler.postDelayed(this, 1_000)
        }
    }

    // MARK: - Callback Registration

    fun onTrigger(callback: (CypienTriggerEvent) -> Unit) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            mainHandler.post { onTrigger(callback) }
            return
        }
        triggerCallbacks.add(callback)
        start()
        CypienSDK.screenManager?.currentScreen?.screen?.let { evaluate(it) }
    }

    // MARK: - Evaluation

    /** Evaluate all trigger configs for the current screen. */
    fun evaluate(forScreen: String) {
        if (CypienSDK.isOptedOut) return
        val triggers = CypienSDK.workspaceSettings.triggers
        if (triggers.isEmpty()) return

        val sessionDuration = CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0

        for (trigger in triggers) {
            if (trigger.uid in firedThisSession) continue
            if (!canShow(trigger)) continue
            if (!evaluateConditions(trigger.conditions, forScreen, sessionDuration)) continue

            val event = CypienTriggerEvent(trigger.uid, trigger.type, trigger.content)
            if (!deliverTrigger(event)) continue

            firedThisSession.add(trigger.uid)
            recordShow(trigger)
            CypienSDK.log("[TriggerManager] Trigger fired: uid=${trigger.uid} type=${trigger.type}")
        }
    }

    /** Reevaluate triggers on scroll/inactivity changes. */
    fun reevaluate(scrollDepth: Double? = null, inactivityMs: Double? = null) {
        if (CypienSDK.isOptedOut) return
        val triggers = CypienSDK.workspaceSettings.triggers
        if (triggers.isEmpty()) return

        val sessionDuration = CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0
        val currentScreen = CypienSDK.screenManager?.currentScreen?.screen ?: ""

        for (trigger in triggers) {
            if (trigger.uid in firedThisSession) continue
            if (!canShow(trigger)) continue

            val hasRelevant = trigger.conditions.any { it.type == "scrollDepth" || it.type == "inactivity" }
            if (!hasRelevant) continue

            if (!evaluateConditions(trigger.conditions, currentScreen, sessionDuration)) continue

            val event = CypienTriggerEvent(trigger.uid, trigger.type, trigger.content)
            if (!deliverTrigger(event)) continue

            firedThisSession.add(trigger.uid)
            recordShow(trigger)
            CypienSDK.log("[TriggerManager] Trigger fired (reevaluate): uid=${trigger.uid} type=${trigger.type}")
        }
    }

    // MARK: - Condition Evaluation

    private fun evaluateConditions(
        conditions: List<CypienTriggerCondition>,
        screenName: String,
        sessionDuration: Double
    ): Boolean {
        if (conditions.isEmpty()) return true

        for (cond in conditions) {
            when (cond.type) {
                "screenView" -> {
                    val pattern = cond.pattern
                    if (!pattern.isNullOrEmpty()) {
                        if (!screenName.lowercase().contains(pattern.lowercase())) return false
                    }
                }
                "sessionTime" -> {
                    cond.gte?.let { if (sessionDuration < it) return false }
                    cond.lte?.let { if (sessionDuration > it) return false }
                }
                "scrollDepth" -> {
                    val scroll = ScrollTracker.currentScrollDepth
                    cond.gte?.let { if (scroll < it) return false }
                    cond.lte?.let { if (scroll > it) return false }
                }
                "inactivity" -> {
                    val idleMs = TouchTracker.timeSinceLastInteraction * 1000
                    cond.gte?.let { if (idleMs < it) return false }
                }
                "rageTap" -> {
                    val rageTaps = TouchTracker.rageTapCount
                    cond.gte?.let { if (rageTaps < it) return false }
                }
                "segmentMatch" -> {
                    val pattern = cond.pattern
                    if (!pattern.isNullOrEmpty()) {
                        val current = ProcessorManager.latestSegmentName() ?: ""
                        if (current != pattern) return false
                    }
                }
                "interestMatch" -> {
                    val pattern = cond.pattern
                    if (!pattern.isNullOrEmpty()) {
                        val current = CypienSDK.interestManager?.effectiveInterest ?: ""
                        val subs = CypienSDK.interestManager?.subInterests ?: emptyList()
                        if (current != pattern && pattern !in subs) return false
                    }
                }
                // Unknown condition type — skip (don't block)
            }
        }
        return true
    }

    // MARK: - Display Limits

    private fun canShow(trigger: CypienTriggerConfig): Boolean {
        val prefs = CypienSDK.storage?.prefs ?: return true

        // Max show count (0 = unlimited)
        if (trigger.maxShowCount > 0) {
            val count = prefs.getInt(SHOW_COUNT_PREFIX + trigger.uid, 0)
            if (count >= trigger.maxShowCount) return false
        }

        // Cooldown hours
        if (trigger.cooldownHours > 0) {
            val lastShown = prefs.getLong(LAST_SHOWN_PREFIX + trigger.uid, 0L)
            if (lastShown > 0) {
                val cooldownMs = trigger.cooldownHours * 3600L * 1000L
                if (System.currentTimeMillis() - lastShown < cooldownMs) return false
            }
        }

        return true
    }

    private fun recordShow(trigger: CypienTriggerConfig) {
        val prefs = CypienSDK.storage?.prefs ?: return
        val countKey = SHOW_COUNT_PREFIX + trigger.uid
        prefs.setInt(countKey, prefs.getInt(countKey, 0) + 1)
        prefs.setLong(LAST_SHOWN_PREFIX + trigger.uid, System.currentTimeMillis())
    }

    // MARK: - Delivery

    private fun deliverTrigger(event: CypienTriggerEvent): Boolean {
        if (triggerCallbacks.isEmpty()) return false
        triggerCallbacks.forEach { it(event) }
        return true
    }

    fun resetForNewSession() {
        firedThisSession.clear()
    }

    fun reset() {
        stop()
        triggerCallbacks.clear()
        firedThisSession.clear()
    }

    fun start() {
        if (triggerCallbacks.isEmpty() || CypienSDK.isOptedOut) return
        isRunning = true
        mainHandler.removeCallbacks(reevaluation)
        if (requiresClockReevaluation()) mainHandler.postDelayed(reevaluation, 1_000)
    }

    fun stop() {
        isRunning = false
        mainHandler.removeCallbacks(reevaluation)
    }

    private fun requiresClockReevaluation(): Boolean =
        CypienSDK.workspaceSettings.triggers.any { trigger ->
            trigger.conditions.any { it.type == "sessionTime" || it.type == "inactivity" }
        }
}
