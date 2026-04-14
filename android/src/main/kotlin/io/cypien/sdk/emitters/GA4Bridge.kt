package io.cypien.sdk.emitters

import android.os.Bundle
import io.cypien.sdk.core.CypienSDK

/**
 * GA4Bridge — Firebase Analytics integration for Cypien Mobile SDK.
 *
 * Automatically forwards Cypien events to GA4 via Firebase Analytics SDK.
 * Maps Cypien analytics fields (segment, pattern, bounce_risk, intent) to
 * GA4 custom event parameters (cypien_*) — identical to the web client script.
 *
 * Firebase dependency is compileOnly — if the host app doesn't include Firebase,
 * this bridge gracefully does nothing (no crash).
 *
 * GA4 Custom Parameters sent:
 *   ep.cypien_active       = "true"
 *   ep.cypien_segment      = dominant segment (QUICK_SCANNER, SIMPLE_VISITOR, DETAIL_ORIENTED)
 *   ep.cypien_intent       = intent level (low, medium, high)
 *   ep.cypien_pattern      = dominant pattern (F_PATTERN, Z_PATTERN, etc.)
 *   ep.cypien_bounce_risk  = bounce risk level (low, medium, high)
 *   ep.cypien_user_id      = Cypien persistent user ID
 *   ep.cypien_interest     = interest category (if available)
 *   ep.cypien_variant      = A/B test variant (if available)
 *
 * GA4 User Properties set (once):
 *   up.cypien_active       = "true"
 *   up.cypien_user_id      = Cypien persistent user ID
 *
 * GA4 Native user_id set (once):
 *   Analytics.setUserId(cypienUserId)
 */
internal object GA4Bridge {

    private var firebaseAvailable: Boolean? = null
    private var userPropertiesSet = false

    /**
     * Check if Firebase Analytics is available at runtime.
     * Cached after first check.
     */
    fun isAvailable(): Boolean {
        if (firebaseAvailable != null) return firebaseAvailable!!
        firebaseAvailable = try {
            Class.forName("com.google.firebase.analytics.FirebaseAnalytics")
            true
        } catch (_: ClassNotFoundException) {
            log("Firebase Analytics not found — GA4 bridge disabled")
            false
        }
        return firebaseAvailable!!
    }

    private fun isFirebaseAvailable(): Boolean = isAvailable()

    /**
     * Set GA4 native user_id and user-scoped properties.
     * Called once when user ID becomes available.
     */
    fun setUserProperties(userId: String) {
        if (!isFirebaseAvailable() || userPropertiesSet) return
        try {
            val analytics = com.google.firebase.analytics.FirebaseAnalytics
                .getInstance(CypienSDK.appContext!!)

            // GA4 native user_id (cross-device tracking + Google Ads remarketing)
            analytics.setUserId(userId)

            // User-scoped properties (persist across sessions)
            analytics.setUserProperty("cypien_active", "true")
            analytics.setUserProperty("cypien_user_id", userId)

            // User-scoped interest dimensions
            val interest = io.cypien.sdk.core.CypienSDK.interestManager?.effectiveInterest
            if (!interest.isNullOrEmpty()) {
                analytics.setUserProperty("cypien_interest", interest)
                val hierarchy = io.cypien.sdk.core.CypienSDK.workspaceSettings.interestHierarchy?.interests ?: emptyList()
                val entry = hierarchy.firstOrNull { node ->
                    (node.secondId != null && node.secondId == interest) || node.id == interest
                }
                if (!entry?.name.isNullOrEmpty()) {
                    analytics.setUserProperty("cypien_interest_name", entry!!.name)
                }
            }

            userPropertiesSet = true
            log("GA4 user properties set: $userId")
        } catch (e: Exception) {
            log("GA4 setUserProperties error: ${e.message}")
        }
    }

    /**
     * Forward a Cypien event to GA4 Firebase Analytics.
     * Maps Cypien analytics fields to cypien_* GA4 custom parameters.
     */
    fun logEvent(event: Map<String, Any>) {
        if (!isFirebaseAvailable()) return
        try {
            val analytics = com.google.firebase.analytics.FirebaseAnalytics
                .getInstance(CypienSDK.appContext!!)

            val eventName = event["event"]?.toString() ?: return
            val bundle = buildGA4Bundle(event)

            analytics.logEvent(eventName, bundle)
        } catch (e: Exception) {
            log("GA4 logEvent error: ${e.message}")
        }
    }

