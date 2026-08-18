package io.cypien.sdk.content

import io.cypien.sdk.core.CypienDynamicContentPayload
import io.cypien.sdk.core.CypienDynamicContentRule
import io.cypien.sdk.core.CypienDynamicConditions
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.trackers.ScrollTracker
import io.cypien.sdk.trackers.TouchTracker

/**
 * Dynamic content action — delivered to developer via callback.
 * Mobile equivalent of web's ELEMENT_SWAP/ADD/REMOVE/REPLACE.
 */
sealed class CypienDynamicAction {
    data class Show(val tag: String, val content: CypienDynamicContentPayload?) : CypienDynamicAction()
    data class Hide(val tag: String) : CypienDynamicAction()
    data class Replace(val tag: String, val content: CypienDynamicContentPayload?) : CypienDynamicAction()
}

/**
 * Manages dynamic content evaluation and action delivery.
 * Android equivalent of iOS `DynamicContentManager`.
 *
 * Evaluates conditions from workspace dynamicContents rules,
 * produces show/hide/replace decisions, delivers via callbacks.
 */
internal class DynamicContentManager {

    private val actionCallbacks = mutableListOf<(CypienDynamicAction) -> Unit>()
    private val listingCallbacks = mutableListOf<(CypienDynamicListing) -> Unit>()
    private val firedRules = mutableSetOf<String>()
    private val firedListings = mutableSetOf<String>()

    // MARK: - Callback Registration

    fun onAction(callback: (CypienDynamicAction) -> Unit) {
        actionCallbacks.add(callback)
    }

    fun onListing(callback: (CypienDynamicListing) -> Unit) {
        listingCallbacks.add(callback)
    }

    // MARK: - Evaluation

    fun evaluate(forScreen: String) {
        val rules = CypienSDK.workspaceSettings.dynamicContents
        val listings = CypienSDK.workspaceSettings.dynamicListings
        if (rules.isEmpty() && listings.isEmpty()) return

        val currentInterest = CypienSDK.interestManager?.effectiveInterest
        val subInterests = CypienSDK.interestManager?.subInterests ?: emptyList()
        val sessionDuration = CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0

        for (rule in rules) {
            if (rule.uid in firedRules) continue

            // A/B test filtering
            val abTestId = rule.abTestId
            if (!abTestId.isNullOrEmpty()) {
                if (CypienSDK.abTestManager?.isInVariant(abTestId) == true) continue
            }

            // Interest filtering
            val interestId = rule.interestId
            if (!interestId.isNullOrEmpty()) {
                val isMatch = currentInterest == interestId || interestId in subInterests
                if (currentInterest == null || !isMatch) continue
            }

            // Condition evaluation
            val conditions = rule.conditions
            if (conditions != null && !evaluateConditions(conditions, forScreen, sessionDuration)) {
                continue
            }

            // Fire action
            firedRules.add(rule.uid)
            val action = mapAction(rule)
            deliverAction(action)

            CypienSDK.log("[DynamicContentManager] Rule ${rule.uid} fired: ${rule.action} on tag=${rule.slotTag}")
        }

        evaluateListings(listings, forScreen, currentInterest, subInterests, sessionDuration)
    }

    fun evaluateListings(forScreen: String) {
        evaluateListings(
            CypienSDK.workspaceSettings.dynamicListings,
            forScreen,
            CypienSDK.interestManager?.effectiveInterest,
            CypienSDK.interestManager?.subInterests ?: emptyList(),
            CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0
        )
    }

    private fun evaluateListings(
        listings: List<CypienDynamicListing>,
        screenName: String,
        currentInterest: String?,
        subInterests: List<String>,
        sessionDuration: Double
    ) {
        for (listing in listings) {
            if (!listing.isMobileEnabled || listing.uid in firedListings) continue
            if (!matchesAudience(listing, currentInterest, subInterests)) continue
            if (listing.conditions?.let { evaluateConditions(it, screenName, sessionDuration) } == false) continue
            firedListings.add(listing.uid)
            listingCallbacks.forEach { it(listing) }
            CypienSDK.log("[DynamicContentManager] Listing ${listing.uid} fired")
        }
    }

    internal fun matchesAudience(
        listing: CypienDynamicListing,
        currentInterest: String?,
        subInterests: List<String>
    ): Boolean {
        if (listing.audience?.allSegments == true) return true
        val ids = listing.audience?.segmentIds?.takeIf { it.isNotEmpty() }
            ?: listOfNotNull(listing.segmentId)
        if (ids.isEmpty()) return true
        val matches = (currentInterest != null && currentInterest in ids) || ids.any { it in subInterests }
        return if (listing.audience?.mode.equals("exclude", ignoreCase = true)) !matches else matches
    }

    // MARK: - Condition Evaluation

    private fun evaluateConditions(
        conditions: CypienDynamicConditions,
        screenName: String,
        sessionDuration: Double
    ): Boolean {
        // screenContains
        conditions.screenContains?.let { pattern ->
            if (pattern.isNotEmpty() && !screenName.lowercase().contains(pattern.lowercase())) return false
        }

        // screenEquals
        conditions.screenEquals?.let { exact ->
            if (exact.isNotEmpty() && screenName.lowercase() != exact.lowercase()) return false
        }

        // sessionTimeGte
        conditions.sessionTimeGte?.let { gte ->
            if (sessionDuration < gte) return false
        }

        // sessionTimeLte
        conditions.sessionTimeLte?.let { lte ->
            if (sessionDuration > lte) return false
        }

        // scrollDepthGte
        conditions.scrollDepthGte?.let { scrollGte ->
            if (ScrollTracker.currentScrollDepth < scrollGte) return false
        }

        // inactivityMs
        conditions.inactivityMs?.let { inactivityMs ->
            val idleMs = TouchTracker.timeSinceLastInteraction * 1000
            if (idleMs < inactivityMs) return false
        }

        // rageTapCoun
        conditions.rageTapCount?.let { rageTapCount ->
            if (TouchTracker.rageTapCount < rageTapCount) return false
        }

        return true
    }

    // MARK: - Action Mapping

    private fun mapAction(rule: CypienDynamicContentRule): CypienDynamicAction {
        return when (rule.action.lowercase()) {
            "show", "element_add" -> CypienDynamicAction.Show(rule.slotTag, rule.content)
            "hide", "element_remove" -> CypienDynamicAction.Hide(rule.slotTag)
            "replace", "element_replace", "element_swap" -> CypienDynamicAction.Replace(rule.slotTag, rule.content)
            else -> CypienDynamicAction.Show(rule.slotTag, rule.content)
        }
    }

    private fun deliverAction(action: CypienDynamicAction) {
        actionCallbacks.forEach { it(action) }
    }

    fun resetForNewSession() {
        firedRules.clear()
        firedListings.clear()
    }

    fun reset() {
        actionCallbacks.clear()
        listingCallbacks.clear()
        firedRules.clear()
        firedListings.clear()
    }
}
