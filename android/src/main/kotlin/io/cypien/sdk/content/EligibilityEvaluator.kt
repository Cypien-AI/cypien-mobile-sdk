package io.cypien.sdk.content

import io.cypien.sdk.core.CypienDynamicConditions
import io.cypien.sdk.core.CypienDynamicContentRule
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienTriggerCondition
import io.cypien.sdk.core.CypienTriggerConfig
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.trackers.ScrollTracker
import io.cypien.sdk.trackers.TouchTracker

/** Evaluates workspace targeting against one snapshot of runtime state. */
internal class EligibilityEvaluator(
    private val screenName: String,
    private val sessionDuration: Double,
    private val scrollDepth: Double,
    private val inactivityMs: Double,
    private val rageTapCount: Int,
    private val currentInterest: String?,
    private val subInterests: Set<String>,
    private val currentSegment: String?,
    private val hasFiredEvent: (String) -> Boolean,
    private val isInVariant: (String) -> Boolean?
) {
    companion object {
        fun current(forScreen: String) = EligibilityEvaluator(
            screenName = forScreen,
            sessionDuration = CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0,
            scrollDepth = ScrollTracker.currentScrollDepth,
            inactivityMs = TouchTracker.timeSinceLastInteraction * 1000,
            rageTapCount = TouchTracker.rageTapCount,
            currentInterest = CypienSDK.interestManager?.effectiveInterest,
            subInterests = (CypienSDK.interestManager?.subInterests ?: emptyList()).toSet(),
            currentSegment = ProcessorManager.latestSegmentName(),
            hasFiredEvent = ProcessorManager::hasFiredEvent,
            isInVariant = { CypienSDK.abTestManager?.isInVariant(it) }
        )
    }

    fun isEligible(rule: CypienDynamicContentRule): Boolean {
        rule.abTestId?.takeIf { it.isNotEmpty() }?.let { if (isInVariant(it) == true) return false }
        rule.interestId?.takeIf { it.isNotEmpty() }?.let {
            if (currentInterest == null || (currentInterest != it && it !in subInterests)) return false
        }
        return matches(rule.conditions)
    }

    fun isEligible(listing: CypienDynamicListing): Boolean {
        if (!listing.isMobileEnabled) return false
        if (listing.audience?.allSegments != true) {
            val ids = listing.audience?.segmentIds?.takeIf { it.isNotEmpty() }
                ?: listOfNotNull(listing.segmentId)
            if (ids.isNotEmpty()) {
                val matches = currentInterest?.let(ids::contains) == true || ids.any(subInterests::contains)
                val excludes = listing.audience?.mode.equals("exclude", ignoreCase = true)
                if (matches == excludes) return false
            }
        }
        return matches(listing.conditions)
    }

    fun isEligible(trigger: CypienTriggerConfig): Boolean = trigger.conditions.all { condition ->
        when (condition.type) {
            "screenView" -> condition.pattern?.let {
                it.isEmpty() || screenName.contains(it, ignoreCase = true)
            } ?: true
            "sessionTime" -> within(sessionDuration, condition)
            "scrollDepth" -> within(scrollDepth, condition)
            "inactivity" -> condition.gte?.let { inactivityMs >= it } ?: true
            "rageTap" -> condition.gte?.let { rageTapCount >= it } ?: true
            "eventFired" -> condition.pattern?.let { it.isEmpty() || hasFiredEvent(it) } ?: true
            "segmentMatch" -> condition.pattern?.let { it.isEmpty() || currentSegment == it } ?: true
            "interestMatch" -> condition.pattern?.let {
                it.isEmpty() || currentInterest == it || it in subInterests
            } ?: true
            else -> true
        }
    }

    private fun matches(conditions: CypienDynamicConditions?): Boolean {
        conditions ?: return true
        conditions.screenContains?.takeIf { it.isNotEmpty() }?.let {
            if (!screenName.contains(it, ignoreCase = true)) return false
        }
        conditions.screenEquals?.takeIf { it.isNotEmpty() }?.let {
            if (!screenName.equals(it, ignoreCase = true)) return false
        }
        conditions.sessionTimeGte?.let { if (sessionDuration < it) return false }
        conditions.sessionTimeLte?.let { if (sessionDuration > it) return false }
        conditions.scrollDepthGte?.let { if (scrollDepth < it) return false }
        conditions.inactivityMs?.let { if (inactivityMs < it) return false }
        conditions.rageTapCount?.let { if (rageTapCount < it) return false }
        return true
    }

    private fun within(value: Double, condition: CypienTriggerCondition) =
        (condition.gte?.let { value >= it } ?: true) && (condition.lte?.let { value <= it } ?: true)
}