    /**
     * Forward a batch of Cypien backend payloads to GA4.
     * Each payload contains conversionData[] — each conversion event is fired to Firebase.
     */
    fun logEvents(payloads: List<Map<String, Any>>) {
        if (!isFirebaseAvailable() || payloads.isEmpty()) return

        val payload = payloads.last() ?: return

        // Set user properties once
        if (!userPropertiesSet) {
            val userId = payload["userId"]?.toString()
            if (!userId.isNullOrEmpty()) {
                setUserProperties(userId)
            }
        }

        // Fire cypien_session_init once per session
        fireCypienSessionInit(payload)

        // Fire each conversion event with cypien_* params injected
        @Suppress("UNCHECKED_CAST")
        val conversionData = payload["conversionData"] as? List<Map<String, Any>> ?: return
        for (conversion in conversionData) {
            fireConversionEvent(conversion, payload)
        }
    }

    /**
     * Fire a single conversion event to Firebase with all cypien_* dimensions.
     * Web equivalent: every gtag("event") call gets cypien_* params injected.
     */
    private fun fireConversionEvent(conversion: Map<String, Any>, payload: Map<String, Any>) {
        if (!isFirebaseAvailable()) return
        try {
            val analytics = com.google.firebase.analytics.FirebaseAnalytics
                .getInstance(CypienSDK.appContext!!)

            val eventType = conversion["conversion_type"]?.toString() ?: "page_view"
            val bundle = buildGA4Bundle(payload)

            // Merge in event-specific extraData
            @Suppress("UNCHECKED_CAST")
            val extra = conversion["extraData"] as? Map<String, Any>
            extra?.forEach { (key, value) ->
                when (value) {
                    is String -> bundle.putString(key, value)
                    is Double -> bundle.putDouble(key, value)
                    is Int    -> bundle.putInt(key, value)
                    is Long   -> bundle.putLong(key, value)
                    else      -> {}
                }
            }

            analytics.logEvent(eventType, bundle)
            log("Fired $eventType with cypien_* params")
        } catch (e: Exception) {
            log("GA4 fireConversionEvent error: ${e.message}")
        }
    }

    private var sessionInitFired = false

    /**
     * Fire cypien_session_init event — mirrors web client's fireCypienSessionInit().
     * Ensures at least one event in the session carries cypien_active=true.
     */
    private fun fireCypienSessionInit(payload: Map<String, Any>) {
        if (sessionInitFired) return
        if (!isFirebaseAvailable()) return

        try {
            val analytics = com.google.firebase.analytics.FirebaseAnalytics
                .getInstance(CypienSDK.appContext!!)

            val bundle = buildGA4Bundle(payload)
            bundle.putString("non_interaction", "true")

            analytics.logEvent("cypien_session_init", bundle)
            sessionInitFired = true
            log("cypien_session_init fired")
        } catch (e: Exception) {
            log("GA4 session init error: ${e.message}")
        }
    }

    /**
     * Reset session state (call on new session start)
     */
    fun onNewSession() {
        sessionInitFired = false
    }

