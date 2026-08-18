package io.cypien.rnsdk

import com.facebook.react.bridge.*
import com.facebook.react.modules.core.DeviceEventManagerModule
import io.cypien.sdk.core.*
import io.cypien.sdk.content.CypienDynamicAction
import io.cypien.sdk.content.CypienTriggerEvent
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

        val workspaceSettings = config.getMap("workspaceSettings")
            ?.let { parseWorkspaceSettings(it) }

        val sdkConfig = CypienConfig(
            workspaceId          = workspaceId,
            apiKey               = apiKey,
            endpointURL          = endpointURL,
            workspaceSettings    = workspaceSettings,
            debugMode            = if (config.hasKey("debugMode"))             config.getBoolean("debugMode")             else false,
            emitInterval         = if (config.hasKey("emitInterval"))          config.getDouble("emitInterval").toLong()  else 15L,
            autoInterceptNetwork = if (config.hasKey("autoInterceptNetwork"))  config.getBoolean("autoInterceptNetwork")  else false
        )
        CypienSDK.initialize(reactApplicationContext.applicationContext
            .let { it as android.app.Application }, sdkConfig)

        // Wire up event emitters for RN listeners
        wireEventListeners()
    }

    private var listenersWired = false

    private fun wireEventListeners() {
        if (listenersWired) return
        listenersWired = true

        // Interest updates
        CypienSDK.onInterestUpdated { interest ->
            sendEvent("CypienInterestUpdated", interest)
        }

        // Dynamic content actions
        CypienSDK.dynamicContent.onAction { action ->
            val map = Arguments.createMap()
            when (action) {
                is CypienDynamicAction.Show -> {
                    map.putString("type", "show")
                    map.putString("tag", action.tag)
                    action.content?.let { c ->
                        val content = Arguments.createMap()
                        content.putString("type", c.type)
                        c.url?.let { content.putString("url", it) }
                        c.text?.let { content.putString("text", it) }
                        c.link?.let { content.putString("link", it) }
                        map.putMap("content", content)
                    }
                }
                is CypienDynamicAction.Hide -> {
                    map.putString("type", "hide")
                    map.putString("tag", action.tag)
                }
                is CypienDynamicAction.Replace -> {
                    map.putString("type", "replace")
                    map.putString("tag", action.tag)
                    action.content?.let { c ->
                        val content = Arguments.createMap()
                        content.putString("type", c.type)
                        c.url?.let { content.putString("url", it) }
                        c.text?.let { content.putString("text", it) }
                        c.link?.let { content.putString("link", it) }
                        map.putMap("content", content)
                    }
                }
            }
            sendEvent("CypienDynamicAction", map)
        }

        CypienSDK.dynamicListing.onListing { listing ->
            val map = Arguments.createMap()
            map.putString("uid", listing.uid)
            map.putString("html", listing.html)
            listing.templateType?.let { map.putString("templateType", it) }
            listing.pageTitle?.let { map.putString("pageTitle", it) }
            listing.segmentId?.let { map.putString("segmentId", it) }
            sendEvent("CypienDynamicListing", map)
        }

        // Trigger events
        CypienSDK.triggers.onTrigger { trigger ->
            val map = Arguments.createMap()
            map.putString("uid", trigger.uid)
            map.putString("type", trigger.type)
            val content = Arguments.createMap()
            trigger.content.title?.let { content.putString("title", it) }
            trigger.content.body?.let { content.putString("body", it) }
            trigger.content.imageUrl?.let { content.putString("imageUrl", it) }
            trigger.content.ctaText?.let { content.putString("ctaText", it) }
            trigger.content.ctaLink?.let { content.putString("ctaLink", it) }
            map.putMap("content", content)
            sendEvent("CypienTrigger", map)
        }
    }

    private fun sendEvent(name: String, data: Any?) {
        reactApplicationContext
            .getJSModule(DeviceEventManagerModule.RCTDeviceEventEmitter::class.java)
            .emit(name, data)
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
    fun forceNewSession() = CypienSDK.startNewSession()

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
        CypienSDK.commerce.viewItem(
            parseItem(item), currency, value,
            extraParams?.toHashMap() as? Map<String, Any>)
    }

    @ReactMethod
    fun trackViewItemList(items: ReadableArray, listName: String?, listId: String?) {
        CypienSDK.commerce.viewItemList(parseItems(items), listName, listId)
    }

    @ReactMethod
    fun trackSelectItem(item: ReadableMap, listName: String?) {
        CypienSDK.commerce.selectItem(parseItem(item), listName)
    }

    @ReactMethod
    fun trackAddToCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.addToCart(parseItem(item), currency, value)
    }

    @ReactMethod
    fun trackRemoveFromCart(item: ReadableMap, currency: String, value: Double?) {
        CypienSDK.commerce.removeFromCart(parseItem(item), currency, value)
    }

    @ReactMethod
    fun trackViewCart(items: ReadableArray, currency: String, value: Double?) {
        CypienSDK.commerce.viewCart(parseItems(items), currency, value)
    }

    @ReactMethod
    fun trackBeginCheckout(items: ReadableArray, currency: String, value: Double?, coupon: String?) {
        CypienSDK.commerce.beginCheckout(parseItems(items), currency, value, coupon)
    }

    @ReactMethod
    fun trackPurchase(
        transactionId: String, items: ReadableArray, currency: String, value: Double,
        tax: Double?, shipping: Double?, coupon: String?, paymentMethod: String?
    ) {
        CypienSDK.commerce.purchase(
            transactionId, parseItems(items), currency, value,
            tax, shipping, coupon, paymentMethod)
    }

    @ReactMethod
    fun trackAddPaymentInfo(items: ReadableArray, currency: String, value: Double?, paymentType: String?) {
        CypienSDK.commerce.addPaymentInfo(parseItems(items), currency, value, paymentType)
    }

    @ReactMethod
    fun trackAddShippingInfo(items: ReadableArray, currency: String, value: Double?, shippingTier: String?) {
        CypienSDK.commerce.addShippingInfo(parseItems(items), currency, value, shippingTier)
    }

    // MARK: - Interest (Phase 2)

    @ReactMethod
    fun getCurrentInterest(promise: Promise) {
        promise.resolve(CypienSDK.currentInterest)
    }

    @ReactMethod
    fun getCurrentSubInterests(promise: Promise) {
        val subs = CypienSDK.currentSubInterests
        val arr = Arguments.createArray()
        subs.forEach { arr.pushString(it) }
        promise.resolve(arr)
    }

    @ReactMethod
    fun interestDetect(source: String, userType: String, trigger: String) {
        CypienSDK.interestDetect(source, userType, trigger)
    }

    // MARK: - Content (Phase 2)

    @ReactMethod
    fun fetchDescription(sku: String, tag: String, category: String?, lang: String?, promise: Promise) {
        // Register one-shot callback with unique tag, then trigger fetch
        val rnTag = "__rn_desc_${java.util.UUID.randomUUID()}"
        CypienSDK.content.onContentReady(rnTag) { result ->
            promise.resolve(contentResultToMap(result))
        }
        CypienSDK.content.fetchDescription(sku, rnTag, category, lang)
    }

    @ReactMethod
    fun fetchImage(tag: String, lang: String?, promise: Promise) {
        val rnTag = "__rn_img_${java.util.UUID.randomUUID()}"
        CypienSDK.content.onContentReady(rnTag) { result ->
            promise.resolve(contentResultToMap(result))
        }
        CypienSDK.content.fetchImage(rnTag, lang)
    }

    // MARK: - A/B Test (Phase 3)

    @ReactMethod
    fun abTestIsInVariant(testUid: String, promise: Promise) {
        val result = CypienSDK.abTest.isInVariant(testUid)
        if (result == null) promise.resolve(null) else promise.resolve(result)
    }

    @ReactMethod
    fun abTestGetVariant(testUid: String, promise: Promise) {
        promise.resolve(CypienSDK.abTest.getVariant(testUid))
    }

    @ReactMethod
    fun abTestEvaluate(screenName: String, sku: String?) {
        CypienSDK.abTest.evaluate(screenName, sku)
    }

    // MARK: - Content result conversion

    private fun contentResultToMap(result: io.cypien.sdk.content.CypienContentResult): WritableMap {
        val map = Arguments.createMap()
        when (result) {
            is io.cypien.sdk.content.CypienContentResult.Description -> {
                map.putString("type", "description")
                map.putString("text", result.text)
            }
            is io.cypien.sdk.content.CypienContentResult.Image -> {
                map.putString("type", "image")
                map.putString("imageUrl", result.url)
            }
            is io.cypien.sdk.content.CypienContentResult.Empty -> {
                map.putString("type", "empty")
            }
            is io.cypien.sdk.content.CypienContentResult.Error -> {
                map.putString("type", "error")
                map.putString("error", result.error.message)
            }
        }
        return map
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
        val forms = mutableListOf<CypienFormConversionRule>()
        if (formsArr != null) {
            for (i in 0 until formsArr.size()) {
                val f = formsArr.getMap(i) ?: continue
                val formId = f.getString("formId") ?: continue
                val type   = parseEventType(f.getString("type") ?: "") ?: continue
                val trackFields = if (f.hasKey("trackFieldDetails")) f.getBoolean("trackFieldDetails") else false
                forms += CypienFormConversionRule(type = type, formId = formId,
                    name = f.getString("name"), trackFieldDetails = trackFields)
            }
        }

        val convEventsArr = convMap?.getArray("conversionEvents")
        val screens = mutableListOf<CypienScreenConversionRule>()
        if (convEventsArr != null) {
            for (i in 0 until convEventsArr.size()) {
                val c = convEventsArr.getMap(i) ?: continue
                val event = parseEventType(c.getString("event") ?: "") ?: continue
                val path  = c.getString("path") ?: continue
                screens += CypienScreenConversionRule(type = event, path = path,
                    matchType = parseMatchType(c.getString("matchType")))
            }
        }

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(screens = screens, forms = forms)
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

    private fun parseEventType(raw: String): CypienEventType? =
        CypienEventType.values().firstOrNull { it.value == raw }
}
