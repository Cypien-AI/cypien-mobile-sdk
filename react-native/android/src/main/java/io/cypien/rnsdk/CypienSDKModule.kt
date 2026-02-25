package io.cypien.rnsdk

import com.facebook.react.bridge.*
import io.cypien.sdk.core.*
import io.cypien.sdk.managers.DeepLinkManager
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
        val workspaceId = config.getString("workspaceId") ?: return
        val apiKey      = config.getString("apiKey")      ?: return
        val endpointURL = config.getString("endpointURL") ?: return
        val wsMap       = config.getMap("workspaceSettings") ?: return

        val workspaceSettings = parseWorkspaceSettings(wsMap)
        val sdkConfig = CypienConfig(
            workspaceId       = workspaceId,
            apiKey            = apiKey,
            endpointURL       = endpointURL,
            workspaceSettings = workspaceSettings,
            debugMode         = if (config.hasKey("debugMode"))    config.getBoolean("debugMode")    else false,
            emitInterval      = if (config.hasKey("emitInterval")) config.getDouble("emitInterval").toLong() else 15L,
            autoInterceptNetwork = if (config.hasKey("autoInterceptNetwork")) config.getBoolean("autoInterceptNetwork") else false
        )
        CypienSDK.initialize(reactApplicationContext.applicationContext
            .let { it as android.app.Application }, sdkConfig)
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

    // MARK: - GDPR

    @ReactMethod
    fun optOut() = CypienSDK.optOut()

    @ReactMethod
    fun optIn() = CypienSDK.optIn()

    @ReactMethod
    fun deleteUserData() = CypienSDK.deleteUserData()

    // MARK: - Session

    @ReactMethod
    fun forceNewSession() = CypienSDK.forceNewSession()

    // MARK: - Search

    @ReactMethod
    fun trackSearch(query: String, params: ReadableMap?) {
        CypienSDK.trackSearch(query, params?.toHashMap() as? Map<String, Any>)
    }

    // MARK: - Deep Link

    @ReactMethod
    fun handleDeepLink(url: String) {
        DeepLinkManager.handle(Uri.parse(url))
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
        CypienSDK.commerce.trackViewItem(
            parseItem(item), currency, value,
            extraParams?.toHashMap() as? Map<String, Any>)
    }

    @ReactMethod
    fun trackViewItemList(items: ReadableArray, listName: String?, listId: String?) {
        CypienSDK.commerce.trackViewItemList(parseItems(items), listName, listId)
    }

    @ReactMethod
    fun trackSelectItem(item: ReadableMap, listName: String?) {
        CypienSDK.commerce.trackSelectItem(parseItem(item), listName)
    }

    @ReactMethod
    fun trackAddToCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.trackAddToCart(parseItem(item), currency, value)
    }

    @ReactMethod
    fun trackRemoveFromCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.trackRemoveFromCart(parseItem(item), currency, value)
    }

    @ReactMethod
    fun trackViewCart(items: ReadableArray, currency: String, value: Double?) {
        CypienSDK.commerce.trackViewCart(parseItems(items), currency, value)
    }

    @ReactMethod
    fun trackBeginCheckout(items: ReadableArray, currency: String, value: Double?, coupon: String?) {
        CypienSDK.commerce.trackBeginCheckout(parseItems(items), currency, value, coupon)
    }

    @ReactMethod
    fun trackPurchase(
        transactionId: String, items: ReadableArray, currency: String, value: Double,
        tax: Double?, shipping: Double?, coupon: String?, paymentMethod: String?
    ) {
        CypienSDK.commerce.trackPurchase(
            transactionId, parseItems(items), currency, value,
            tax, shipping, coupon, paymentMethod)
    }

    @ReactMethod
    fun trackAddPaymentInfo(items: ReadableArray, currency: String, value: Double?, paymentType: String?) {
        CypienSDK.commerce.trackAddPaymentInfo(parseItems(items), currency, value, paymentType)
    }

    @ReactMethod
    fun trackAddShippingInfo(items: ReadableArray, currency: String, value: Double?, shippingTier: String?) {
        CypienSDK.commerce.trackAddShippingInfo(parseItems(items), currency, value, shippingTier)
    }

    // MARK: - Private helpers

    private fun parseItem(map: ReadableMap): CypienItem = CypienItem(
        itemId       = map.getString("itemId")   ?: "",
        itemName     = map.getString("itemName") ?: "",
        currency     = map.getString("currency"),
        price        = if (map.hasKey("price"))    map.getDouble("price")    else null,
        quantity     = if (map.hasKey("quantity")) map.getInt("quantity")    else null,
        itemBrand    = map.getString("itemBrand"),
        itemCategory = map.getString("itemCategory"),
        itemVariant  = map.getString("itemVariant"),
        index        = if (map.hasKey("index"))    map.getInt("index")       else null,
        itemListId   = map.getString("itemListId"),
        itemListName = map.getString("itemListName"),
        discount     = if (map.hasKey("discount")) map.getDouble("discount") else null,
        coupon       = map.getString("coupon")
    )

    private fun parseItems(arr: ReadableArray): List<CypienItem> =
        (0 until arr.size()).mapNotNull { arr.getMap(it)?.let(::parseItem) }

    private fun parseWorkspaceSettings(map: ReadableMap): CypienWorkspaceSettings {
        val pagesMap = map.getMap("pageSettings")
        val pagesArr = pagesMap?.getArray("pages")
        val pages = mutableListOf<CypienPageRule>()
        if (pagesArr != null) {
            for (i in 0 until pagesArr.size()) {
                val p = pagesArr.getMap(i) ?: continue
                val path = p.getString("path") ?: continue
                val type = parseScreenType(p.getString("type") ?: "other")
                val matchType = parseMatchType(p.getString("matchType"))
                pages += CypienPageRule(path = path, matchType = matchType, type = type)
            }
        }

        val convMap  = map.getMap("conversionSettings")
        val formsArr = convMap?.getArray("forms")
        val forms = mutableListOf<CypienFormRule>()
        if (formsArr != null) {
            for (i in 0 until formsArr.size()) {
                val f = formsArr.getMap(i) ?: continue
                val formId = f.getString("formId") ?: continue
                val type   = parseGA4EventType(f.getString("type") ?: "") ?: continue
                val trackFields = if (f.hasKey("trackFieldDetails")) f.getBoolean("trackFieldDetails") else false
                forms += CypienFormRule(formId = formId, type = type, trackFieldDetails = trackFields)
            }
        }

        val convEventsArr = convMap?.getArray("conversionEvents")
        val convEvents = mutableListOf<CypienConversionRule>()
        if (convEventsArr != null) {
            for (i in 0 until convEventsArr.size()) {
                val c = convEventsArr.getMap(i) ?: continue
                val event = parseGA4EventType(c.getString("event") ?: "") ?: continue
                convEvents += CypienConversionRule(
                    event = event,
                    path = c.getString("path"),
                    matchType = parseMatchType(c.getString("matchType"))
                )
            }
        }

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(
                conversionEvents = convEvents, forms = forms),
            networkPattern = map.getString("networkPattern")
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
