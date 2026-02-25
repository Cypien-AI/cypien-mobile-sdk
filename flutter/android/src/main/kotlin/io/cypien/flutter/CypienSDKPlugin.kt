package io.cypien.flutter

import android.net.Uri
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import io.cypien.sdk.core.*
import io.cypien.sdk.managers.DeepLinkManager

/**
 * Flutter plugin — routes MethodChannel calls to the native Cypien Android SDK.
 * Channel name mirrors iOS: "io.cypien.sdk/methods".
 */
class CypienSDKPlugin : FlutterPlugin, MethodCallHandler {

    private lateinit var channel: MethodChannel
    private var appContext: android.app.Application? = null

    // MARK: - FlutterPlugin

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext as? android.app.Application
        channel = MethodChannel(binding.binaryMessenger, "io.cypien.sdk/methods")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    // MARK: - MethodCallHandler

    @Suppress("UNCHECKED_CAST")
    override fun onMethodCall(call: MethodCall, result: Result) {
        val args = call.arguments as? Map<String, Any?> ?: emptyMap()

        when (call.method) {
            // Core
            "initialize"         -> onInitialize(args, result)
            "trackScreen"        -> onTrackScreen(args, result)
            "track"              -> onTrack(args, result)
            "setUserId"          -> { CypienSDK.setUserId(args["userId"] as? String ?: ""); result.success(null) }
            "setUserProperties"  -> onSetUserProperties(args, result)
            "resetUser"          -> { CypienSDK.resetUser(); result.success(null) }
            "forceNewSession"    -> { CypienSDK.forceNewSession(); result.success(null) }
            "trackSearch"        -> onTrackSearch(args, result)
            "handleDeepLink"     -> onHandleDeepLink(args, result)
            // GDPR
            "optOut"             -> { CypienSDK.optOut(); result.success(null) }
            "optIn"              -> { CypienSDK.optIn(); result.success(null) }
            "deleteUserData"     -> { CypienSDK.deleteUserData(); result.success(null) }
            // Form
            "trackFormStart"     -> onTrackFormStart(args, result)
            "trackFormSubmit"    -> onTrackFormSubmit(args, result)
            // Commerce
            "trackViewItem"        -> onTrackViewItem(args, result)
            "trackViewItemList"    -> onTrackViewItemList(args, result)
            "trackSelectItem"      -> onTrackSelectItem(args, result)
            "trackAddToCart"       -> onTrackAddToCart(args, result)
            "trackRemoveFromCart"  -> onTrackRemoveFromCart(args, result)
            "trackViewCart"        -> onTrackViewCart(args, result)
            "trackBeginCheckout"   -> onTrackBeginCheckout(args, result)
            "trackPurchase"        -> onTrackPurchase(args, result)
            "trackAddPaymentInfo"  -> onTrackAddPaymentInfo(args, result)
            "trackAddShippingInfo" -> onTrackAddShippingInfo(args, result)
            else                 -> result.notImplemented()
        }
    }

    // MARK: - Core handlers

