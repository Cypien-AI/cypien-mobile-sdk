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
            "forceNewSession"    -> { CypienSDK.startNewSession(); result.success(null) }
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
        val config = CypienBridgeCodec.config(args)
            ?: return result.error("INVALID", "Missing required config fields", null)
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
        CypienSDK.commerce.viewItem(CypienBridgeCodec.item(itemMap), currency,
                                    (args["value"] as? Number)?.toDouble(),
                                    args["extraParams"] as? Map<String, Any>)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewItemList(args: Map<String, Any?>, result: Result) {
        val items = CypienBridgeCodec.items(args["items"])
        CypienSDK.commerce.viewItemList(items, args["listName"] as? String, args["listId"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackSelectItem(args: Map<String, Any?>, result: Result) {
        val itemMap = args["item"] as? Map<String, Any?> ?: return result.success(null)
        CypienSDK.commerce.selectItem(CypienBridgeCodec.item(itemMap), args["listName"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddToCart(args: Map<String, Any?>, result: Result) {
        val itemMap  = args["item"] as? Map<String, Any?> ?: return result.success(null)
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.addToCart(CypienBridgeCodec.item(itemMap), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackRemoveFromCart(args: Map<String, Any?>, result: Result) {
        val itemMap  = args["item"] as? Map<String, Any?> ?: return result.success(null)
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.removeFromCart(CypienBridgeCodec.item(itemMap), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackViewCart(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.viewCart(CypienBridgeCodec.items(args["items"]), currency, (args["value"] as? Number)?.toDouble())
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackBeginCheckout(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.beginCheckout(CypienBridgeCodec.items(args["items"]), currency,
                                         (args["value"] as? Number)?.toDouble(),
                                         args["coupon"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackPurchase(args: Map<String, Any?>, result: Result) {
        val txId     = args["transactionId"] as? String ?: return result.success(null)
        val currency = args["currency"]      as? String ?: return result.success(null)
        val value    = (args["value"] as? Number)?.toDouble() ?: return result.success(null)
        CypienSDK.commerce.purchase(
            txId, CypienBridgeCodec.items(args["items"]), currency, value,
            (args["tax"]      as? Number)?.toDouble(),
            (args["shipping"] as? Number)?.toDouble(),
            args["coupon"]        as? String,
            args["paymentMethod"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddPaymentInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.addPaymentInfo(CypienBridgeCodec.items(args["items"]), currency,
                                          (args["value"] as? Number)?.toDouble(),
                                          args["paymentType"] as? String)
        result.success(null)
    }

    @Suppress("UNCHECKED_CAST")
    private fun onTrackAddShippingInfo(args: Map<String, Any?>, result: Result) {
        val currency = args["currency"] as? String ?: return result.success(null)
        CypienSDK.commerce.addShippingInfo(CypienBridgeCodec.items(args["items"]), currency,
                                           (args["value"] as? Number)?.toDouble(),
                                           args["shippingTier"] as? String)
        result.success(null)
    }

}
