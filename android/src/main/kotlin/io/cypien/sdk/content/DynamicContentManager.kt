package io.cypien.sdk.content

import io.cypien.sdk.core.CypienDynamicContentPayload
import io.cypien.sdk.core.CypienDynamicContentRule
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienSDK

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

        val eligibility = EligibilityEvaluator.current(forScreen)

        for (rule in rules) {
            if (rule.uid in firedRules) continue

            if (!eligibility.isEligible(rule)) continue

            // Fire action
            firedRules.add(rule.uid)
            val action = mapAction(rule)
            deliverAction(action)

            CypienSDK.log("[DynamicContentManager] Rule ${rule.uid} fired: ${rule.action} on tag=${rule.slotTag}")
        }

        evaluateListings(listings, eligibility)
    }

    fun evaluateListings(forScreen: String) {
        evaluateListings(CypienSDK.workspaceSettings.dynamicListings, EligibilityEvaluator.current(forScreen))
    }

    private fun evaluateListings(
        listings: List<CypienDynamicListing>,
        eligibility: EligibilityEvaluator
    ) {
        for (listing in listings) {
            if (listing.uid in firedListings || !eligibility.isEligible(listing)) continue
            firedListings.add(listing.uid)
            listingCallbacks.forEach { it(listing) }
            CypienSDK.log("[DynamicContentManager] Listing ${listing.uid} fired")
        }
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