    @Suppress("UNCHECKED_CAST")
    private fun onInitialize(args: Map<String, Any?>, result: Result) {
        val workspaceId = args["workspaceId"] as? String ?: return result.error("INVALID", "workspaceId missing", null)
        val apiKey      = args["apiKey"]      as? String ?: return result.error("INVALID", "apiKey missing", null)
        val endpointURL = args["endpointURL"] as? String ?: return result.error("INVALID", "endpointURL missing", null)
        val wsMap       = args["workspaceSettings"] as? Map<String, Any?> ?: return result.error("INVALID", "workspaceSettings missing", null)

        val config = CypienConfig(
            workspaceId          = workspaceId,
            apiKey               = apiKey,
            endpointURL          = endpointURL,
            workspaceSettings    = parseWorkspaceSettings(wsMap),
            debugMode            = args["debugMode"]            as? Boolean ?: false,
            emitInterval         = (args["emitInterval"]        as? Number)?.toLong() ?: 15L,
            autoInterceptNetwork = args["autoInterceptNetwork"] as? Boolean ?: false
        )
        appContext?.let { CypienSDK.initialize(it, config) }
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackScreen(args: Map<String, Any?>, result: Result) {
        val name = args["screenName"] as? String ?: return result.success(null)
        CypienSDK.trackScreen(name, args["title"] as? String,
                              args["params"] as? Map<String, Any>)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrack(args: Map<String, Any?>, result: Result) {
        val event = args["event"] as? String ?: return result.success(null)
        CypienSDK.track(event, args["params"] as? Map<String, Any>)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onSetUserProperties(args: Map<String, Any?>, result: Result) {
        val props = args["properties"] as? Map<String, Any> ?: return result.success(null)
        CypienSDK.setUserProperties(props)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackSearch(args: Map<String, Any?>, result: Result) {
        val query = args["query"] as? String ?: return result.success(null)
        CypienSDK.trackSearch(query, args["params"] as? Map<String, Any>)
        result.success(null)
    }

    private fun onHandleDeepLink(args: Map<String, Any?>, result: Result) {
        val url = args["url"] as? String ?: return result.success(null)
        DeepLinkManager.handle(Uri.parse(url))
        result.success(null)
    }

    // MARK: - Form handlers

    private fun onTrackFormStart(args: Map<String, Any?>, result: Result) {
        val formId = args["formId"] as? String ?: return result.success(null)
        CypienSDK.trackFormStart(formId, args["formName"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackFormSubmit(args: Map<String, Any?>, result: Result) {
        val formId = args["formId"] as? String ?: return result.success(null)
        val fields = (args["fields"] as? Map<String, Any?>)?.mapValues { it.value?.toString() ?: "" }
        CypienSDK.trackFormSubmit(formId, args["formName"] as? String, fields)
        result.success(null)
    }

    // MARK: - Commerce handlers

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewItem(args: Map<String, Any?>, result: Result) {
        val itemMap  = args["item"] as? Map<String, Any?> ?: return result.success(null)
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackViewItem(parseItem(itemMap), currency,
                                         (args["value"] as? Number)?.toDouble(),
                                         args["extraParams"] as? Map<String, Any>)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewItemList(args: Map<String, Any?>, result: Result) {
        val items = parseItems(args["items"])
        CypienSDK.commerce.trackViewItemList(items, args["listName"] as? String, args["listId"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackSelectItem(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: return result.success(null)
        CypienSDK.commerce.trackSelectItem(parseItem(itemMap), args["listName"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddToCart(args: Map<String, Any?>, result: Result) {
        val itemMap  = args["item"] as? Map<String, Any?> ?: return result.success(null)
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackAddToCart(parseItem(itemMap), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackRemoveFromCart(args: Map<String, Any?>, result: Result) {
        val itemMap  = args["item"] as? Map<String, Any?> ?: return result.success(null)
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackRemoveFromCart(parseItem(itemMap), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewCart(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackViewCart(parseItems(args["items"]), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackBeginCheckout(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackBeginCheckout(parseItems(args["items"]), currency,
                                              (args["value"] as? Number)?.toDouble(),
                                              args["coupon"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackPurchase(args: Map<String, Any?>, result: Result) {
        val txId     = args["transactionId"] as? String ?: return result.success(null)
        val currency = args["currency"]      as? String ?: return result.success(null)
        val value    = (args["value"] as? Number)?.toDouble() ?: return result.success(null)
        CypienSDK.commerce.trackPurchase(
            txId, parseItems(args["items"]), currency, value,
            (args["tax"]      as? Number)?.toDouble(),
            (args["shipping"] as? Number)?.toDouble(),
            args["coupon"]        as? String,
            args["paymentMethod"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddPaymentInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackAddPaymentInfo(parseItems(args["items"]), currency,
                                               (args["value"] as? Number)?.toDouble(),
                                               args["paymentType"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddShippingInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.trackAddShippingInfo(parseItems(args["items"]), currency,
                                                (args["value"] as? Number)?.toDouble(),
                                                args["shippingTier"] as? String)
        result.success(null)
    }

    // MARK: - Private helpers

    @Suppress("UNCHECKED_CAST")
    private fun parseItem(map: Map<String, Any?>): CypienItem = CypienItem(
        itemId       = map["itemId"]   as? String ?: "",
        itemName     = map["itemName"] as? String ?: "",
        currency     = map["currency"]     as? String,
        price        = (map["price"]        as? Number)?.toDouble(),
        quantity     = (map["quantity"]     as? Number)?.toInt(),
        itemBrand    = map["itemBrand"]    as? String,
        itemCategory = map["itemCategory"] as? String,
        itemVariant  = map["itemVariant"]  as? String,
        index        = (map["index"]        as? Number)?.toInt(),
        itemListId   = map["itemListId"]   as? String,
        itemListName = map["itemListName"] as? String,
        discount     = (map["discount"]     as? Number)?.toDouble(),
        coupon       = map["coupon"]       as? String
    )

    @Suppress("UNCHECKED_CAST")
    private fun parseItems(raw: Any?): List<CypienItem> =
        (raw as? List<Map<String, Any?>>)?.map(::parseItem) ?: emptyList()

    @Suppress("UNCHECKED_CAST")
    private fun parseWorkspaceSettings(map: Map<String, Any?>): CypienWorkspaceSettings {
        val pageMap  = map["pageSettings"] as? Map<String, Any?> ?: emptyMap()
        val pagesRaw = pageMap["pages"] as? List<Map<String, Any?>> ?: emptyList()
        val pages = pagesRaw.mapNotNull { p ->
            val path = p["path"] as? String ?: return@mapNotNull null
            CypienPageRule(path = path,
                           matchType = parseMatchType(p["matchType"] as? String),
                           type = parseScreenType(p["type"] as? String ?: "other"))
        }

        val convMap    = map["conversionSettings"] as? Map<String, Any?> ?: emptyMap()
        val formsRaw   = convMap["forms"] as? List<Map<String, Any?>> ?: emptyList()
        val forms = formsRaw.mapNotNull { f ->
            val formId = f["formId"] as? String ?: return@mapNotNull null
            val type   = parseGA4EventType(f["type"] as? String ?: "") ?: return@mapNotNull null
            CypienFormRule(formId = formId, type = type,
                           trackFieldDetails = f["trackFieldDetails"] as? Boolean ?: false)
        }

        val convEventsRaw = convMap["conversionEvents"] as? List<Map<String, Any?>> ?: emptyList()
        val convEvents = convEventsRaw.mapNotNull { c ->
            val type = parseGA4EventType(c["event"] as? String ?: "") ?: return@mapNotNull null
            CypienConversionRule(event = type, path = c["path"] as? String,
                                 matchType = parseMatchType(c["matchType"] as? String))
        }

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(conversionEvents = convEvents, forms = forms),
            networkPattern = map["networkPattern"] as? String
        )
    }

    private fun parseMatchType(raw: String?): CypienPathMatchType = when (raw) {
        "exact"      -> CypienPathMatchType.EXACT
        "startsWith" -> CypienPathMatchType.STARTS_WITH
        "endsWith"   -> CypienPathMatchType.ENDS_WITH
        "regex"      -> CypienPathMatchType.REGEX
        else         -> CypienPathMatchType.CONTAINS
    }

    private fun parseScreenType(raw: String): CypienScreenType = when (raw) {
        "detail"   -> CypienScreenType.DETAIL
        "list"     -> CypienScreenType.LIST
        "cart"     -> CypienScreenType.CART
        "checkout" -> CypienScreenType.CHECKOUT
        "search"   -> CypienScreenType.SEARCH
        "home"     -> CypienScreenType.HOME
        "form"     -> CypienScreenType.FORM
        else       -> CypienScreenType.OTHER
    }

    private fun parseGA4EventType(raw: String): CypienGA4EventType? =
        CypienGA4EventType.values().firstOrNull { it.value == raw }
}
