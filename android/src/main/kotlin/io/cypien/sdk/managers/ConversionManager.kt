package io.cypien.sdk.managers

import io.cypien.sdk.core.*
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/**
 * Builds event payloads and routes through the 3-tier emit strategy.
 * Android mirror of iOS `ConversionManager.swift` — identical tier logic and dedup.
 */
internal class ConversionManager(
    private val storage: StorageProvider,
    private val sessionManager: SessionManager,
    private val screenManager: ScreenManager,
    private val emitter: Emitter,
    private val onEventRegistered: () -> Unit,
    private val settingsProvider: () -> CypienWorkspaceSettings = { CypienSDK.workspaceSettings },
    private val telemetryEnabled: () -> Boolean = { true }
) {
    companion object {
        private val TIER1 = setOf("purchase", "begin_checkout", "add_to_cart")
        private val TIER2 = setOf("view_item", "sign_up", "generate_lead", "form_submit",
                                  "add_payment_info", "add_shipping_info")
        private const val DEDUPE_WINDOW_MS = 2000L
        private val GEO_EVENTS = setOf("geo_enter", "geo_exit", "geo_dwell")
        private const val GEO_STATE_KEY_PREFIX = "cypien_geo_dedupe_"
    }

    private val sentKeys = mutableSetOf<String>()
    private val lock = Any()

    // MARK: - Core track

    fun track(event: String, parameters: Map<String, Any>? = null) {
        val mobileSettings = settingsProvider().mobileSettings
        if (!telemetryEnabled() || !mobileSettings.telemetryEnabled || !mobileSettings.isAutomaticEventEnabled(event)) return
        val geoZoneId = geoZoneId(event, parameters)
        val isGeoEvent = geoZoneId != null
        val key = "$event:${parameters.hashCode()}"
        synchronized(lock) {
            if (geoZoneId != null) {
                if (!shouldEmitGeoEvent(event, geoZoneId)) { log("Dedupe: $event"); return }
            } else {
                if (sentKeys.contains(key)) { log("Dedupe: $event"); return }
                sentKeys.add(key)
            }
        }
        if (!isGeoEvent) {
            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                synchronized(lock) { sentKeys.remove(key) }
            }, DEDUPE_WINDOW_MS)
        }

        sessionManager.updateEngagementTime()
        ProcessorManager.registerEvent(event)
        onEventRegistered()
        val payload = buildPayload(event, parameters)
        routeToTier(event, payload)
    }

    private fun routeToTier(event: String, payload: Map<String, Any>) {
        when {
            TIER1.contains(event) -> {
                log("Tier1 (immediate): $event")
                emitter.emitImmediate(listOf(payload))
            }
            TIER2.contains(event) -> {
                log("Tier2 (buffer+15s): $event")
                emitter.enqueue(payload)
            }
            else -> {
                log("Tier3 (15s periodic): $event")
                emitter.enqueue(payload)
            }
        }
    }

    // MARK: - Payload builder

    private fun buildPayload(event: String, parameters: Map<String, Any>?): Map<String, Any> {
        val anonymousId = storage.getOrCreateAnonymousId()
        val device = CypienSDK.application?.let { io.cypien.sdk.trackers.DeviceTracker.payloadDict(it) } ?: emptyMap()
        val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }
        val payload = mutableMapOf<String, Any>(
            "event"        to event,
            "event_id"     to UUID.randomUUID().toString(),
            "event_name"   to event,
            "occurred_at"  to formatter.format(Date()),
            "session_id"   to (sessionManager.currentSession?.sessionId ?: ""),
            "anonymous_id" to anonymousId,
            "platform"     to "android",
            "app_version"  to (device["app_version"] ?: "unknown"),
            "app_build"    to (device["build_number"] ?: "unknown"),
            "sdk_version"  to "1.0.0",
            "properties"   to (parameters ?: emptyMap<String, Any>())
        )

        storage.getUserId()?.let { payload["user_id"] = it }

        sessionManager.currentSession?.let { s ->
            payload["session_id"]            = s.sessionId
            payload["session_number"]        = s.sessionNumber
            payload["engagement_time_msec"]  = s.engagementTimeMs.toLong()
        }

        screenManager.currentScreen?.let { s ->
            payload["screen_name"] = s.screen
            payload["screen_type"] = s.screenType.name
        }

        storage.getUserProperties()?.let { payload["user_properties"] = it }

        // Segment / pattern / risk scores
        payload.putAll(ProcessorManager.analyticsPayload())

        return payload
    }

    // MARK: - Auto screen tracking

    fun autoTrackScreenView(track: CypienScreenTrack, extraParams: Map<String, Any>?) {
        val params = mutableMapOf<String, Any>(
            "screen_name" to track.screen,
            "screen_type" to track.screenType.name
        )
        track.title?.let { params["screen_title"] = it }
        extraParams?.let { params.putAll(it) }
        track(event = "screen_view", parameters = params)
    }

    fun autoTrackScreenEvents(track: CypienScreenTrack) {
        when (track.screenType) {
            CypienScreenType.LIST     -> track(event = "view_item_list",
                parameters = mapOf("item_list_name" to (track.title ?: track.screen)))
            CypienScreenType.CART     -> track(event = "view_cart")
            CypienScreenType.SEARCH   -> track.queryParams["q"]
                ?.let { track(event = "search", parameters = mapOf("search_term" to it)) }
            else -> Unit
        }
    }

    // MARK: - Form tracking

    fun trackFormStart(formId: String, formName: String?) {
        val params = mutableMapOf<String, Any>("form_id" to formId)
        formName?.let { params["form_name"] = it }
        track("form_start", params)
    }

    fun trackFormSubmit(formId: String, formName: String?, fields: Map<String, String>?) {
        val rule = CypienSDK.workspaceSettings.conversionSettings.forms.firstOrNull { it.formId == formId }
        val params = mutableMapOf<String, Any>("form_id" to formId)
        formName?.let { params["form_name"] = it }
        if (rule?.trackFieldDetails == true) fields?.let { params["form_fields"] = it }
        track(rule?.type?.value ?: "form_submit", params)
    }

    // MARK: - E-Commerce

    fun trackViewItem(item: CypienItem, currency: String, value: Double?, extraParams: Map<String, Any>?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to listOf(item.toMap()))
        value?.let { p["value"] = it }
        extraParams?.let { p.putAll(it) }
        track("view_item", p)
    }

    fun trackViewItemList(items: List<CypienItem>, listName: String?, listId: String?) {
        val p = mutableMapOf<String, Any>("items" to items.map { it.toMap() })
        listName?.let { p["item_list_name"] = it }
        listId?.let  { p["item_list_id"]   = it }
        track("view_item_list", p)
    }

    fun trackSelectItem(item: CypienItem, listName: String?) {
        val p = mutableMapOf<String, Any>("items" to listOf(item.toMap()))
        listName?.let { p["item_list_name"] = it }
        track("select_item", p)
    }

    fun trackAddToCart(item: CypienItem, currency: String, value: Double?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to listOf(item.toMap()))
        value?.let { p["value"] = it }
        track("add_to_cart", p)
    }

    fun trackRemoveFromCart(item: CypienItem, currency: String, value: Double?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to listOf(item.toMap()))
        value?.let { p["value"] = it }
        track("remove_from_cart", p)
    }

    fun trackViewCart(items: List<CypienItem>, currency: String, value: Double?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to items.map { it.toMap() })
        value?.let { p["value"] = it }
        track("view_cart", p)
    }

    fun trackBeginCheckout(items: List<CypienItem>, currency: String, value: Double?, coupon: String?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to items.map { it.toMap() })
        value?.let  { p["value"]  = it }
        coupon?.let { p["coupon"] = it }
        track("begin_checkout", p)
    }

    fun trackPurchase(transactionId: String, items: List<CypienItem>, currency: String,
                      value: Double, tax: Double?, shipping: Double?, coupon: String?, paymentMethod: String?) {
        val p = mutableMapOf<String, Any>(
            "transaction_id" to transactionId, "currency" to currency,
            "value" to value, "items" to items.map { it.toMap() }
        )
        tax?.let           { p["tax"]          = it }
        shipping?.let      { p["shipping"]     = it }
        coupon?.let        { p["coupon"]       = it }
        paymentMethod?.let { p["payment_type"] = it }
        track("purchase", p)
    }

    fun trackAddPaymentInfo(items: List<CypienItem>, currency: String, value: Double?, paymentType: String?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to items.map { it.toMap() })
        value?.let       { p["value"]        = it }
        paymentType?.let { p["payment_type"] = it }
        track("add_payment_info", p)
    }

    fun trackAddShippingInfo(items: List<CypienItem>, currency: String, value: Double?, shippingTier: String?) {
        val p = mutableMapOf<String, Any>("currency" to currency, "items" to items.map { it.toMap() })
        value?.let        { p["value"]         = it }
        shippingTier?.let { p["shipping_tier"] = it }
        track("add_shipping_info", p)
    }

    private fun log(msg: String) = io.cypien.sdk.core.CypienSDK.log("[ConversionManager] $msg")

    private fun geoZoneId(event: String, parameters: Map<String, Any>?): String? {
        if (event !in GEO_EVENTS) return null
        return (parameters?.get("zone_id") as? String)?.takeIf { it.isNotEmpty() }
    }

    private fun shouldEmitGeoEvent(event: String, zoneId: String): Boolean {
        val key = GEO_STATE_KEY_PREFIX + zoneId
        val state = storage.prefs.getString(key)
        return when (event) {
            "geo_enter" -> {
                if (state == "inside" || state == "inside:dwell") return false
                storage.prefs.setString(key, "inside")
                true
            }
            "geo_exit" -> {
                if (state == "outside") return false
                storage.prefs.setString(key, "outside")
                true
            }
            "geo_dwell" -> {
                if (state == "outside" || state == "inside:dwell") return false
                storage.prefs.setString(key, "inside:dwell")
                true
            }
            else -> true
        }
    }
}
