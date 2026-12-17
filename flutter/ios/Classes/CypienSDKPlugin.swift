import Flutter
import UIKit
import CypienSDK

// ── CypienSDKPlugin ────────────────────────────────────────────────────────
// Flutter MethodChannel handler — dispatches incoming calls to CypienSDK v2.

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
        case "initialize":                    onInitialize(args, result)
        case "trackScreen":                   onTrackScreen(args, result)
        case "track":                         onTrack(args, result)
        case "setUserId":                     onSetUserId(args, result)
        case "setUserProperties":             onSetUserProperties(args, result)
        case "resetUser":                     Cypien.shared.resetUser(); result(nil)
        case "forceNewSession":               Cypien.shared.startNewSession(); result(nil)
        case "trackSearch":                   onTrackSearch(args, result)
        case "handleDeepLink":                onHandleDeepLink(args, result)

        // MARK: Consent & GDPR
        case "setTrackingConsent":            onSetTrackingConsent(args, result)
        case "setLocationConsent":            onSetLocationConsent(args, result)
        case "optOut":                        Cypien.shared.optOut(); result(nil)
        case "optIn":                         Cypien.shared.optIn(); result(nil)
        case "deleteUserData":                Cypien.shared.deleteUserData(); result(nil)

        // MARK: Form
        case "trackFormStart":                onTrackFormStart(args, result)
        case "trackFormSubmit":               onTrackFormSubmit(args, result)

        // MARK: Commerce
        case "trackViewItem":                 onTrackViewItem(args, result)
        case "trackViewItemList":             onTrackViewItemList(args, result)
        case "trackSelectItem":               onTrackSelectItem(args, result)
        case "trackAddToCart":                onTrackAddToCart(args, result)
        case "trackRemoveFromCart":           onTrackRemoveFromCart(args, result)
        case "trackViewCart":                 onTrackViewCart(args, result)
        case "trackBeginCheckout":            onTrackBeginCheckout(args, result)
        case "trackPurchase":                 onTrackPurchase(args, result)
        case "trackAddPaymentInfo":           onTrackAddPaymentInfo(args, result)
        case "trackAddShippingInfo":          onTrackAddShippingInfo(args, result)

        // MARK: Experiment V2
        case "getExperimentArm":              onGetExperimentArm(args, result)
        case "getCachedExperimentArm":        onGetCachedExperimentArm(args, result)
        case "refreshExperimentsManifest":    onRefreshExperimentsManifest(args, result)
        case "trackExperimentExposure":       onTrackExperimentExposure(args, result)
        case "setExperimentPreviewOverride":  onSetExperimentPreviewOverride(args, result)
        case "clearExperimentPreviewOverride":
            Cypien.shared.experiments.clearPreviewOverride()
            result(nil)

        // MARK: JSON Recommendations
        case "fetchRecommendations":          onFetchRecommendations(args, result)
        case "fetchRecentlyViewed":           onFetchRecentlyViewed(args, result)
        case "recordViewedProduct":           onRecordViewedProduct(args, result)
        case "trackRecommendationImpression": onTrackRecommendationImpression(args, result)
        case "trackRecommendationClick":      onTrackRecommendationClick(args, result)

        // MARK: WebView Bridge
        case "getWebViewBridgeContext":       result(CypienWebViewBridge.bridgePayload())

        // MARK: GenUI In-App & Zero-Upload Studio
        case "showInAppPreview":
            let html = args["html"] as? String ?? ""
            let mode = (args["presentation"] as? String).flatMap(CypienInAppPresentation.init(rawString:)) ?? .popup
            let layerUid = args["layerUid"] as? String ?? "studio_preview"
            let name = args["name"] as? String ?? "Studio Preview"
            Cypien.shared.inApp.showPreview(html: html, presentation: mode, layerUid: layerUid, name: name)
            result(nil)
        case "refreshInAppManifest":
            Task {
                _ = await Cypien.shared.inApp.refreshManifest()
                DispatchQueue.main.async { result(nil) }
            }
        case "dismissInApp":
            Cypien.shared.inApp.dismiss()
            result(nil)
        case "studioPair":
            if let token = args["token"] as? String {
                Cypien.shared.studio.pair(sessionToken: token)
            }
            result(nil)
        case "studioUnpair":
            Cypien.shared.studio.unpair()
            result(nil)
        case "studioSnapCurrentScreen":
            Cypien.shared.studio.snapCurrentScreen(screenName: args["screenName"] as? String)
            result(nil)

        // Remote Control & Diagnostics (CYP-2141)
        case "getRemoteConfig":
            result(Cypien.shared.remoteConfig.toDictionary())
        case "isSdkEnabled":
            result(Cypien.shared.isSdkEnabled)
        case "isModuleEnabled":
            if let raw = args["module"] as? String, let mod = CypienRemoteModule(wireName: raw) {
                result(Cypien.shared.isModuleEnabled(mod))
            } else {
                result(false)
            }
        case "reportDiagnostic":
            let module = args["module"] as? String ?? "flutter"
            let severity = CypienDiagnosticSeverity(wireValue: args["severity"] as? String ?? "error")
            let errorCode = args["errorCode"] as? String ?? "UNKNOWN"
            let message = args["message"] as? String ?? ""
            let screenName = args["screenName"] as? String
            Cypien.shared.reportDiagnostic(
                module: module,
                severity: severity,
                errorCode: errorCode,
                message: message,
                screenName: screenName
            )
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: - Core handlers

    private func onInitialize(_ args: [String: Any], _ result: FlutterResult) {
        guard let config = CypienBridgeCodec.config(from: args) else {
            result(FlutterError(code: "INVALID_ARGS", message: "Missing required config fields", details: nil))
            return
        }
        Cypien.shared.initialize(config: config)
        result(nil)
    }

    private func onSetTrackingConsent(_ args: [String: Any], _ result: FlutterResult) {
        guard let granted = args["granted"] as? Bool else {
            result(FlutterError(code: "INVALID_ARGS", message: "Missing boolean 'granted'", details: nil))
            return
        }
        Cypien.shared.setTrackingConsent(granted)
        result(nil)
    }

    private func onSetLocationConsent(_ args: [String: Any], _ result: FlutterResult) {
        guard let granted = args["granted"] as? Bool else {
            result(FlutterError(code: "INVALID_ARGS", message: "Missing boolean 'granted'", details: nil))
            return
        }
        Cypien.shared.setLocationConsent(granted)
        result(nil)
    }

    private func onTrackScreen(_ args: [String: Any], _ result: FlutterResult) {
        guard let name = args["screenName"] as? String else { result(nil); return }
        let title = args["title"] as? String
        let params = args["params"] as? [String: Any]
        if let path = args["path"] as? String, !path.isEmpty {
            Cypien.shared.trackScreen(name, path: path, title: title, params: params)
        } else {
            Cypien.shared.trackScreen(name, title: title, params: params)
        }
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
        Cypien.shared.trackFormSubmit(
            formId: formId,
            formName: args["formName"] as? String,
            fields: args["fields"] as? [String: String]
        )
        result(nil)
    }

    // MARK: - Commerce handlers

    private func onTrackViewItem(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.viewItem(
            item: CypienBridgeCodec.item(from: itemMap),
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue,
            extraParams: args["extraParams"] as? [String: Any]
        )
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
        Cypien.shared.commerce.selectItem(
            item: CypienBridgeCodec.item(from: itemMap),
            listName: args["listName"] as? String
        )
        result(nil)
    }

    private func onTrackAddToCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.addToCart(
            item: CypienBridgeCodec.item(from: itemMap),
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue
        )
        result(nil)
    }

    private func onTrackRemoveFromCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let itemMap  = args["item"] as? [String: Any],
              let currency = args["currency"] as? String else { result(nil); return }
        Cypien.shared.commerce.removeFromCart(
            item: CypienBridgeCodec.item(from: itemMap),
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue
        )
        result(nil)
    }

    private func onTrackViewCart(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.viewCart(
            items: items,
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue
        )
        result(nil)
    }

    private func onTrackBeginCheckout(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.beginCheckout(
            items: items,
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue,
            coupon: args["coupon"] as? String
        )
        result(nil)
    }

    private func onTrackPurchase(_ args: [String: Any], _ result: FlutterResult) {
        guard let txId     = args["transactionId"] as? String,
              let currency = args["currency"]      as? String,
              let value    = (args["value"] as? NSNumber)?.doubleValue else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.purchase(
            transactionId: txId,
            items: items,
            currency: currency,
            value: value,
            tax: (args["tax"] as? NSNumber)?.doubleValue,
            shipping: (args["shipping"] as? NSNumber)?.doubleValue,
            coupon: args["coupon"] as? String,
            paymentMethod: args["paymentMethod"] as? String
        )
        result(nil)
    }

    private func onTrackAddPaymentInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.addPaymentInfo(
            items: items,
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue,
            paymentType: args["paymentType"] as? String
        )
        result(nil)
    }

    private func onTrackAddShippingInfo(_ args: [String: Any], _ result: FlutterResult) {
        guard let currency = args["currency"] as? String else { result(nil); return }
        let items = CypienBridgeCodec.items(from: args["items"])
        Cypien.shared.commerce.addShippingInfo(
            items: items,
            currency: currency,
            value: (args["value"] as? NSNumber)?.doubleValue,
            shippingTier: args["shippingTier"] as? String
        )
        result(nil)
    }

    // MARK: - Experiment V2 handlers

    private func onGetExperimentArm(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let key = args["experimentKey"] as? String, !key.isEmpty else {
            result(nil)
            return
        }
        Task {
            let assignment = await Cypien.shared.experiments.getArm(experimentKey: key)
            DispatchQueue.main.async {
                result(assignment?.toDictionary())
            }
        }
    }

    private func onGetCachedExperimentArm(_ args: [String: Any], _ result: FlutterResult) {
        guard let key = args["experimentKey"] as? String, !key.isEmpty else {
            result(nil)
            return
        }
        result(Cypien.shared.experiments.cachedArm(experimentKey: key)?.toDictionary())
    }

    private func onRefreshExperimentsManifest(_ args: [String: Any], _ result: @escaping FlutterResult) {
        let force = args["force"] as? Bool ?? true
        Task {
            _ = await Cypien.shared.experiments.refreshManifest(force: force)
            DispatchQueue.main.async {
                result(nil)
            }
        }
    }

    private func onTrackExperimentExposure(_ args: [String: Any], _ result: FlutterResult) {
        guard let key = args["experimentKey"] as? String, !key.isEmpty else {
            result(nil)
            return
        }
        let surface = args["surface"] as? String ?? "mobile_app"
        Cypien.shared.experiments.trackExposure(
            experimentKey: key,
            surface: surface,
            placementKey: args["placementKey"] as? String,
            bindingUid: args["bindingUid"] as? String,
            moduleType: args["moduleType"] as? String
        )
        result(nil)
    }

    private func onSetExperimentPreviewOverride(_ args: [String: Any], _ result: FlutterResult) {
        Cypien.shared.experiments.setPreviewOverride(args["armOverride"] as? String)
        result(nil)
    }

    // MARK: - Recommendations handlers

    private func onFetchRecommendations(_ args: [String: Any], _ result: @escaping FlutterResult) {
        guard let slotKey = args["slotKey"] as? String, !slotKey.isEmpty else {
            result(CypienRecommendationResult(slotKey: "").toDictionary())
            return
        }
        let sku = args["sku"] as? String
        let limit = (args["limit"] as? NSNumber)?.intValue
        Task {
            let reco = await Cypien.shared.recommendations.fetch(
                slotKey: slotKey,
                sku: sku,
                limit: limit
            )
            DispatchQueue.main.async {
                result(reco.toDictionary())
            }
        }
    }

    private func onFetchRecentlyViewed(_ args: [String: Any], _ result: @escaping FlutterResult) {
        let limit = (args["limit"] as? NSNumber)?.intValue ?? 10
        Task {
            let cards = await Cypien.shared.recommendations.fetchRecentlyViewed(limit: limit)
            DispatchQueue.main.async {
                result(cards.map { $0.toDictionary() })
            }
        }
    }

    private func onRecordViewedProduct(_ args: [String: Any], _ result: FlutterResult) {
        if let sku = args["sku"] as? String, !sku.isEmpty {
            Cypien.shared.recommendations.recordViewedProduct(sku: sku)
        }
        result(nil)
    }

    private func onTrackRecommendationImpression(_ args: [String: Any], _ result: FlutterResult) {
        guard let slotKey = args["slotKey"] as? String, !slotKey.isEmpty else {
            result(nil)
            return
        }
        let rawCards = args["cards"] as? [[String: Any]] ?? []
        let cards = rawCards.compactMap(CypienProductCard.fromDictionary)
        Cypien.shared.recommendations.trackImpression(
            slotKey: slotKey,
            cards: cards,
            strategy: args["strategy"] as? String,
            listingUid: args["listingUid"] as? String
        )
        result(nil)
    }

    private func onTrackRecommendationClick(_ args: [String: Any], _ result: FlutterResult) {
        guard let slotKey = args["slotKey"] as? String, !slotKey.isEmpty,
              let rawCard = args["card"] as? [String: Any],
              let card = CypienProductCard.fromDictionary(rawCard) else {
            result(nil)
            return
        }
        Cypien.shared.recommendations.trackClick(
            slotKey: slotKey,
            card: card,
            rank: (args["rank"] as? NSNumber)?.intValue,
            strategy: args["strategy"] as? String,
            listingUid: args["listingUid"] as? String
        )
        result(nil)
    }
}
