import Foundation
import CypienSDK   // native iOS SDK module
import React       // RCTEventEmitter

// ── CypienRNBridge ─────────────────────────────────────────────────────────
// @objc class exposed to Objective-C so CypienSDKModule.mm can call it.
// Converts NSDictionary / NSArray payloads from JS into native SDK types.

@objc public class CypienRNBridge: NSObject {

    // MARK: - Initialize

    @objc public static func initialize(config: NSDictionary) {
        guard let sdkConfig = CypienBridgeCodec.config(from: config) else {
            print("[CypienRNBridge] initialize: missing required config fields")
            return
        }
        Cypien.shared.initialize(config: sdkConfig)
    }

    // MARK: - Screen / Event

    @objc public static func trackScreen(_ screenName: String,
                                          title: String?,
                                          params: NSDictionary?) {
        Cypien.shared.trackScreen(screenName, title: title, params: params as? [String: Any])
    }

    @objc public static func track(_ event: String, params: NSDictionary?) {
        Cypien.shared.track(event: event, parameters: params as? [String: Any])
    }

    // MARK: - User

    @objc public static func setUserId(_ userId: String) {
        Cypien.shared.setUserId(userId)
    }

    @objc public static func setUserProperties(_ properties: NSDictionary) {
        guard let props = properties as? [String: Any] else { return }
        Cypien.shared.setUserProperties(props)
    }

    @objc public static func resetUser() { Cypien.shared.resetUser() }

    @objc public static func setTrackingConsent(_ granted: Bool) {
        Cypien.shared.setTrackingConsent(granted)
    }

    @objc public static func setLocationConsent(_ granted: Bool) {
        Cypien.shared.setLocationConsent(granted)
    }

    @objc public static func getWebViewBridgeContext(_ resolve: @escaping RCTPromiseResolveBlock,
                                                     rejecter reject: RCTPromiseRejectBlock) {
        resolve(CypienWebViewBridge.bridgePayload())
    }

    @objc public static func optOut() { Cypien.shared.optOut() }

    @objc public static func optIn() { Cypien.shared.optIn() }

    @objc public static func deleteUserData() { Cypien.shared.deleteUserData() }

    // MARK: - Session

    @objc public static func forceNewSession() { Cypien.shared.startNewSession() }

    // MARK: - Search

    @objc public static func trackSearch(_ query: String, params: NSDictionary?) {
        Cypien.shared.trackSearch(query, params: params as? [String: Any])
    }

    // MARK: - Deep Link

    @objc public static func handleDeepLink(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        Cypien.shared.handleDeepLink(url)
    }

    // MARK: - Form

    @objc public static func trackFormStart(_ formId: String, formName: String?) {
        Cypien.shared.trackFormStart(formId: formId, formName: formName)
    }

    @objc public static func trackFormSubmit(_ formId: String,
                                              formName: String?,
                                              fields: NSDictionary?) {
        Cypien.shared.trackFormSubmit(formId: formId,
                                         formName: formName,
                                         fields: fields as? [String: String])
    }

    // MARK: - E-Commerce

    @objc public static func trackViewItem(_ itemDict: NSDictionary,
                                            currency: String,
                                            value: NSNumber?,
                                            extraParams: NSDictionary?) {
        Cypien.shared.commerce.viewItem(
            item: CypienBridgeCodec.item(from: itemDict), currency: currency,
            value: value?.doubleValue,
            extraParams: extraParams as? [String: Any])
    }

    @objc public static func trackViewItemList(_ items: NSArray,
                                                listName: String?,
                                                listId: String?) {
        Cypien.shared.commerce.viewItemList(
            items: CypienBridgeCodec.items(from: items),
            listName: listName, listId: listId)
    }

    @objc public static func trackSelectItem(_ itemDict: NSDictionary, listName: String?) {
        Cypien.shared.commerce.selectItem(item: CypienBridgeCodec.item(from: itemDict), listName: listName)
    }

