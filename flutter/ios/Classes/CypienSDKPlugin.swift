import Flutter
import UIKit
import CypienSDK

// ── CypienSDKPlugin ────────────────────────────────────────────────────────
// Flutter MethodChannel handler — dispatches incoming calls to CypienSDK.

public class CypienSDKPlugin: NSObject, FlutterPlugin {

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "io.cypien.sdk/methods",
            binaryMessenger: registrar.messenger()
        )
        let instance = CypienSDKPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {

        // MARK: Core
        case "initialize":         onInitialize(args, result)
        case "trackScreen":        onTrackScreen(args, result)
        case "track":              onTrack(args, result)
        case "setUserId":          onSetUserId(args, result)
        case "setUserProperties":  onSetUserProperties(args, result)
        case "resetUser":          Cypien.shared.resetUser(); result(nil)
        case "forceNewSession":    Cypien.shared.startNewSession(); result(nil)
        case "trackSearch":        onTrackSearch(args, result)
        case "handleDeepLink":     onHandleDeepLink(args, result)
        // MARK: GDPR
        case "optOut":             Cypien.shared.optOut(); result(nil)
        case "optIn":              Cypien.shared.optIn(); result(nil)
        case "deleteUserData":     Cypien.shared.deleteUserData(); result(nil)

        // MARK: Form
        case "trackFormStart":     onTrackFormStart(args, result)
        case "trackFormSubmit":    onTrackFormSubmit(args, result)

        // MARK: Commerce
        case "trackViewItem":         onTrackViewItem(args, result)
        case "trackViewItemList":     onTrackViewItemList(args, result)
        case "trackSelectItem":       onTrackSelectItem(args, result)
        case "trackAddToCart":        onTrackAddToCart(args, result)
        case "trackRemoveFromCart":   onTrackRemoveFromCart(args, result)
        case "trackViewCart":         onTrackViewCart(args, result)
        case "trackBeginCheckout":    onTrackBeginCheckout(args, result)
        case "trackPurchase":         onTrackPurchase(args, result)
        case "trackAddPaymentInfo":   onTrackAddPaymentInfo(args, result)
        case "trackAddShippingInfo":  onTrackAddShippingInfo(args, result)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Core handlers

    private func onInitialize(_ args: [String: Any], _ result: FlutterResult) {
        guard let config = CypienBridgeCodec.config(from: args)
        else { result(FlutterError(code: "INVALID_ARGS", message: "Missing required config fields", details: nil)); return }
        Cypien.shared.initialize(config: config)
        result(nil)
    }

    private func onTrackScreen(_ args: [String: Any], _ result: FlutterResult) {
        guard let name = args["screenName"] as? String else { result(nil); return }
        Cypien.shared.trackScreen(name,
                                     title: args["title"] as? String,
                                     params: args["params"] as? [String: Any])
        result(nil)
    }

    private func onTrack(_ args: [String: Any], _ result: FlutterResult) {
        guard let event = args["event"] as? String else { result(nil); return }
        Cypien.shared.track(event: event, parameters: args["params"] as? [String: Any])
        result(nil)
    }

    private func onSetUserId(_ args: [String: Any], _ result: FlutterResult) {
        if let uid = args["userId"] as? String { Cypien.shared.setUserId(uid) }
        result(nil)
    }

    private func onSetUserProperties(_ args: [String: Any], _ result: FlutterResult) {
        if let props = args["properties"] as? [String: Any] { Cypien.shared.setUserProperties(props) }
        result(nil)
    }

    private func onTrackSearch(_ args: [String: Any], _ result: FlutterResult) {
        guard let query = args["query"] as? String else { result(nil); return }
        Cypien.shared.trackSearch(query, params: args["params"] as? [String: Any])
        result(nil)
    }

    private func onHandleDeepLink(_ args: [String: Any], _ result: FlutterResult) {
        if let urlStr = args["url"] as? String, let url = URL(string: urlStr) {
            Cypien.shared.handleDeepLink(url)
        }
        result(nil)
    }

    // MARK: - Form handlers

    private func onTrackFormStart(_ args: [String: Any], _ result: FlutterResult) {
        guard let formId = args["formId"] as? String else { result(nil); return }
        Cypien.shared.trackFormStart(formId: formId, formName: args["formName"] as? String)
        result(nil)
    }

    private func onTrackFormSubmit(_ args: [String: Any], _ result: FlutterResult) {
        guard let formId = args["formId"] as? String else { result(nil); return }
        Cypien.shared.trackFormSubmit(formId: formId,
                                         formName: args["formName"] as? String,
                                         fields: args["fields"] as? [String: String])
        result(nil)
    }

    // MARK: - Commerce handlers

    private func onTrackViewItem(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.viewItem(
            item: CypienBridgeCodec.item(from: itemMap), currency: currency,
            value: args["value"] as? Double,
            extraParams: args["extraParams"] as? [String: Any])
        result(nil)
    }

    private func onTrackViewItemList(_ args: [String: Any], _ result: FlutterResult) {
        let items    = CypienBridgeCodec.items(from: args["items"])
        let listName = args["listName"] as? String
        let listId   = args["listId"]   as? String
        Cypien.shared.commerce.viewItemList(items: items, listName: listName, listId: listId)
        result(nil)
    }

    private func onTrackSelectItem(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap = args["item"] as? [String: Any] else { result(nil); return }
        Cypien.shared.commerce.selectItem(item: CypienBridgeCodec.item(from: itemMap), listName: args["listName"] as? String)
        result(nil)
    }

    private func onTrackAddToCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.addToCart(item: CypienBridgeCodec.item(from: itemMap), currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackRemoveFromCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.removeFromCart(item: CypienBridgeCodec.item(from: itemMap), currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackViewCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.viewCart(items: items, currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackBeginCheckout(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.beginCheckout(items: items, currency: currency,
                                                value: args["value"] as? Double,
                                                coupon: args["coupon"] as? String)
        result(nil)
    }

    private func onTrackPurchase(_ args: [String: Any], _ result: FlutterResult) {
        guard let txId     = args["transactionId"] as? String,
              let currency = args["currency"]      as? String,
              let value    = args["value"]         as? Double else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.purchase(
            transactionId: txId, items: items, currency: currency, value: value,
            tax:           args["tax"]           as? Double,
            shipping:      args["shipping"]      as? Double,
            coupon:        args["coupon"]        as? String,
            paymentMethod: args["paymentMethod"] as? String)
        result(nil)
    }

    private func onTrackAddPaymentInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.addPaymentInfo(items: items, currency: currency,
                                                 value: args["value"] as? Double,
                                                 paymentType: args["paymentType"] as? String)
        result(nil)
    }

    private func onTrackAddShippingInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.addShippingInfo(items: items, currency: currency,
                                                  value: args["value"] as? Double,
                                                  shippingTier: args["shippingTier"] as? String)
        result(nil)
    }

}
