package io.cypien.flutter

import android.app.Application
import android.net.Uri
import io.cypien.sdk.core.CypienBridgeCodec
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.recommendations.CypienProductCard
import io.cypien.sdk.recommendations.CypienRecommendationResult
import io.cypien.sdk.webview.CypienWebViewBridge
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Flutter MethodChannel plugin dispatching calls to the native Cypien Android SDK v2.
 */
class CypienSDKPlugin : FlutterPlugin, MethodCallHandler {

    private var channel: MethodChannel? = null
    private var application: Application? = null
    private var pluginScope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        application = binding.applicationContext as? Application
        pluginScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel = MethodChannel(binding.binaryMessenger, "io.cypien.sdk/methods").also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        application = null
        pluginScope.cancel()
    }

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: Result) {
        val args = (call.arguments as? Map<String, Any?>) ?: emptyMap()
        when (call.method) {
            // Core
            "initialize"                     -> onInitialize(args, result)
            "trackScreen"                    -> onTrackScreen(args, result)
            "track"                          -> onTrack(args, result)
            "setUserId"                      -> onSetUserId(args, result)
            "setUserProperties"              -> onSetUserProperties(args, result)
            "resetUser"                      -> { CypienSDK.resetUser(); result.success(null) }
            "forceNewSession"                -> { CypienSDK.startNewSession(); result.success(null) }
            "trackSearch"                    -> onTrackSearch(args, result)
            "handleDeepLink"                 -> onHandleDeepLink(args, result)

            // Consent & GDPR
            "setTrackingConsent"             -> onSetTrackingConsent(args, result)
            "setLocationConsent"             -> onSetLocationConsent(args, result)
            "optOut"                         -> { CypienSDK.optOut(); result.success(null) }
            "optIn"                          -> { CypienSDK.optIn(); result.success(null) }
            "deleteUserData"                 -> { CypienSDK.deleteUserData(); result.success(null) }

            // Form
            "trackFormStart"                 -> onTrackFormStart(args, result)
            "trackFormSubmit"                -> onTrackFormSubmit(args, result)

            // Commerce
            "trackViewItem"                  -> onTrackViewItem(args, result)
            "trackViewItemList"              -> onTrackViewItemList(args, result)
            "trackSelectItem"                -> onTrackSelectItem(args, result)
            "trackAddToCart"                 -> onTrackAddToCart(args, result)
            "trackRemoveFromCart"            -> onTrackRemoveFromCart(args, result)
            "trackViewCart"                  -> onTrackViewCart(args, result)
            "trackBeginCheckout"             -> onTrackBeginCheckout(args, result)
            "trackPurchase"                  -> onTrackPurchase(args, result)
            "trackAddPaymentInfo"            -> onTrackAddPaymentInfo(args, result)
            "trackAddShippingInfo"           -> onTrackAddShippingInfo(args, result)

            // Experiment V2
            "getExperimentArm"               -> onGetExperimentArm(args, result)
            "getCachedExperimentArm"         -> onGetCachedExperimentArm(args, result)
            "refreshExperimentsManifest"     -> onRefreshExperimentsManifest(args, result)
            "trackExperimentExposure"        -> onTrackExperimentExposure(args, result)
            "setExperimentPreviewOverride"   -> onSetExperimentPreviewOverride(args, result)
            "clearExperimentPreviewOverride" -> {
                CypienSDK.experiments.clearPreviewOverride()
                result.success(null)
            }

            // JSON Recommendations
            "fetchRecommendations"           -> onFetchRecommendations(args, result)
            "fetchRecentlyViewed"            -> onFetchRecentlyViewed(args, result)
            "recordViewedProduct"            -> onRecordViewedProduct(args, result)
            "trackRecommendationImpression"  -> onTrackRecommendationImpression(args, result)
            "trackRecommendationClick"       -> onTrackRecommendationClick(args, result)

            // WebView Bridge
            "getWebViewBridgeContext"        -> onGetWebViewBridgeContext(result)

            // GenUI In-App & Zero-Upload Studio
            "showInAppPreview"               -> {
                val html = args["html"] as? String ?: ""
                val mode = io.cypien.sdk.inapp.CypienInAppPresentation.fromRaw(args["presentation"] as? String)
                val layerUid = args["layerUid"] as? String ?: "studio_preview"
                val name = args["name"] as? String ?: "Studio Preview"
                CypienSDK.inApp.showPreview(html, mode, layerUid, name)
                result.success(null)
            }
            "refreshInAppManifest"           -> {
                CypienSDK.inApp.refreshManifest { _ -> result.success(null) }
            }
            "dismissInApp"                   -> {
                CypienSDK.inApp.dismiss()
                result.success(null)
            }
            "studioPair"                     -> {
                (args["token"] as? String)?.let { CypienSDK.studio.pair(it) }
                result.success(null)
            }
            "studioUnpair"                   -> {
                CypienSDK.studio.unpair()
                result.success(null)
            }
            "studioSnapCurrentScreen"        -> {
                CypienSDK.studio.snapCurrentScreen(args["screenName"] as? String)
                result.success(null)
            }

            // Remote Control & Diagnostics (CYP-2141)
            "getRemoteConfig"                -> {
                result.success(CypienSDK.remoteConfig.toMap())
            }
            "isSdkEnabled"                   -> {
                result.success(CypienSDK.isSdkEnabled)
            }
            "isModuleEnabled"                -> {
                val mod = io.cypien.sdk.core.CypienRemoteModule.fromWireName(args["module"] as? String)
                result.success(mod != null && CypienSDK.isModuleEnabled(mod))
            }
            "reportDiagnostic"               -> {
                val module = args["module"] as? String ?: "flutter"
                val severity = io.cypien.sdk.core.CypienDiagnosticSeverity.fromWireValue(args["severity"] as? String)
                val errorCode = args["errorCode"] as? String ?: "UNKNOWN"
                val message = args["message"] as? String ?: ""
                val screenName = args["screenName"] as? String
                CypienSDK.reportDiagnostic(module, severity, errorCode, message, screenName)
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    // ── Core handlers ──────────────────────────────────────────────────────

    private fun onInitialize(args: Map<String, Any?>, result: Result) {
        val app = application
        if (app == null) {
            result.error("NO_APPLICATION", "Application context is not attached", null)
            return
        }
        val config = CypienBridgeCodec.config(args)
        if (config == null) {
            result.error("INVALID_ARGS", "Missing required config fields", null)
            return
        }
        CypienSDK.initialize(app, config)
        result.success(null)
    }

    private fun onSetTrackingConsent(args: Map<String, Any?>, result: Result) {
        val granted = args["granted"] as? Boolean
        if (granted == null) {
            result.error("INVALID_ARGS", "Missing boolean 'granted'", null)
            return
        }
        CypienSDK.setTrackingConsent(granted)
        result.success(null)
    }

    private fun onSetLocationConsent(args: Map<String, Any?>, result: Result) {
        val granted = args["granted"] as? Boolean
        if (granted == null) {
            result.error("INVALID_ARGS", "Missing boolean 'granted'", null)
            return
        }
        CypienSDK.setLocationConsent(granted)
        result.success(null)
    }

    private fun onTrackScreen(args: Map<String, Any?>, result: Result) {
        val name = args["screenName"] as? String ?: run { result.success(null); return }
        val title = args["title"] as? String
        val path = args["path"] as? String
        val params = nonNullMap(args["params"])
        if (!path.isNullOrEmpty()) {
            CypienSDK.trackScreenWithPath(name, path, title, params)
        } else {
            CypienSDK.trackScreen(name, title, params)
        }
        result.success(null)
    }

    private fun onTrack(args: Map<String, Any?>, result: Result) {
        val event = args["event"] as? String ?: run { result.success(null); return }
        CypienSDK.track(event, nonNullMap(args["params"]))
        result.success(null)
    }

    private fun onSetUserId(args: Map<String, Any?>, result: Result) {
        (args["userId"] as? String)?.let { CypienSDK.setUserId(it) }
        result.success(null)
    }

    private fun onSetUserProperties(args: Map<String, Any?>, result: Result) {
        nonNullMap(args["properties"])?.let { CypienSDK.setUserProperties(it) }
        result.success(null)
    }

    private fun onTrackSearch(args: Map<String, Any?>, result: Result) {
        val query = args["query"] as? String ?: run { result.success(null); return }
        CypienSDK.trackSearch(query, nonNullMap(args["params"]))
        result.success(null)
    }

    private fun onHandleDeepLink(args: Map<String, Any?>, result: Result) {
        (args["url"] as? String)?.takeIf { it.isNotEmpty() }?.let {
            CypienSDK.handleDeepLink(Uri.parse(it))
        }
        result.success(null)
    }

    // ── Form handlers ──────────────────────────────────────────────────────

    private fun onTrackFormStart(args: Map<String, Any?>, result: Result) {
        val formId = args["formId"] as? String ?: run { result.success(null); return }
        CypienSDK.trackFormStart(formId, args["formName"] as? String)
        result.success(null)
    }

    private fun onTrackFormSubmit(args: Map<String, Any?>, result: Result) {
        val formId = args["formId"] as? String ?: run { result.success(null); return }
        val rawFields = args["fields"] as? Map<*, *>
        val fields = rawFields?.entries
            ?.mapNotNull { (k, v) -> if (k is String && v is String) k to v else null }
            ?.toMap()
        CypienSDK.trackFormSubmit(formId, args["formName"] as? String, fields)
        result.success(null)
    }

    // ── Commerce handlers ──────────────────────────────────────────────────

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewItem(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: run { result.success(null); return }
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        CypienSDK.commerce.viewItem(
            item = CypienBridgeCodec.item(itemMap),
            currency = currency,
            value = (args["value"] as? Number)?.toDouble(),
            extraParams = nonNullMap(args["extraParams"])
        )
        result.success(null)
    }

    private fun onTrackViewItemList(args: Map<String, Any?>, result: Result) {
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.viewItemList(
            items = items,
            listName = args["listName"] as? String,
            listId = args["listId"] as? String
        )
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackSelectItem(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: run { result.success(null); return }
        CypienSDK.commerce.selectItem(
            item = CypienBridgeCodec.item(itemMap),
            listName = args["listName"] as? String
        )
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddToCart(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: run { result.success(null); return }
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        CypienSDK.commerce.addToCart(
            item = CypienBridgeCodec.item(itemMap),
            currency = currency,
            value = (args["value"] as? Number)?.toDouble()
        )
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackRemoveFromCart(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: run { result.success(null); return }
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        CypienSDK.commerce.removeFromCart(
            item = CypienBridgeCodec.item(itemMap),
            currency = currency,
            value = (args["value"] as? Number)?.toDouble()
        )
        result.success(null)
    }

    private fun onTrackViewCart(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.viewCart(
            items = items,
            currency = currency,
            value = (args["value"] as? Number)?.toDouble()
        )
        result.success(null)
    }

    private fun onTrackBeginCheckout(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.beginCheckout(
            items = items,
            currency = currency,
            value = (args["value"] as? Number)?.toDouble(),
            coupon = args["coupon"] as? String
        )
        result.success(null)
    }

    private fun onTrackPurchase(args: Map<String, Any?>, result: Result) {
        val txId = args["transactionId"] as? String ?: run { result.success(null); return }
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        val value = (args["value"] as? Number)?.toDouble() ?: run { result.success(null); return }
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.purchase(
            transactionId = txId,
            items = items,
            currency = currency,
            value = value,
            tax = (args["tax"] as? Number)?.toDouble(),
            shipping = (args["shipping"] as? Number)?.toDouble(),
            coupon = args["coupon"] as? String,
            paymentMethod = args["paymentMethod"] as? String
        )
        result.success(null)
    }

    private fun onTrackAddPaymentInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.addPaymentInfo(
            items = items,
            currency = currency,
            value = (args["value"] as? Number)?.toDouble(),
            paymentType = args["paymentType"] as? String
        )
        result.success(null)
    }

    private fun onTrackAddShippingInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: run { result.success(null); return }
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.addShippingInfo(
            items = items,
            currency = currency,
            value = (args["value"] as? Number)?.toDouble(),
            shippingTier = args["shippingTier"] as? String
        )
        result.success(null)
    }

    // ── Experiment V2 handlers ─────────────────────────────────────────────

    private fun onGetExperimentArm(args: Map<String, Any?>, result: Result) {
        val key = args["experimentKey"] as? String
        if (key.isNullOrEmpty()) {
            result.success(null)
            return
        }
        pluginScope.launch {
            val assignment = CypienSDK.experiments.getArm(key)
            result.success(assignment?.toMap())
        }
    }

    private fun onGetCachedExperimentArm(args: Map<String, Any?>, result: Result) {
        val key = args["experimentKey"] as? String
        if (key.isNullOrEmpty()) {
            result.success(null)
            return
        }
        result.success(CypienSDK.experiments.cachedArm(key)?.toMap())
    }

    private fun onRefreshExperimentsManifest(args: Map<String, Any?>, result: Result) {
        val force = args["force"] as? Boolean ?: true
        pluginScope.launch {
            CypienSDK.experiments.refreshManifest(force = force)
            result.success(null)
        }
    }

    private fun onTrackExperimentExposure(args: Map<String, Any?>, result: Result) {
        val key = args["experimentKey"] as? String
        if (key.isNullOrEmpty()) {
            result.success(null)
            return
        }
        val surface = args["surface"] as? String ?: "mobile_app"
        CypienSDK.experiments.trackExposure(
            experimentKey = key,
            surface = surface,
            placementKey = args["placementKey"] as? String,
            bindingUid = args["bindingUid"] as? String,
            moduleType = args["moduleType"] as? String
        )
        result.success(null)
    }

    private fun onSetExperimentPreviewOverride(args: Map<String, Any?>, result: Result) {
        CypienSDK.experiments.setPreviewOverride(args["armOverride"] as? String)
        result.success(null)
    }

    // ── JSON Recommendations handlers ──────────────────────────────────────

    private fun onFetchRecommendations(args: Map<String, Any?>, result: Result) {
        val slotKey = args["slotKey"] as? String
        if (slotKey.isNullOrEmpty()) {
            result.success(CypienRecommendationResult("").toMap())
            return
        }
        val sku = args["sku"] as? String
        val limit = (args["limit"] as? Number)?.toInt()
        pluginScope.launch {
            val reco = CypienSDK.recommendations.fetch(slotKey, sku, limit)
            result.success(reco.toMap())
        }
    }

    private fun onFetchRecentlyViewed(args: Map<String, Any?>, result: Result) {
        val limit = (args["limit"] as? Number)?.toInt() ?: 10
        pluginScope.launch {
            val cards = CypienSDK.recommendations.fetchRecentlyViewed(limit)
            result.success(cards.map { it.toMap() })
        }
    }

    private fun onRecordViewedProduct(args: Map<String, Any?>, result: Result) {
        val sku = args["sku"] as? String
        if (!sku.isNullOrEmpty()) {
            CypienSDK.recommendations.recordViewedProduct(sku)
        }
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackRecommendationImpression(args: Map<String, Any?>, result: Result) {
        val slotKey = args["slotKey"] as? String
        if (slotKey.isNullOrEmpty()) {
            result.success(null)
            return
        }
        val rawCards = args["cards"] as? List<*> ?: emptyList<Any>()
        val cards = rawCards.mapNotNull { entry ->
            (entry as? Map<String, Any?>)?.let { CypienProductCard.fromMap(it) }
        }
        CypienSDK.recommendations.trackImpression(
            slotKey = slotKey,
            cards = cards,
            strategy = args["strategy"] as? String,
            listingUid = args["listingUid"] as? String
        )
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackRecommendationClick(args: Map<String, Any?>, result: Result) {
        val slotKey = args["slotKey"] as? String
        val rawCard = args["card"] as? Map<String, Any?>
        val card = rawCard?.let { CypienProductCard.fromMap(it) }
        if (slotKey.isNullOrEmpty() || card == null) {
            result.success(null)
            return
        }
        CypienSDK.recommendations.trackClick(
            slotKey = slotKey,
            card = card,
            rank = (args["rank"] as? Number)?.toInt(),
            strategy = args["strategy"] as? String,
            listingUid = args["listingUid"] as? String
        )
        result.success(null)
    }

    // ── WebView Bridge handlers ────────────────────────────────────────────

    private fun onGetWebViewBridgeContext(result: Result) {
        val json: JSONObject = CypienWebViewBridge.buildBridgePayload()
        val map = mutableMapOf<String, Any?>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val v = json.opt(k)
            if (v != JSONObject.NULL) {
                map[k] = v
            }
        }
        result.success(map)
    }

    // ── Helpers ────────────────────────────────────────────────────────────

    private fun nonNullMap(value: Any?): Map<String, Any>? {
        val raw = value as? Map<*, *> ?: return null
        val out = mutableMapOf<String, Any>()
        for ((k, v) in raw) {
            if (k is String && v != null) {
                out[k] = v
            }
        }
        return out
    }
}
