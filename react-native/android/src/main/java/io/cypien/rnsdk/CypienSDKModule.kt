package io.cypien.rnsdk

import com.facebook.react.bridge.*
import com.facebook.react.modules.core.DeviceEventManagerModule
import io.cypien.sdk.core.*
import io.cypien.sdk.content.CypienDynamicAction
import io.cypien.sdk.content.CypienTriggerEvent
import android.net.Uri

/**
 * React Native bridge module for the Cypien Android SDK.
 * Registered under the name "CypienSDK" — matches iOS module name.
 */
internal class CypienSDKModule(reactContext: ReactApplicationContext) :
    ReactContextBaseJavaModule(reactContext) {

    override fun getName(): String = "CypienSDK"

    // MARK: - Initialize

    @ReactMethod
    fun initialize(config: ReadableMap) {
        val sdkConfig = CypienBridgeCodec.config(config.toHashMap()) ?: return
        CypienSDK.initialize(reactApplicationContext.applicationContext
            .let { it as android.app.Application }, sdkConfig)

        // Wire up event emitters for RN listeners
        wireEventListeners()
    }

    private var listenersWired = false

    private fun wireEventListeners() {
        if (listenersWired) return
        listenersWired = true

        // Interest updates
        CypienSDK.onInterestUpdated { interest ->
            sendEvent("CypienInterestUpdated", interest)
        }

        // Dynamic content actions
        CypienSDK.dynamicContent.onAction { action ->
            val map = Arguments.createMap()
            when (action) {
                is CypienDynamicAction.Show -> {
                    map.putString("type", "show")
                    map.putString("tag", action.tag)
                    action.content?.let { c ->
                        val content = Arguments.createMap()
                        content.putString("type", c.type)
                        c.url?.let { content.putString("url", it) }
                        c.text?.let { content.putString("text", it) }
                        c.link?.let { content.putString("link", it) }
                        map.putMap("content", content)
                    }
                }
                is CypienDynamicAction.Hide -> {
                    map.putString("type", "hide")
                    map.putString("tag", action.tag)
                }
                is CypienDynamicAction.Replace -> {
                    map.putString("type", "replace")
                    map.putString("tag", action.tag)
                    action.content?.let { c ->
                        val content = Arguments.createMap()
                        content.putString("type", c.type)
                        c.url?.let { content.putString("url", it) }
                        c.text?.let { content.putString("text", it) }
                        c.link?.let { content.putString("link", it) }
                        map.putMap("content", content)
                    }
                }
            }
            sendEvent("CypienDynamicAction", map)
        }

        CypienSDK.dynamicListing.onListing { listing ->
            val map = Arguments.createMap()
            map.putString("uid", listing.uid)
            map.putString("html", listing.html)
            listing.templateType?.let { map.putString("templateType", it) }
            listing.pageTitle?.let { map.putString("pageTitle", it) }
            listing.segmentId?.let { map.putString("segmentId", it) }
            sendEvent("CypienDynamicListing", map)
        }

        // Trigger events
        CypienSDK.triggers.onTrigger { trigger ->
            val map = Arguments.createMap()
            map.putString("uid", trigger.uid)
            map.putString("type", trigger.type)
            val content = Arguments.createMap()
            trigger.content.title?.let { content.putString("title", it) }
            trigger.content.body?.let { content.putString("body", it) }
            trigger.content.imageUrl?.let { content.putString("imageUrl", it) }
            trigger.content.ctaText?.let { content.putString("ctaText", it) }
            trigger.content.ctaLink?.let { content.putString("ctaLink", it) }
            map.putMap("content", content)
            sendEvent("CypienTrigger", map)
        }
    }

    private fun sendEvent(name: String, data: Any?) {
        reactApplicationContext
            .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java)
            .emit(name, data)
    }

    // MARK: - Screen / Event

    @ReactMethod
    fun trackScreen(screenName: String, title: String?, params: ReadableMap?) {
        CypienSDK.trackScreen(screenName, title, params?.toHashMap() as? Map<String, Any>)
    }

    @ReactMethod
    fun track(event: String, params: ReadableMap?) {
        CypienSDK.track(event, params?.toHashMap() as? Map<String, Any>)
    }

    // MARK: - User

    @ReactMethod
    fun setUserId(userId: String) = CypienSDK.setUserId(userId)

    @ReactMethod
    fun setUserProperties(properties: ReadableMap) {
        CypienSDK.setUserProperties(properties.toHashMap() as Map<String, Any>)
    }

    @ReactMethod
    fun resetUser() = CypienSDK.resetUser()

    // MARK: - GDPR & Consent

    @ReactMethod
    fun setTrackingConsent(granted: Boolean) = CypienSDK.setTrackingConsent(granted)

    @ReactMethod
    fun setLocationConsent(granted: Boolean) = CypienSDK.setLocationConsent(granted)

    @ReactMethod
    fun getWebViewBridgeContext(promise: Promise) {
        val payload = io.cypien.sdk.webview.CypienWebViewBridge.buildBridgePayload()
        val map = Arguments.createMap()
        map.putInt("protocol", payload.optInt("protocol", 1))
        map.putString("platform", payload.optString("platform", "webview_android"))
        map.putString("anonymousId", payload.optString("anonymousId", ""))
        map.putString("sessionId", payload.optString("sessionId", ""))
        if (payload.has("userId")) {
            map.putString("userId", payload.optString("userId"))
        }
        map.putBoolean("trackingConsent", payload.optBoolean("trackingConsent", false))
        map.putString("appVersion", payload.optString("appVersion", "unknown"))
        map.putString("sdkVersion", payload.optString("sdkVersion", "2.0.0"))
        map.putString("apiKey", payload.optString("apiKey", ""))
        promise.resolve(map)
    }

    @ReactMethod
    fun optOut() = CypienSDK.optOut()

    @ReactMethod
    fun optIn() = CypienSDK.optIn()

    @ReactMethod
    fun deleteUserData() = CypienSDK.deleteUserData()

    // MARK: - Session

    @ReactMethod
    fun forceNewSession() = CypienSDK.startNewSession()

    // MARK: - Search

    @ReactMethod
    fun trackSearch(query: String, params: ReadableMap?) {
        CypienSDK.trackSearch(query, params?.toHashMap() as? Map<String, Any>)
    }

    // MARK: - Deep Link

    @ReactMethod
    fun handleDeepLink(url: String) {
        CypienSDK.handleDeepLink(Uri.parse(url))
    }

    // MARK: - Form

    @ReactMethod
    fun trackFormStart(formId: String, formName: String?) {
        CypienSDK.trackFormStart(formId, formName)
    }

    @ReactMethod
    fun trackFormSubmit(formId: String, formName: String?, fields: ReadableMap?) {
        val fieldMap = fields?.toHashMap()?.mapValues { it.value?.toString() ?: "" }
        CypienSDK.trackFormSubmit(formId, formName, fieldMap)
    }

    // MARK: - E-Commerce

    @ReactMethod
    fun trackViewItem(item: ReadableMap, currency: String, value: Double?, extraParams: ReadableMap?) {
        CypienSDK.commerce.viewItem(
            CypienBridgeCodec.item(item.toHashMap()), currency, value,
            extraParams?.toHashMap() as? Map<String, Any>)
    }

    @ReactMethod
    fun trackViewItemList(items: ReadableArray, listName: String?, listId: String?) {
        CypienSDK.commerce.viewItemList(CypienBridgeCodec.items(items.toArrayList()), listName, listId)
    }

    @ReactMethod
    fun trackSelectItem(item: ReadableMap, listName: String?) {
        CypienSDK.commerce.selectItem(CypienBridgeCodec.item(item.toHashMap()), listName)
    }

    @ReactMethod
    fun trackAddToCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.addToCart(CypienBridgeCodec.item(item.toHashMap()), currency, value)
    }

    @ReactMethod
    fun trackRemoveFromCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.removeFromCart(CypienBridgeCodec.item(item.toHashMap()), currency, value)
    }

    @ReactMethod
    fun trackViewCart(items: ReadableArray, currency: String, value: Double?) {
        CypienSDK.commerce.viewCart(CypienBridgeCodec.items(items.toArrayList()), currency, value)
    }

    @ReactMethod
    fun trackBeginCheckout(items: ReadableArray, currency: String, value: Double?, coupon: String?) {
        CypienSDK.commerce.beginCheckout(CypienBridgeCodec.items(items.toArrayList()), currency, value, coupon)
    }

    @ReactMethod
    fun trackPurchase(
        transactionId: String, items: ReadableArray, currency: String, value: Double,
        tax: Double?, shipping: Double?, coupon: String?, paymentMethod: String?
    ) {
        CypienSDK.commerce.purchase(
            transactionId, CypienBridgeCodec.items(items.toArrayList()), currency, value,
            tax, shipping, coupon, paymentMethod)
    }

    @ReactMethod
    fun trackAddPaymentInfo(items: ReadableArray, currency: String, value: Double?, paymentType: String?) {
        CypienSDK.commerce.addPaymentInfo(CypienBridgeCodec.items(items.toArrayList()), currency, value, paymentType)
    }

    @ReactMethod
    fun trackAddShippingInfo(items: ReadableArray, currency: String, value: Double?, shippingTier: String?) {
        CypienSDK.commerce.addShippingInfo(CypienBridgeCodec.items(items.toArrayList()), currency, value, shippingTier)
    }

    // MARK: - Interest (Phase 2)

    @ReactMethod
    fun getCurrentInterest(promise: Promise) {
        promise.resolve(CypienSDK.currentInterest)
    }

    @ReactMethod
    fun getCurrentSubInterests(promise: Promise) {
        val subs = CypienSDK.currentSubInterests
        val arr = Arguments.createArray()
        subs.forEach { arr.pushString(it) }
        promise.resolve(arr)
    }

    @ReactMethod
    fun interestDetect(source: String, userType: String, trigger: String) {
        CypienSDK.interestDetect(source, userType, trigger)
    }

    // MARK: - Content (Phase 2)

    @ReactMethod
    fun fetchDescription(sku: String, tag: String, category: String?, lang: String?, promise: Promise) {
        // Register one-shot callback with unique tag, then trigger fetch
        val rnTag = "__rn_desc_${java.util.UUID.randomUUID()}"
        CypienSDK.content.onContentReady(rnTag) { result ->
            promise.resolve(contentResultToMap(result))
        }
        CypienSDK.content.fetchDescription(sku, rnTag, category, lang)
    }

    @ReactMethod
    fun fetchImage(tag: String, lang: String?, promise: Promise) {
        val rnTag = "__rn_img_${java.util.UUID.randomUUID()}"
        CypienSDK.content.onContentReady(rnTag) { result ->
            promise.resolve(contentResultToMap(result))
        }
        CypienSDK.content.fetchImage(rnTag, lang)
    }

    // MARK: - A/B Test (Phase 3)

    @ReactMethod
    fun abTestIsInVariant(testUid: String, promise: Promise) {
        val result = CypienSDK.abTest.isInVariant(testUid)
        if (result == null) promise.resolve(null) else promise.resolve(result)
    }

    @ReactMethod
    fun abTestGetVariant(testUid: String, promise: Promise) {
        promise.resolve(CypienSDK.abTest.getVariant(testUid))
    }

    @ReactMethod
    fun abTestEvaluate(screenName: String, sku: String?) {
        CypienSDK.abTest.evaluate(screenName, sku)
    }

    // MARK: - Experiment V2 (Phase 2)

    @ReactMethod
    fun getExperimentArm(experimentKey: String, promise: Promise) {
        CypienSDK.experiments.getArm(experimentKey) { assignment ->
            if (assignment == null) {
                promise.resolve(null)
            } else {
                promise.resolve(Arguments.makeNativeMap(assignment.toMap()))
            }
        }
    }

    @ReactMethod
    fun trackExperimentExposure(experimentKey: String, surface: String, placementKey: String?) {
        CypienSDK.experiments.trackExposure(experimentKey, surface, placementKey)
    }

    // MARK: - Recommendations (Phase 2)

    @ReactMethod
    fun fetchRecommendations(slotKey: String, sku: String?, limit: Double?, promise: Promise) {
        CypienSDK.recommendations.fetch(slotKey, sku, limit?.toInt()) { result ->
            promise.resolve(Arguments.makeNativeMap(result.toMap()))
        }
    }

    @ReactMethod
    fun fetchRecentlyViewed(limit: Double, promise: Promise) {
        CypienSDK.recommendations.fetchRecentlyViewed(limit.toInt()) { cards ->
            promise.resolve(Arguments.makeNativeArray(cards.map { it.toMap() }))
        }
    }

    @ReactMethod
    fun trackRecommendationImpression(slotKey: String, cards: ReadableArray, strategy: String?, listingUid: String?) {
        val parsed = cards.toArrayList().mapNotNull { entry ->
            @Suppress("UNCHECKED_CAST")
            (entry as? Map<String, Any?>)?.let { io.cypien.sdk.recommendations.CypienProductCard.fromMap(it) }
        }
        CypienSDK.recommendations.trackImpression(slotKey, parsed, strategy, listingUid)
    }

    @ReactMethod
    fun trackRecommendationClick(slotKey: String, card: ReadableMap, rank: Double?, strategy: String?, listingUid: String?) {
        val parsed = io.cypien.sdk.recommendations.CypienProductCard.fromMap(card.toHashMap()) ?: return
        CypienSDK.recommendations.trackClick(slotKey, parsed, rank?.toInt(), strategy, listingUid)
    }

    // MARK: - GenUI In-App & Zero-Upload Studio (Phase 3)

    @ReactMethod
    fun showInAppPreview(html: String, presentation: String?, layerUid: String?, name: String?) {
        val mode = io.cypien.sdk.inapp.CypienInAppPresentation.fromRaw(presentation)
        CypienSDK.inApp.showPreview(
            html = html,
            presentation = mode,
            layerUid = layerUid ?: "studio_preview",
            name = name ?: "Studio Preview"
        )
    }

    @ReactMethod
    fun refreshInAppManifest(promise: Promise) {
        CypienSDK.inApp.refreshManifest { _ ->
            promise.resolve(null)
        }
    }

    @ReactMethod
    fun dismissInApp() {
        CypienSDK.inApp.dismiss()
    }

    @ReactMethod
    fun studioPair(token: String) {
        CypienSDK.studio.pair(token)
    }

    @ReactMethod
    fun studioUnpair() {
        CypienSDK.studio.unpair()
    }

    @ReactMethod
    fun studioSnapCurrentScreen(screenName: String?) {
        CypienSDK.studio.snapCurrentScreen(screenName)
    }

    // MARK: - Remote Control & Diagnostics (CYP-2141)

    @ReactMethod
    fun getRemoteConfig(promise: Promise) {
        val rc = CypienSDK.remoteConfig
        val map = Arguments.createMap().apply {
            putBoolean("sdkEnabled", rc.sdkEnabled)
            putBoolean("effectiveEnabled", rc.effectiveEnabled)
            val mods = Arguments.createMap().apply {
                putBoolean("tracking", rc.modules.tracking)
                putBoolean("experiments", rc.modules.experiments)
                putBoolean("recommendations", rc.modules.recommendations)
                putBoolean("inAppGenUi", rc.modules.inAppGenUi)
                putBoolean("studioPairing", rc.modules.studioPairing)
            }
            putMap("modules", mods)
            putArray("disabledSdkVersions", Arguments.fromList(rc.disabledSdkVersions))
            putArray("disabledAppVersions", Arguments.fromList(rc.disabledAppVersions))
            putDouble("flushIntervalSec", rc.effectiveFlushIntervalSec)
            putInt("maxBatchSize", rc.effectiveMaxBatchSize)
            putDouble("sampleRate", rc.effectiveSampleRate)
            putDouble("inAppCooldownSec", rc.effectiveInAppCooldownSec)
            putArray("debugDeviceIds", Arguments.fromList(rc.debugDeviceIds))
            rc.effectiveWebViewBridgeOverrideJs?.let { putString("webViewBridgeOverrideJs", it) }
        }
        promise.resolve(map)
    }

    @ReactMethod
    fun isSdkEnabled(promise: Promise) {
        promise.resolve(CypienSDK.isSdkEnabled)
    }

    @ReactMethod
    fun isModuleEnabled(moduleName: String, promise: Promise) {
        val mod = io.cypien.sdk.core.CypienRemoteModule.fromWireName(moduleName)
        promise.resolve(mod != null && CypienSDK.isModuleEnabled(mod))
    }

    @ReactMethod
    fun reportDiagnostic(
        module: String,
        severity: String,
        errorCode: String,
        message: String,
        screenName: String?
    ) {
        CypienSDK.reportDiagnostic(
            module = module,
            severity = io.cypien.sdk.core.CypienDiagnosticSeverity.fromWireValue(severity),
            errorCode = errorCode,
            message = message,
            screenName = screenName
        )
    }

    // MARK: - Content result conversion

    private fun contentResultToMap(result: io.cypien.sdk.content.CypienContentResult): WritableMap {
        val map = Arguments.createMap()
        when (result) {
            is io.cypien.sdk.content.CypienContentResult.Description -> {
                map.putString("type", "description")
                map.putString("text", result.text)
            }
            is io.cypien.sdk.content.CypienContentResult.Image -> {
                map.putString("type", "image")
                map.putString("imageUrl", result.url.toString())
            }
            is io.cypien.sdk.content.CypienContentResult.Empty -> {
                map.putString("type", "empty")
            }
            is io.cypien.sdk.content.CypienContentResult.Error -> {
                map.putString("type", "error")
                map.putString("error", result.message)
            }
        }
        return map
    }

}