    @objc public static func trackAddToCart(_ itemDict: NSDictionary,
                                             currency: String,
                                             value: NSNumber?) {
        Cypien.shared.commerce.addToCart(
            item: CypienBridgeCodec.item(from: itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackRemoveFromCart(_ itemDict: NSDictionary,
                                                  currency: String,
                                                  value: NSNumber?) {
        Cypien.shared.commerce.removeFromCart(
            item: CypienBridgeCodec.item(from: itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackViewCart(_ items: NSArray,
                                            currency: String,
                                            value: NSNumber?) {
        Cypien.shared.commerce.viewCart(
            items: CypienBridgeCodec.items(from: items),
            currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackBeginCheckout(_ items: NSArray,
                                                 currency: String,
                                                 value: NSNumber?,
                                                 coupon: String?) {
        Cypien.shared.commerce.beginCheckout(
            items: CypienBridgeCodec.items(from: items),
            currency: currency, value: value?.doubleValue, coupon: coupon)
    }

    @objc public static func trackPurchase(_ transactionId: String,
                                            items: NSArray,
                                            currency: String,
                                            value: Double,
                                            tax: NSNumber?,
                                            shipping: NSNumber?,
                                            coupon: String?,
                                            paymentMethod: String?) {
        Cypien.shared.commerce.purchase(
            transactionId: transactionId,
            items:    CypienBridgeCodec.items(from: items),
            currency: currency, value: value,
            tax:      tax?.doubleValue,
            shipping: shipping?.doubleValue,
            coupon:   coupon,
            paymentMethod: paymentMethod)
    }

    @objc public static func trackAddPaymentInfo(_ items: NSArray,
                                                  currency: String,
                                                  value: NSNumber?,
                                                  paymentType: String?) {
        Cypien.shared.commerce.addPaymentInfo(
            items: CypienBridgeCodec.items(from: items),
            currency: currency, value: value?.doubleValue, paymentType: paymentType)
    }

    @objc public static func trackAddShippingInfo(_ items: NSArray,
                                                   currency: String,
                                                   value: NSNumber?,
                                                   shippingTier: String?) {
        Cypien.shared.commerce.addShippingInfo(
            items: CypienBridgeCodec.items(from: items),
            currency: currency, value: value?.doubleValue, shippingTier: shippingTier)
    }

    // MARK: - Interest (Phase 2)

    @objc public static func getCurrentInterest(_ resolve: @escaping RCTPromiseResolveBlock,
                                                  rejecter reject: RCTPromiseRejectBlock) {
        resolve(Cypien.shared.currentInterest)
    }

    @objc public static func getCurrentSubInterests(_ resolve: @escaping RCTPromiseResolveBlock,
                                                      rejecter reject: RCTPromiseRejectBlock) {
        resolve(Cypien.shared.currentSubInterests)
    }

    @objc public static func interestDetect(_ source: String,
                                              userType: String,
                                              trigger: String) {
        Cypien.shared.interestDetect(source: source, userType: userType, trigger: trigger)
    }

    // MARK: - Content (Phase 2)

    @objc public static func fetchDescription(_ sku: String,
                                                tag: String,
                                                category: String?,
                                                lang: String?,
                                                resolver resolve: @escaping RCTPromiseResolveBlock,
                                                rejecter reject: @escaping RCTPromiseRejectBlock) {
        // Register one-shot callback, then trigger fetch
        let rnTag = "__rn_desc_\(UUID().uuidString)"
        Cypien.shared.content.onContentReady(tag: rnTag) { result in
            resolve(Self.contentResultToDict(result))
        }
        Cypien.shared.content.fetchDescription(sku: sku, tag: rnTag, category: category, lang: lang)
    }

    @objc public static func fetchImage(_ tag: String,
                                          lang: String?,
                                          resolver resolve: @escaping RCTPromiseResolveBlock,
                                          rejecter reject: @escaping RCTPromiseRejectBlock) {
        let rnTag = "__rn_img_\(UUID().uuidString)"
        Cypien.shared.content.onContentReady(tag: rnTag) { result in
            resolve(Self.contentResultToDict(result))
        }
        Cypien.shared.content.fetchImage(tag: rnTag, lang: lang)
    }

    // MARK: - A/B Test (Phase 3)

    @objc public static func abTestIsInVariant(_ testUid: String,
                                                resolver resolve: @escaping RCTPromiseResolveBlock,
                                                rejecter reject: RCTPromiseRejectBlock) {
        resolve(Cypien.shared.abTest.isInVariant(testUid))
    }

    @objc public static func abTestGetVariant(_ testUid: String,
                                               resolver resolve: @escaping RCTPromiseResolveBlock,
                                               rejecter reject: RCTPromiseRejectBlock) {
        resolve(Cypien.shared.abTest.getVariant(testUid))
    }

    @objc public static func abTestEvaluate(_ screenName: String, sku: String?) {
        Cypien.shared.abTest.evaluate(screenName: screenName, sku: sku)
    }

    // MARK: - Experiment V2 (Phase 2)

    @objc public static func getExperimentArm(_ experimentKey: String,
                                              resolver resolve: @escaping RCTPromiseResolveBlock,
                                              rejecter reject: @escaping RCTPromiseRejectBlock) {
        Task {
            let assignment = await Cypien.shared.experiments.getArm(experimentKey: experimentKey)
            resolve(assignment?.toDictionary())
        }
    }

    @objc public static func trackExperimentExposure(_ experimentKey: String,
                                                     surface: String,
                                                     placementKey: String?) {
        Cypien.shared.experiments.trackExposure(
            experimentKey: experimentKey,
            surface: surface,
            placementKey: placementKey
        )
    }

    // MARK: - Recommendations (Phase 2)

    @objc public static func fetchRecommendations(_ slotKey: String,
                                                  sku: String?,
                                                  limit: NSNumber?,
                                                  resolver resolve: @escaping RCTPromiseResolveBlock,
                                                  rejecter reject: @escaping RCTPromiseRejectBlock) {
        Task {
            let result = await Cypien.shared.recommendations.fetch(
                slotKey: slotKey,
                sku: sku,
                limit: limit?.intValue
            )
            resolve(result.toDictionary())
        }
    }

    @objc public static func fetchRecentlyViewed(_ limit: NSNumber,
                                                 resolver resolve: @escaping RCTPromiseResolveBlock,
                                                 rejecter reject: @escaping RCTPromiseRejectBlock) {
        Task {
            let cards = await Cypien.shared.recommendations.fetchRecentlyViewed(limit: limit.intValue)
            resolve(cards.map { $0.toDictionary() })
        }
    }

    @objc public static func trackRecommendationImpression(_ slotKey: String,
                                                           cards: NSArray,
                                                           strategy: String?,
                                                           listingUid: String?) {
        let parsed = cards.compactMap { ($0 as? [String: Any]).flatMap(CypienProductCard.fromDictionary) }
        Cypien.shared.recommendations.trackImpression(
            slotKey: slotKey,
            cards: parsed,
            strategy: strategy,
            listingUid: listingUid
        )
    }

    @objc public static func trackRecommendationClick(_ slotKey: String,
                                                      card: NSDictionary,
                                                      rank: NSNumber?,
                                                      strategy: String?,
                                                      listingUid: String?) {
        guard let dict = card as? [String: Any],
              let parsed = CypienProductCard.fromDictionary(dict) else { return }
        Cypien.shared.recommendations.trackClick(
            slotKey: slotKey,
            card: parsed,
            rank: rank?.intValue,
            strategy: strategy,
            listingUid: listingUid
        )
    }

    // MARK: - GenUI In-App & Zero-Upload Studio (Phase 3)

    @objc public static func showInAppPreview(_ html: String,
                                              presentation: String?,
                                              layerUid: String?,
                                              name: String?) {
        let mode = presentation.flatMap(CypienInAppPresentation.init(rawString:)) ?? .popup
        Cypien.shared.inApp.showPreview(
            html: html,
            presentation: mode,
            layerUid: layerUid ?? "studio_preview",
            name: name ?? "Studio Preview"
        )
    }

    @objc public static func refreshInAppManifest(_ resolve: @escaping RCTPromiseResolveBlock,
                                                  rejecter reject: @escaping RCTPromiseRejectBlock) {
        Task {
            _ = await Cypien.shared.inApp.refreshManifest()
            resolve(nil)
        }
    }

    @objc public static func dismissInApp() {
        Cypien.shared.inApp.dismiss()
    }

    @objc public static func studioPair(_ token: String) {
        Cypien.shared.studio.pair(sessionToken: token)
    }

    @objc public static func studioUnpair() {
        Cypien.shared.studio.unpair()
    }

    @objc public static func studioSnapCurrentScreen(_ screenName: String?) {
        Cypien.shared.studio.snapCurrentScreen(screenName: screenName)
    }

    // MARK: - Remote Control & Diagnostics (CYP-2141)

    @objc public static func getRemoteConfig(
        _ resolve: RCTPromiseResolveBlock,
        rejecter reject: RCTPromiseRejectBlock
    ) {
        resolve(Cypien.shared.remoteConfig.toDictionary())
    }

    @objc public static func isSdkEnabled(
        _ resolve: RCTPromiseResolveBlock,
        rejecter reject: RCTPromiseRejectBlock
    ) {
        resolve(Cypien.shared.isSdkEnabled)
    }

    @objc public static func isModuleEnabled(
        _ moduleName: String,
        resolver resolve: RCTPromiseResolveBlock,
        rejecter reject: RCTPromiseRejectBlock
    ) {
        guard let mod = CypienRemoteModule(wireName: moduleName) else {
            resolve(false)
            return
        }
        resolve(Cypien.shared.isModuleEnabled(mod))
    }

    @objc public static func reportDiagnostic(
        _ module: String,
        severity: String,
        errorCode: String,
        message: String,
        screenName: String?
    ) {
        Cypien.shared.reportDiagnostic(
            module: module,
            severity: CypienDiagnosticSeverity(wireValue: severity),
            errorCode: errorCode,
            message: message,
            screenName: screenName
        )
    }

    // MARK: - Event Listeners (Phase 2-4)

    @objc public static func wireEventListeners(emitter: RCTEventEmitter) {
        // Interest updates
        Cypien.shared.onInterestUpdated { interest in
            emitter.sendEvent(withName: "CypienInterestUpdated", body: interest)
        }

        // Dynamic content actions
        Cypien.shared.dynamicContent.onAction { action in
            var dict: [String: Any] = [:]
            switch action {
            case .show(let tag, let content):
                dict["type"] = "show"
                dict["tag"] = tag
                if let c = content {
                    dict["content"] = ["type": c.type, "url": c.url as Any, "text": c.text as Any, "link": c.link as Any]
                }
            case .hide(let tag):
                dict["type"] = "hide"
                dict["tag"] = tag
            case .replace(let tag, let content):
                dict["type"] = "replace"
                dict["tag"] = tag
                if let c = content {
                    dict["content"] = ["type": c.type, "url": c.url as Any, "text": c.text as Any, "link": c.link as Any]
                }
            }
            emitter.sendEvent(withName: "CypienDynamicAction", body: dict)
        }

        Cypien.shared.dynamicListing.onListing { listing in
            emitter.sendEvent(withName: "CypienDynamicListing", body: [
                "uid": listing.uid,
                "html": listing.html,
                "templateType": listing.templateType as Any,
                "pageTitle": listing.pageTitle as Any,
                "segmentId": listing.segmentId as Any
            ])
        }

        // Trigger events
        Cypien.shared.triggers.onTrigger { trigger in
            let dict: [String: Any] = [
                "uid": trigger.uid,
                "type": trigger.type,
                "content": [
                    "title": trigger.content.title as Any,
                    "body": trigger.content.body as Any,
                    "imageUrl": trigger.content.imageUrl as Any,
                    "ctaText": trigger.content.ctaText as Any,
                    "ctaLink": trigger.content.ctaLink as Any
                ]
            ]
            emitter.sendEvent(withName: "CypienTrigger", body: dict)
        }
    }

    // MARK: - Content result conversion

    private static func contentResultToDict(_ result: CypienContentResult) -> [String: Any?] {
        switch result {
        case .description(let text):
            return ["type": "description", "text": text]
        case .image(let url, _):
            return ["type": "image", "imageUrl": url]
        case .empty:
            return ["type": "empty"]
        case .error(let err):
            return ["type": "error", "error": err.localizedDescription]
        }
    }

}
