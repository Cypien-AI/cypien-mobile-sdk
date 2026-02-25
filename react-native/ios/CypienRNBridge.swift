import Foundation
import CypienSDK   // native iOS SDK module

// ── CypienRNBridge ─────────────────────────────────────────────────────────
// @objc class exposed to Objective-C so CypienSDKModule.mm can call it.
// Converts NSDictionary / NSArray payloads from JS into native SDK types.

@objc public class CypienRNBridge: NSObject {

    // MARK: - Initialize

    @objc public static func initialize(config: NSDictionary) {
        guard
            let workspaceId = config["workspaceId"] as? String,
            let apiKey      = config["apiKey"]       as? String,
            let endpointStr = config["endpointURL"]  as? String,
            let endpointURL = URL(string: endpointStr)
        else {
            print("[CypienRNBridge] initialize: missing required config fields")
            return
        }

        let workspaceSettings = (config["workspaceSettings"] as? NSDictionary)
            .map { parseWorkspaceSettings($0) }

        let sdkConfig = CypienConfig(
            workspaceId:          workspaceId,
            apiKey:               apiKey,
            endpointURL:          endpointURL,
            workspaceSettings:    workspaceSettings,
            debugMode:            config["debugMode"]             as? Bool         ?? false,
            emitInterval:         config["emitInterval"]          as? TimeInterval ?? 15,
            autoInterceptNetwork: config["autoInterceptNetwork"]  as? Bool         ?? false
        )
        CypienSDK.shared.initialize(config: sdkConfig)
    }

    // MARK: - Screen / Event

    @objc public static func trackScreen(_ screenName: String,
                                          title: String?,
                                          params: NSDictionary?) {
        CypienSDK.shared.trackScreen(screenName, title: title, params: params as? [String: Any])
    }

    @objc public static func track(_ event: String, params: NSDictionary?) {
        CypienSDK.shared.track(event: event, parameters: params as? [String: Any])
    }

    // MARK: - User

    @objc public static func setUserId(_ userId: String) {
        CypienSDK.shared.setUserId(userId)
    }

    @objc public static func setUserProperties(_ properties: NSDictionary) {
        guard let props = properties as? [String: Any] else { return }
        CypienSDK.shared.setUserProperties(props)
    }

    @objc public static func resetUser() { CypienSDK.shared.resetUser() }

    // MARK: - Session

    @objc public static func forceNewSession() { CypienSDK.shared.startNewSession() }

    // MARK: - Search

    @objc public static func trackSearch(_ query: String, params: NSDictionary?) {
        CypienSDK.shared.trackSearch(query, params: params as? [String: Any])
    }

    // MARK: - Deep Link

    @objc public static func handleDeepLink(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        CypienSDK.shared.handleDeepLink(url)
    }

    // MARK: - Form

    @objc public static func trackFormStart(_ formId: String, formName: String?) {
        CypienSDK.shared.trackFormStart(formId: formId, formName: formName)
    }

    @objc public static func trackFormSubmit(_ formId: String,
                                              formName: String?,
                                              fields: NSDictionary?) {
        CypienSDK.shared.trackFormSubmit(formId: formId,
                                         formName: formName,
                                         fields: fields as? [String: String])
    }

    // MARK: - E-Commerce

    @objc public static func trackViewItem(_ itemDict: NSDictionary,
                                            currency: String,
                                            value: NSNumber?,
                                            extraParams: NSDictionary?) {
        CypienSDK.shared.commerce.viewItem(
            item: parseItem(itemDict), currency: currency,
            value: value?.doubleValue,
            extraParams: extraParams as? [String: Any])
    }

    @objc public static func trackViewItemList(_ items: NSArray,
                                                listName: String?,
                                                listId: String?) {
        CypienSDK.shared.commerce.viewItemList(
            items: items.compactMap { parseItem($0 as? NSDictionary) },
            listName: listName, listId: listId)
    }

    @objc public static func trackSelectItem(_ itemDict: NSDictionary, listName: String?) {
        CypienSDK.shared.commerce.selectItem(item: parseItem(itemDict), listName: listName)
    }