    /**
     * Build GA4 Bundle from Cypien event payload.
     * Maps Cypien analytics fields → cypien_* parameters.
     */
    private fun buildGA4Bundle(payload: Map<String, Any>): Bundle {
        val bundle = Bundle()

        bundle.putString("cypien_active", "true")

        // Workspace
        val workspaceId = CypienSDK.config?.workspaceId
        if (!workspaceId.isNullOrEmpty()) bundle.putString("cypien_workspace", workspaceId)

        // Segment — from segmentScores.dominant_segment
        @Suppress("UNCHECKED_CAST")
        val segmentScores = payload["segmentScores"] as? Map<String, Any>
        val segment = segmentScores?.get("dominant_segment")?.toString()
        if (!segment.isNullOrEmpty()) bundle.putString("cypien_segment", segment)

        // Intent — from conversionIntent
        bundle.putString("cypien_intent", mapIntent(payload["conversionIntent"]))

        // Pattern — from patternScores.dominant_pattern
        @Suppress("UNCHECKED_CAST")
        val patternScores = payload["patternScores"] as? Map<String, Any>
        val pattern = patternScores?.get("dominant_pattern")?.toString()
        if (!pattern.isNullOrEmpty()) bundle.putString("cypien_pattern", pattern)

        // Bounce risk — from bounceRisk
        bundle.putString("cypien_bounce_risk", mapBounceRisk(payload["bounceRisk"]))

        // User ID — from userId
        val userId = payload["userId"]?.toString()
        if (!userId.isNullOrEmpty()) {
            bundle.putString("cypien_user_id", userId)
        }

        // Interest — from InterestManager (live value)
        val interest = io.cypien.sdk.core.CypienSDK.interestManager?.effectiveInterest
            ?: payload["interest"]?.toString()
        if (!interest.isNullOrEmpty() && interest != "-1") {
            bundle.putString("cypien_interest", interest)

            val hierarchy = io.cypien.sdk.core.CypienSDK.workspaceSettings.interestHierarchy?.interests ?: emptyList()
            val entry = hierarchy.firstOrNull { node ->
                (node.secondId != null && node.secondId == interest) || node.id == interest
            }
            if (!entry?.name.isNullOrEmpty()) {
                bundle.putString("cypien_interest_name", entry!!.name)
            }
        }

        // Sub-interests — from InterestManager
        val subInterests = io.cypien.sdk.core.CypienSDK.interestManager?.subInterests ?: emptyList()
        if (subInterests.isNotEmpty()) {
            bundle.putString("cypien_sub_interests", subInterests.joinToString(","))
        }

        // Variant — from cyVariant (first active variant)
        @Suppress("UNCHECKED_CAST")
        val variants = payload["cyVariant"] as? List<Map<String, String>>
        val firstVariant = variants?.firstOrNull()
        if (firstVariant != null) {
            val uid = firstVariant["experiment_id"] ?: ""
            val variantId = firstVariant["variant_id"] ?: ""
            if (uid.isNotEmpty()) bundle.putString("cypien_variant", "$uid:$variantId")
        }

        // Platform — "web" | "ios" | "android" (optional, only if present)
        payload["platform"]?.toString()?.let { if (it.isNotEmpty()) bundle.putString("cypien_platform", it) }

        // Content module (set during content delivery)
        payload["content_module"]?.toString()?.let { if (it.isNotEmpty()) bundle.putString("content_module", it) }
        payload["product_description_interest_id"]?.toString()?.let { if (it.isNotEmpty()) bundle.putString("product_description_interest_id", it) }
        payload["product_description_interest"]?.toString()?.let { if (it.isNotEmpty()) bundle.putString("product_description_interest", it) }

        // Pass through standard GA4 e-commerce params
        payload["value"]?.let { bundle.putDouble("value", (it as? Number)?.toDouble() ?: 0.0) }
        payload["currency"]?.toString()?.let { bundle.putString("currency", it) }
        payload["transaction_id"]?.toString()?.let { bundle.putString("transaction_id", it) }

        // Items array (for e-commerce events)
        @Suppress("UNCHECKED_CAST")
        val items = payload["items"] as? List<Map<String, Any>>
        if (!items.isNullOrEmpty()) {
            val itemBundles = items.map { item ->
                Bundle().apply {
                    item["item_id"]?.toString()?.let { putString("item_id", it) }
                    item["item_name"]?.toString()?.let { putString("item_name", it) }
                    item["item_category"]?.toString()?.let { putString("item_category", it) }
                    item["item_brand"]?.toString()?.let { putString("item_brand", it) }
                    (item["price"] as? Number)?.toDouble()?.let { putDouble("price", it) }
                    (item["quantity"] as? Number)?.toInt()?.let { putInt("quantity", it) }
                }
            }.toTypedArray()
            bundle.putParcelableArray("items", itemBundles)
        }

        return bundle
    }

    /**
     * Convert numeric conversion_intent (0.0-1.0) to low/medium/high
     */
    private fun mapIntent(value: Any?): String {
        val score = (value as? Number)?.toDouble() ?: return "low"
        return when {
            score >= 0.6 -> "high"
            score >= 0.3 -> "medium"
            else -> "low"
        }
    }

    /**
     * Convert numeric bounce_risk (0.0-1.0) to low/medium/high
     */
    private fun mapBounceRisk(value: Any?): String {
        val score = (value as? Number)?.toDouble() ?: return "medium"
        return when {
            score >= 0.7 -> "high"
            score >= 0.4 -> "medium"
            else -> "low"
        }
    }

    private fun log(msg: String) = CypienSDK.log("[GA4Bridge] $msg")
}
