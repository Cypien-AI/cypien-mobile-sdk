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
        case "resetUser":          CypienSDK.shared.resetUser(); result(nil)
        case "forceNewSession":    CypienSDK.shared.startNewSession(); result(nil)
        case "trackSearch":        onTrackSearch(args, result)
        case "handleDeepLink":     onHandleDeepLink(args, result)
        // MARK: GDPR
        case "optOut":             CypienSDK.shared.optOut(); result(nil)
        case "optIn":              CypienSDK.shared.optIn(); result(nil)
        case "deleteUserData":     CypienSDK.shared.deleteUserData(); result(nil)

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
        guard
            let workspaceId = args["workspaceId"] as? String,
            let apiKey      = args["apiKey"]       as? String,
            let endpointStr = args["endpointURL"]  as? String,
            let endpointURL = URL(string: endpointStr)
        else { result(FlutterError(code: "INVALID_ARGS", message: "Missing required config fields", details: nil)); return }

        let workspaceSettings = (args["workspaceSettings"] as? [String: Any])
            .map { parseWorkspaceSettings($0) }

        let config = CypienConfig(
            workspaceId:          workspaceId,
            apiKey:               apiKey,
            endpointURL:          endpointURL,
            workspaceSettings:    workspaceSettings,
            debugMode:            args["debugMode"]            as? Bool         ?? false,
            emitInterval:         args["emitInterval"]         as? TimeInterval ?? 15,
            autoInterceptNetwork: args["autoInterceptNetwork"] as? Bool         ?? false
        )
        CypienSDK.shared.initialize(config: config)
        result(nil)
    }

    private func onTrackScreen(_ args: [String: Any], _ result: FlutterResult) {
        guard let name = args["screenName"] as? String else { result(nil); return }
        CypienSDK.shared.trackScreen(name,
                                     title: args["title"] as? String,
                                     params: args["params"] as? [String: Any])
        result(nil)
    }

    private func onTrack(_ args: [String: Any], _ result: FlutterResult) {
        guard let event = args["event"] as? String else { result(nil); return }
        CypienSDK.shared.track(event: event, parameters: args["params"] as? [String: Any])
        result(nil)
    }

    private func onSetUserId(_ args: [String: Any], _ result: FlutterResult) {
        if let uid = args["userId"] as? String { CypienSDK.shared.setUserId(uid) }
        result(nil)
    }

    private func onSetUserProperties(_ args: [String: Any], _ result: FlutterResult) {
        if let props = args["properties"] as? [String: Any] { CypienSDK.shared.setUserProperties(props) }
        result(nil)
    }

    private func onTrackSearch(_ args: [String: Any], _ result: FlutterResult) {
        guard let query = args["query"] as? String else { result(nil); return }
        CypienSDK.shared.trackSearch(query, params: args["params"] as? [String: Any])
        result(nil)
    }

    private func onHandleDeepLink(_ args: [String: Any], _ result: FlutterResult) {
        if let urlStr = args["url"] as? String, let url = URL(string: urlStr) {
            CypienSDK.shared.handleDeepLink(url)
        }
        result(nil)
    }

    // MARK: - Form handlers

    private func onTrackFormStart(_ args: [String: Any], _ result: FlutterResult) {
        guard let formId = args["formId"] as? String else { result(nil); return }
        CypienSDK.shared.trackFormStart(formId: formId, formName: args["formName"] as? String)
        result(nil)
    }

    private func onTrackFormSubmit(_ args: [String: Any], _ result: FlutterResult) {
        guard let formId = args["formId"] as? String else { result(nil); return }
        CypienSDK.shared.trackFormSubmit(formId: formId,
                                         formName: args["formName"] as? String,
                                         fields: args["fields"] as? [String: String])
        result(nil)
    }

    // MARK: - Commerce handlers

    private func onTrackViewItem(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        CypienSDK.shared.commerce.viewItem(
            item: parseItem(itemMap), currency: currency,
            value: args["value"] as? Double,
            extraParams: args["extraParams"] as? [String: Any])
        result(nil)
    }

    private func onTrackViewItemList(_ args: [String: Any], _ result: FlutterResult) {
        let items    = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        let listName = args["listName"] as? String
        let listId   = args["listId"]   as? String
        CypienSDK.shared.commerce.viewItemList(items: items, listName: listName, listId: listId)
        result(nil)
    }

    private func onTrackSelectItem(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap = args["item"] as? [String: Any] else { result(nil); return }
        CypienSDK.shared.commerce.selectItem(item: parseItem(itemMap), listName: args["listName"] as? String)
        result(nil)
    }

    private func onTrackAddToCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        CypienSDK.shared.commerce.addToCart(item: parseItem(itemMap), currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackRemoveFromCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        CypienSDK.shared.commerce.removeFromCart(item: parseItem(itemMap), currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackViewCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        CypienSDK.shared.commerce.viewCart(items: items, currency: currency, value: args["value"] as? Double)
        result(nil)
    }

    private func onTrackBeginCheckout(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        CypienSDK.shared.commerce.beginCheckout(items: items, currency: currency,
                                                value: args["value"] as? Double,
                                                coupon: args["coupon"] as? String)
        result(nil)
    }

    private func onTrackPurchase(_ args: [String: Any], _ result: FlutterResult) {
        guard let txId     = args["transactionId"] as? String,
              let currency = args["currency"]      as? String,
              let value    = args["value"]         as? Double else { result(nil); return }
        let items = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        CypienSDK.shared.commerce.purchase(
            transactionId: txId, items: items, currency: currency, value: value,
            tax:           args["tax"]           as? Double,
            shipping:      args["shipping"]      as? Double,
            coupon:        args["coupon"]        as? String,
            paymentMethod: args["paymentMethod"] as? String)
        result(nil)
    }

    private func onTrackAddPaymentInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        CypienSDK.shared.commerce.addPaymentInfo(items: items, currency: currency,
                                                 value: args["value"] as? Double,
                                                 paymentType: args["paymentType"] as? String)
        result(nil)
    }

    private func onTrackAddShippingInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = (args["items"] as? [[String: Any]] ?? []).map(parseItem)
        CypienSDK.shared.commerce.addShippingInfo(items: items, currency: currency,
                                                  value: args["value"] as? Double,
                                                  shippingTier: args["shippingTier"] as? String)
        result(nil)
    }

    // MARK: - Private helpers

    private func parseItem(_ d: [String: Any]) -> CypienItem {
        CypienItem(
            itemId:       d["itemId"]       as? String ?? "",
            itemName:     d["itemName"]     as? String ?? "",
            currency:     d["currency"]     as? String,
            price:        d["price"]        as? Double,
            quantity:     d["quantity"]     as? Int,
            itemBrand:    d["itemBrand"]    as? String,
            itemCategory: d["itemCategory"] as? String,
            itemVariant:  d["itemVariant"]  as? String,
            index:        d["index"]        as? Int,
            itemListId:   d["itemListId"]   as? String,
            itemListName: d["itemListName"] as? String,
            discount:     d["discount"]     as? Double,
            coupon:       d["coupon"]       as? String
        )
    }

    private func parseWorkspaceSettings(_ d: [String: Any]) -> CypienWorkspaceSettings {
        let pagesRaw = (d["pageSettings"] as? [String: Any])?["pages"] as? [[String: Any]] ?? []
        let pages: [CypienPageRule] = pagesRaw.compactMap { p in
            guard let path = p["path"] as? String,
                  let typeStr = p["type"] as? String else { return nil }
            return CypienPageRule(path: path,
                                  matchType: parseMatchType(p["matchType"] as? String),
                                  type: parseScreenType(typeStr))
        }

        let convDict = d["conversionSettings"] as? [String: Any] ?? [:]

        let screensRaw = convDict["conversionEvents"] as? [[String: Any]] ?? []
        let screens: [CypienScreenConversionRule] = screensRaw.compactMap { c in
            guard let rawType = c["event"] as? String,
                  let eventType = CypienGA4EventType(rawValue: rawType),
                  let path = c["path"] as? String else { return nil }
            return CypienScreenConversionRule(type: eventType, path: path,
                                              matchType: parseMatchType(c["matchType"] as? String))
        }

        let formsRaw = convDict["forms"] as? [[String: Any]] ?? []
        let forms: [CypienFormConversionRule] = formsRaw.compactMap { f in
            guard let formId = f["formId"] as? String,
                  let rawType = f["type"] as? String,
                  let eventType = CypienGA4EventType(rawValue: rawType) else { return nil }
            return CypienFormConversionRule(type: eventType, formId: formId,
                                            name: f["name"] as? String,
                                            trackFieldDetails: f["trackFieldDetails"] as? Bool ?? false)
        }

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(pages: pages),
            conversionSettings: CypienWorkspaceConversionSettings(screens: screens, forms: forms)
        )
    }

    private func parseMatchType(_ raw: String?) -> CypienPathMatchType {
        switch raw {
        case "exact":      return .exact
        case "startsWith": return .startsWith
        case "endsWith":   return .endsWith
        case "regex":      return .regex
        default:           return .contains
        }
    }

    private func parseScreenType(_ raw: String) -> CypienScreenType {
        switch raw {
        case "detail":   return .detail
        case "list":     return .list
        case "cart":     return .cart
        case "checkout": return .checkout
        case "search":   return .search
        case "home":     return .home
        case "form":     return .form
        default:         return .other
        }
    }
}