    @objc public static func trackAddToCart(_ itemDict: NSDictionary,
                                             currency: String,
                                             value: NSNumber?) {
        CypienSDK.shared.commerce.addToCart(
            item: parseItem(itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackRemoveFromCart(_ itemDict: NSDictionary,
                                                  currency: String,
                                                  value: NSNumber?) {
        CypienSDK.shared.commerce.removeFromCart(
            item: parseItem(itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackViewCart(_ items: NSArray,
                                            currency: String,
                                            value: NSNumber?) {
        CypienSDK.shared.commerce.viewCart(
            items: items.compactMap { parseItem($0 as? NSDictionary) },
            currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackBeginCheckout(_ items: NSArray,
                                                 currency: String,
                                                 value: NSNumber?,
                                                 coupon: String?) {
        CypienSDK.shared.commerce.beginCheckout(
            items: items.compactMap { parseItem($0 as? NSDictionary) },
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
        CypienSDK.shared.commerce.purchase(
            transactionId: transactionId,
            items:    items.compactMap { parseItem($0 as? NSDictionary) },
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
        CypienSDK.shared.commerce.addPaymentInfo(
            items: items.compactMap { parseItem($0 as? NSDictionary) },
            currency: currency, value: value?.doubleValue, paymentType: paymentType)
    }

    @objc public static func trackAddShippingInfo(_ items: NSArray,
                                                   currency: String,
                                                   value: NSNumber?,
                                                   shippingTier: String?) {
        CypienSDK.shared.commerce.addShippingInfo(
            items: items.compactMap { parseItem($0 as? NSDictionary) },
            currency: currency, value: value?.doubleValue, shippingTier: shippingTier)
    }

    // MARK: - Private helpers

    private static func parseItem(_ dict: NSDictionary?) -> CypienItem {
        guard let d = dict else { return CypienItem(itemId: "", itemName: "") }
        return CypienItem(
            itemId:       d["itemId"]       as? String ?? "",
            itemName:     d["itemName"]     as? String ?? "",
            currency:     d["currency"]     as? String,
            price:        (d["price"]       as? NSNumber)?.doubleValue,
            quantity:     (d["quantity"]    as? NSNumber)?.intValue,
            itemBrand:    d["itemBrand"]    as? String,
            itemCategory: d["itemCategory"] as? String,
            itemVariant:  d["itemVariant"]  as? String,
            index:        (d["index"]       as? NSNumber)?.intValue,
            itemListId:   d["itemListId"]   as? String,
            itemListName: d["itemListName"] as? String,
            discount:     (d["discount"]    as? NSNumber)?.doubleValue,
            coupon:       d["coupon"]       as? String
        )
    }

    private static func parseWorkspaceSettings(_ d: NSDictionary) -> CypienWorkspaceSettings {
        let pagesArr = (d["pageSettings"] as? NSDictionary)?["pages"] as? [[String: Any]] ?? []
        let pages: [CypienPageRule] = pagesArr.compactMap { p in
            guard let path = p["path"] as? String,
                  let typeStr = p["type"] as? String else { return nil }
            return CypienPageRule(path: path,
                                  matchType: parseMatchType(p["matchType"] as? String),
                                  type: parseScreenType(typeStr))
        }

        let convDict = (d["conversionSettings"] as? NSDictionary) ?? NSDictionary()

        let screensArr = convDict["conversionEvents"] as? [[String: Any]] ?? []
        let screens: [CypienScreenConversionRule] = screensArr.compactMap { c in
            guard let typeStr = c["event"] as? String,
                  let eventType = CypienGA4EventType(rawValue: typeStr),
                  let path = c["path"] as? String else { return nil }
            return CypienScreenConversionRule(type: eventType, path: path,
                                              matchType: parseMatchType(c["matchType"] as? String))
        }

        let formsArr = convDict["forms"] as? [[String: Any]] ?? []
        let forms: [CypienFormConversionRule] = formsArr.compactMap { f in
            guard let fId = f["formId"] as? String,
                  let typeStr = f["type"] as? String,
                  let eventType = CypienGA4EventType(rawValue: typeStr) else { return nil }
            return CypienFormConversionRule(type: eventType, formId: fId,
                                            name: f["name"] as? String,
                                            trackFieldDetails: f["trackFieldDetails"] as? Bool ?? false)
        }

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(pages: pages),
            conversionSettings: CypienWorkspaceConversionSettings(screens: screens, forms: forms)
        )
    }

    private static func parseMatchType(_ raw: String?) -> CypienPathMatchType {
        switch raw {
        case "exact":      return .exact
        case "startsWith": return .startsWith
        case "endsWith":   return .endsWith
        case "regex":      return .regex
        default:           return .contains
        }
    }

    private static func parseScreenType(_ raw: String) -> CypienScreenType {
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
