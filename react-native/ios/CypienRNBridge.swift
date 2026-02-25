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
            let endpointURL = URL(string: endpointStr),
            let wsDict      = config["workspaceSettings"] as? NSDictionary
        else {
            print("[CypienRNBridge] initialize: missing required config fields")
            return
        }

        let workspaceSettings = parseWorkspaceSettings(wsDict)
        let sdkConfig = CypienConfig(
            workspaceId:       workspaceId,
            apiKey:            apiKey,
            endpointURL:       endpointURL,
            workspaceSettings: workspaceSettings,
            debugMode:         config["debugMode"]    as? Bool ?? false,
            emitInterval:      config["emitInterval"] as? TimeInterval ?? 15,
            autoInterceptNetwork: config["autoInterceptNetwork"] as? Bool ?? false
        )
        CypienSDK.initialize(config: sdkConfig)
    }

    // MARK: - Screen / Event

    @objc public static func trackScreen(_ screenName: String,
                                          title: String?,
                                          params: NSDictionary?) {
        CypienSDK.trackScreen(screenName, title: title, params: params as? [String: Any])
    }

    @objc public static func track(_ event: String, params: NSDictionary?) {
        CypienSDK.track(event: event, parameters: params as? [String: Any])
    }

    // MARK: - User

    @objc public static func setUserId(_ userId: String) {
        CypienSDK.setUserId(userId)
    }

    @objc public static func setUserProperties(_ properties: NSDictionary) {
        guard let props = properties as? [String: Any] else { return }
        CypienSDK.setUserProperties(props)
    }

    @objc public static func resetUser() { CypienSDK.resetUser() }

    // MARK: - Session

    @objc public static func forceNewSession() { CypienSDK.forceNewSession() }

    // MARK: - Search

    @objc public static func trackSearch(_ query: String, params: NSDictionary?) {
        CypienSDK.trackSearch(query: query, params: params as? [String: Any])
    }

    // MARK: - Deep Link

    @objc public static func handleDeepLink(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        CypienSDK.handleDeepLink(url)
    }

    // MARK: - Form

    @objc public static func trackFormStart(_ formId: String, formName: String?) {
        CypienSDK.trackFormStart(formId: formId, formName: formName)
    }

    @objc public static func trackFormSubmit(_ formId: String,
                                              formName: String?,
                                              fields: NSDictionary?) {
        CypienSDK.trackFormSubmit(formId: formId,
                                  formName: formName,
                                  fields: fields as? [String: String])
    }

    // MARK: - E-Commerce

    @objc public static func trackViewItem(_ itemDict: NSDictionary,
                                            currency: String,
                                            value: NSNumber?,
                                            extraParams: NSDictionary?) {
        CypienSDK.commerce.trackViewItem(
            parseItem(itemDict), currency: currency,
            value: value?.doubleValue,
            extraParams: extraParams as? [String: Any])
    }

    @objc public static func trackViewItemList(_ items: NSArray,
                                                listName: String?,
                                                listId: String?) {
        CypienSDK.commerce.trackViewItemList(
            items.compactMap { parseItem($0 as? NSDictionary) },
            listName: listName, listId: listId)
    }

    @objc public static func trackSelectItem(_ itemDict: NSDictionary, listName: String?) {
        CypienSDK.commerce.trackSelectItem(parseItem(itemDict), listName: listName)
    }

    @objc public static func trackAddToCart(_ itemDict: NSDictionary,
                                             currency: String,
                                             value: NSNumber?) {
        CypienSDK.commerce.trackAddToCart(
            parseItem(itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackRemoveFromCart(_ itemDict: NSDictionary,
                                                  currency: String,
                                                  value: NSNumber?) {
        CypienSDK.commerce.trackRemoveFromCart(
            parseItem(itemDict), currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackViewCart(_ items: NSArray,
                                            currency: String,
                                            value: NSNumber?) {
        CypienSDK.commerce.trackViewCart(
            items.compactMap { parseItem($0 as? NSDictionary) },
            currency: currency, value: value?.doubleValue)
    }

    @objc public static func trackBeginCheckout(_ items: NSArray,
                                                 currency: String,
                                                 value: NSNumber?,
                                                 coupon: String?) {
        CypienSDK.commerce.trackBeginCheckout(
            items.compactMap { parseItem($0 as? NSDictionary) },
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
        CypienSDK.commerce.trackPurchase(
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
        CypienSDK.commerce.trackAddPaymentInfo(
            items.compactMap { parseItem($0 as? NSDictionary) },
            currency: currency, value: value?.doubleValue, paymentType: paymentType)
    }

    @objc public static func trackAddShippingInfo(_ items: NSArray,
                                                   currency: String,
                                                   value: NSNumber?,
                                                   shippingTier: String?) {
        CypienSDK.commerce.trackAddShippingInfo(
            items.compactMap { parseItem($0 as? NSDictionary) },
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
            let matchType = parseMatchType(p["matchType"] as? String)
            let screenType = parseScreenType(typeStr)
            return CypienPageRule(path: path, matchType: matchType, type: screenType)
        }

        let formsArr = (d["conversionSettings"] as? NSDictionary)?["forms"] as? [[String: Any]] ?? []
        let forms: [CypienFormRule] = formsArr.compactMap { f in
            guard let fId = f["formId"] as? String,
                  let typeStr = f["type"] as? String,
                  let eventType = CypienGA4EventType(rawValue: typeStr) else { return nil }
            return CypienFormRule(formId: fId, type: eventType,
                                  trackFieldDetails: f["trackFieldDetails"] as? Bool ?? false)
        }

        let convArr = (d["conversionSettings"] as? NSDictionary)?["conversionEvents"] as? [[String: Any]] ?? []
        let convEvents: [CypienConversionRule] = convArr.compactMap { c in
            guard let typeStr = c["event"] as? String,
                  let eventType = CypienGA4EventType(rawValue: typeStr) else { return nil }
            let matchType = parseMatchType(c["matchType"] as? String)
            return CypienConversionRule(event: eventType, path: c["path"] as? String, matchType: matchType)
        }

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(pages: pages),
            conversionSettings: CypienWorkspaceConversionSettings(conversionEvents: convEvents, forms: forms),
            networkPattern: d["networkPattern"] as? String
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
