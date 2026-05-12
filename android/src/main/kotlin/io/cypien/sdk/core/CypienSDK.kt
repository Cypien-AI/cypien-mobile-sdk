package io.cypien.sdk.core

import android.app.Application
import android.content.Context
import android.util.Log
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.content.ContentManager
import io.cypien.sdk.content.CypienContentResult
import io.cypien.sdk.content.CypienDynamicAction
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.content.TriggerManager
import io.cypien.sdk.content.CypienTriggerEvent
import io.cypien.sdk.managers.ConversionManager
import io.cypien.sdk.managers.DeepLinkManager
import io.cypien.sdk.managers.ABTestManager
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
import io.cypien.sdk.trackers.*
import android.net.Uri
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * Main entry point for the Cypien Android SDK.
 * Android equivalent of iOS `CypienSDK`.
 *
 * Usage:
 * ```kotlin
 * CypienSDK.initialize(application, config)
 * CypienSDK.trackScreen("ProductDetail")
 * CypienSDK.track("add_to_cart", mapOf("item_id" to "SKU-123"))
 * ```
 */
object CypienSDK {

    // MARK: - Internal state

    @Volatile internal var config: CypienConfig? = null
    @Volatile var isInitialized: Boolean = false
        private set

    /** Optional log observer — receives all SDK debug log messages (like iOS logObserver). */
    var logObserver: ((String) -> Unit)? = null
    @Volatile private var application: Application? = null

    /** Application context — exposed for GA4Bridge Firebase Analytics access */
    internal val appContext: Context? get() = application?.applicationContext

    internal var storage: StorageProvider? = null
    internal var sessionManager: SessionManager? = null
    internal var screenManager: ScreenManager? = null
    internal var conversionManager: ConversionManager? = null
    internal var interestManager: InterestManager? = null
    internal var contentManager: ContentManager? = null
    internal var abTestManager: ABTestManager? = null
    internal var dynamicContentManager: DynamicContentManager? = null
    internal var triggerManager: TriggerManager? = null
    internal var emitter: Emitter? = null

    /** Resolved workspace settings — starts as provided or cached, refreshed in background. */
    @Volatile internal var workspaceSettings: CypienWorkspaceSettings = CypienWorkspaceSettings.empty

    internal val sdkScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    // MARK: - Initialize

    /**
     * Initialize the SDK. Must be called from [Application.onCreate].
     * @param application Application context (never use Activity context here)
     * @param config Full SDK configuration. If [CypienConfig.workspaceSettings] is null,
     *   the SDK fetches settings from the backend automatically using cached settings
     *   from the previous launch while the network request is in flight (stale-while-revalidate).
     */
    fun initialize(application: Application, config: CypienConfig) {
        if (isInitialized) { log("SDK already initialized — skipping."); return }
        this.application = application

        if (Environment.shouldSuppressTracking(application) && !config.debugMode) {
            Log.i("CypienSDK", "Tracking suppressed in ${Environment.describe(application)} environment.")
            return
        }

        val ctx = application.applicationContext

        // ── Resolve workspace settings (stale-while-revalidate) ───────────────
        val fetcher = WorkspaceSettingsFetcher(
            workspaceId  = config.workspaceId,
            endpointURL  = config.endpointURL.toString(),
            prefs        = ctx.getSharedPreferences("io.cypien.sdk", Context.MODE_PRIVATE),
            apiKey       = config.apiKey
        )
        val initial = config.workspaceSettings
            ?: fetcher.cachedSettings()
            ?: CypienWorkspaceSettings.empty
        workspaceSettings = initial

        val resolvedConfig = config.resolved(initial)
        this.config = resolvedConfig

        val storage      = StorageProvider(ctx)
        val sessionMgr   = SessionManager(storage, resolvedConfig)
        val screenMgr    = ScreenManager(resolvedConfig)
        val emitter      = Emitter(ctx, resolvedConfig, storage)
        val conversionMgr = ConversionManager(resolvedConfig, storage, sessionMgr, screenMgr, emitter)
        val interestMgr   = InterestManager(storage, resolvedConfig)
        val contentMgr    = ContentManager(resolvedConfig)
        val abTestMgr     = ABTestManager(storage, resolvedConfig)
        val dynContentMgr = DynamicContentManager()
        val triggerMgr    = TriggerManager()

        this.storage               = storage
        this.sessionManager        = sessionMgr
        this.screenManager         = screenMgr
        this.conversionManager     = conversionMgr
        this.interestManager       = interestMgr
        this.contentManager        = contentMgr
        this.abTestManager         = abTestMgr
        this.dynamicContentManager = dynContentMgr
        this.triggerManager        = triggerMgr
        this.emitter               = emitter

        // Wire back-reference
        screenMgr.setConversionManager(conversionMgr)

        // Start /collect emitter BEFORE session starts so session_start / first_visit
        // events fired during startSession() are enqueued.
        if (resolvedConfig.collectEnabled) {
            io.cypien.sdk.emitters.CollectEmitter.start(
                context = ctx,
                config = resolvedConfig,
                clientId = storage.getOrCreateUserId()
            )
        }

        sessionMgr.startSession()
        emitter.startPeriodicEmit()

        // Lifecycle observer — foreground/background detection
        AppLifecycleObserver.register(application)

        // Trackers
        TouchTracker.start()
        ScrollTracker.start()
        FormTracker.start(application)
        ErrorTracker.start(ctx)
        if (config.autoInterceptNetwork) NetworkInterceptor.register()

        // Processors
        ProcessorManager.start()

        isInitialized = true
        log("SDK initialized. workspaceId=${config.workspaceId}")

        // Emit initial consent_status (calc-aggregator: event_name='consent_status' → consent table).
        val initialStatus = if (isOptedOut) "denied" else "granted"
        conversionMgr.track("consent_status", mapOf("status" to initialStatus))

        // ── Background settings refresh ────────────────────────────────────────
        if (config.workspaceSettings == null && !fetcher.isCacheFresh) {
            sdkScope.launch {
                val fresh = fetcher.fetch() ?: return@launch
                workspaceSettings = fresh
                log("WorkspaceSettings refreshed from remote.")
            }
        }

        // ── Background interest fetch ──────────────────────────────────────────
        sdkScope.launch {
            interestMgr.fetchInterest()
        }
    }

    // MARK: - Screen Tracking

    fun trackScreen(screenName: String, title: String? = null, params: Map<String, Any>? = null) {
        if (!checkTracking()) return
        screenManager?.trackScreen(screenName, title, params)
    }

    // MARK: - Event Tracking

    fun track(event: String, parameters: Map<String, Any>? = null) {
        if (!checkTracking()) return
        conversionManager?.track(event, parameters)
    }

    // MARK: - E-Commerce

    val commerce: CypienCommerceAPI get() = CypienCommerceAPI

    // MARK: - Form Tracking

    fun trackFormStart(formId: String, formName: String? = null) {
        if (!checkTracking()) return
        conversionManager?.trackFormStart(formId, formName)
    }

    fun trackFormSubmit(formId: String, formName: String? = null, fields: Map<String, String>? = null) {
        if (!checkTracking()) return
        conversionManager?.trackFormSubmit(formId, formName, fields)
    }

    // MARK: - User Management

    fun setUserId(userId: String) {
        if (!checkInit()) return
        storage?.setUserId(userId)
        io.cypien.sdk.emitters.CollectEmitter.setUserId(userId)
        log("userId set: $userId")
    }

    fun setUserProperties(properties: Map<String, Any>) {
        if (!checkInit()) return
        storage?.setUserProperties(properties)
        io.cypien.sdk.emitters.CollectEmitter.setUserProperties(properties)
    }

    fun resetUser() {
        if (!checkInit()) return
        storage?.resetUser()
        sessionManager?.forceNewSession()
        log("User reset.")
    }

    // MARK: - Search

    fun trackSearch(query: String, params: Map<String, Any>? = null) {
        if (!checkTracking()) return
        val merged = mutableMapOf<String, Any>("search_term" to query)
        params?.let { merged.putAll(it) }
        track("search", merged)
    }

    // MARK: - Session

    fun startNewSession() {
        if (!checkInit()) return
        sessionManager?.forceNewSession()
    }

    val currentSessionId: String? get() = sessionManager?.currentSession?.sessionId
    val currentUserId: String?    get() = storage?.getUserId()

    /** Returns the current effective interest (override if active, otherwise backend interest). */
    val currentInterest: String? get() = interestManager?.effectiveInterest

    /** Returns sub-interests computed from the interest hierarchy. */
    val currentSubInterests: List<String> get() = interestManager?.subInterests ?: emptyList()

    // MARK: - Interest Detection

    /**
     * Detect user interest based on predefined rules in workspace settings.
     * Evaluates interestDetectRules from remote config. If a match is found,
     * sets the interest (30-day override) and returns the name.
     *
     * @param source Traffic source (e.g. "facebook", "google", "email")
     * @param userType User classification (e.g. "logined_user", "anonymous")
     * @param trigger Triggering event (e.g. "first_visit", "deep_link")
     * @return Matched interest name (e.g. "Pet Lovers"), or null if no rule matches.
     */
    fun interestDetect(source: String, userType: String, trigger: String): String? {
        if (!checkInit()) return null
        return interestManager?.detectInterest(source, userType, trigger)
    }

    /** Register a callback to be notified when the user's interest changes. */
    fun onInterestUpdated(callback: (String?) -> Unit) {
        interestManager?.onInterestUpdated(callback)
    }

    // MARK: - Content Delivery

    /** Content delivery API — tag-based content slot system. */
    val content: CypienContentAPI get() = CypienContentAPI

    /** A/B test API. */
    val abTest: CypienABTestAPI get() = CypienABTestAPI

    /** Dynamic content API — condition-based show/hide/replace. */
    val dynamicContent: CypienDynamicContentAPI get() = CypienDynamicContentAPI

    /** Trigger API — condition-based popup, banner, toast, bottomSheet, ghostDiv. */
    val triggers: CypienTriggerAPI get() = CypienTriggerAPI

    // MARK: - Deep Link

    fun handleDeepLink(uri: Uri) {
        if (!checkInit()) return
        DeepLinkManager.handle(uri)
    }

    val deepLinkUTMParams: Map<String, String>? get() = DeepLinkManager.getStoredUTMParams()

    // MARK: - Error tracking

    fun trackError(name: String, message: String, isFatal: Boolean = false, params: Map<String, Any>? = null) {
        if (!checkInit()) return
        ErrorTracker.trackError(name, message, isFatal, params)
    }

    // MARK: - Lifecycle (called by AppLifecycleObserver)

    internal fun onForeground() {
        if (!isInitialized) return
        sessionManager?.onForeground()
        emitter?.startPeriodicEmit()
        log("App foreground")
    }

    internal fun onBackground() {
        if (!isInitialized) return
        sessionManager?.onBackground()
        emitter?.flushBackground()
        io.cypien.sdk.emitters.CollectEmitter.flush("background")
        log("App background")
    }

    /** Final synchronous flush — call from a custom AppLifecycle / Application onTerminate. */
    fun applicationWillTerminate() {
        if (!isInitialized) return
        io.cypien.sdk.emitters.CollectEmitter.flushSync()
    }

    // MARK: - GDPR / Privacy

    private const val OPT_OUT_KEY = "cypien_opted_out"

    /** Whether the user has opted out of all tracking. */
    val isOptedOut: Boolean
        get() = storage?.prefs?.getString(OPT_OUT_KEY) == "true"

    /** Stop all tracking immediately. Persists across app restarts. */
    fun optOut() {
        // Fire `consent_status` BEFORE flipping the flag so the event still reaches the wire.
        conversionManager?.track("consent_status", mapOf("status" to "denied"))
        storage?.prefs?.setString(OPT_OUT_KEY, "true")
        emitter?.stopPeriodicEmit()
        TouchTracker.stop()
        ScrollTracker.stop()
        FormTracker.stop()
        log("User opted out — tracking stopped.")
    }

    /** Resume tracking after a previous optOut() call. */
    fun optIn() {
        storage?.prefs?.setString(OPT_OUT_KEY, "false")
        if (!isInitialized) return
        TouchTracker.start()
        ScrollTracker.start()
        application?.let { FormTracker.start(it) }
        emitter?.startPeriodicEmit()
        conversionManager?.track("consent_status", mapOf("status" to "granted"))
        log("User opted in — tracking resumed.")
    }

    /**
     * Delete all locally stored user data (GDPR Article 17 — right to erasure).
     * Also calls optOut() to halt further collection.
     */
    fun deleteUserData() {
        optOut()
        storage?.resetUser()
        storage?.clearSession()
        interestManager?.reset()
        contentManager?.reset()
        abTestManager?.reset()
        dynamicContentManager?.reset()
        triggerManager?.reset()
        ProcessorManager.resetForNewSession()
        log("User data deleted (GDPR Art. 17).")
    }

    // MARK: - Debug API

    /** Debug/test API — exposes internal SDK state for test apps. */
    val debug: CypienDebugAPI get() = CypienDebugAPI

    // MARK: - Helpers

    private fun checkTracking(): Boolean {
        if (!isInitialized) {
            Log.w("CypienSDK", "SDK not initialized. Call CypienSDK.initialize() first.")
            return false
        }
        if (isOptedOut) return false
        return true
    }

    private fun checkInit(): Boolean {
        if (!isInitialized) {
            Log.w("CypienSDK", "SDK not initialized. Call CypienSDK.initialize() first.")
        }
        return isInitialized
    }

    internal fun log(msg: String) {
        if (config?.debugMode == true) {
            Log.d("CypienSDK", msg)
            logObserver?.invoke(msg)
        }
    }
}

// MARK: - Content API

/**
 * Convenience wrapper for content delivery.
 * Access via `CypienSDK.content`.
 */
object CypienContentAPI {

    /** Register a callback for when content is ready for a specific tag. */
    fun onContentReady(tag: String, callback: (CypienContentResult) -> Unit) {
        CypienSDK.contentManager?.onContentReady(tag, callback)
    }

    /**
     * Manually fire a `cypien_content_viewed` event for a personalized content module
     * the SDK doesn't fetch directly (e.g. when your app renders category description,
     * product title, or product subtitle from your own backend).
     *
     * Resolves `interestId` through `interestHierarchy.tracking` + `defaults[module]`
     * (same logic as web), then sends a GA4 event with module-specific param keys:
     *   - `cypien_<module>_interest_id`
     *   - `cypien_<module>_interest`
     *
     * Supported module values (calc-aggregator showing-interest fallback chain):
     *   - `"product_description"`
     *   - `"category_description"`
     *   - `"product_title"`
     *   - `"product_subtitle"`
     *   - `"product_image"`
     */
    fun notifyContentViewed(module: String, interestId: String) {
        CypienSDK.contentManager?.fireContentViewedEvent(interestId, module)
    }

    /**
     * Fetch a personalized description for a product.
     * @param sku Product SKU identifier
     * @param tag Content slot tag for callback delivery
     * @param category Product category (optional)
     * @param lang Language code (optional)
     */
    fun fetchDescription(sku: String, tag: String, category: String? = null, lang: String? = null) {
        CypienSDK.sdkScope.launch {
            CypienSDK.contentManager?.fetchDescription(sku, tag, category, lang)
        }
    }

    /**
     * Fetch a personalized product image for a product.
     * @param sku Product SKU identifier
     * @param tag Content slot tag for callback delivery
     * @param category Product category (optional)
     * @param lang Language code (optional)
     */
    fun fetchProductImage(sku: String, tag: String, category: String? = null, lang: String? = null) {
        CypienSDK.sdkScope.launch {
            CypienSDK.contentManager?.fetchProductImage(sku, tag, category, lang)
        }
    }

    /**
     * Fetch a dynamic image for a content slot.
     * @param tag Content slot tag (e.g. "product_main_image", "product_thumbnail")
     * @param lang Language code (optional)
     */
    fun fetchImage(tag: String, lang: String? = null) {
        CypienSDK.sdkScope.launch {
            CypienSDK.contentManager?.fetchImage(tag, lang)
        }
    }
}

// MARK: - A/B Test API

object CypienABTestAPI {
    /** Check if user is in variant group. Returns true/false/null. */
    fun isInVariant(testUid: String): Boolean? = CypienSDK.abTestManager?.isInVariant(testUid)

    /** Get variant assignment: "variant", "control", or null. */
    fun getVariant(testUid: String): String? = CypienSDK.abTestManager?.getVariant(testUid)

    /** Manually track exposure. */
    fun trackExposure(testUid: String, screen: String, sku: String? = null) {
        CypienSDK.abTestManager?.trackExposure(testUid, screen, sku)
    }

    /** Evaluate A/B tests for a screen. */
    fun evaluate(screenName: String, sku: String? = null) {
        CypienSDK.abTestManager?.evaluate(screenName, sku)
    }
}

// MARK: - Dynamic Content API

object CypienDynamicContentAPI {
    /** Register callback for dynamic content actions (show/hide/replace). */
    fun onAction(callback: (CypienDynamicAction) -> Unit) {
        CypienSDK.dynamicContentManager?.onAction(callback)
    }

    /** Manually evaluate rules for a screen. */
    fun evaluate(forScreen: String) {
        CypienSDK.dynamicContentManager?.evaluate(forScreen)
    }
}

// MARK: - Commerce API

object CypienCommerceAPI {

    fun viewItem(item: CypienItem, currency: String = "USD", value: Double? = null, extraParams: Map<String, Any>? = null) {
        CypienSDK.conversionManager?.trackViewItem(item, currency, value, extraParams)
    }

    fun viewItemList(items: List<CypienItem>, listName: String? = null, listId: String? = null) {
        CypienSDK.conversionManager?.trackViewItemList(items, listName, listId)
    }

    fun selectItem(item: CypienItem, listName: String? = null) {
        CypienSDK.conversionManager?.trackSelectItem(item, listName)
    }

    fun addToCart(item: CypienItem, currency: String = "USD", value: Double? = null) {
        CypienSDK.conversionManager?.trackAddToCart(item, currency, value)
    }

    fun removeFromCart(item: CypienItem, currency: String = "USD", value: Double? = null) {
        CypienSDK.conversionManager?.trackRemoveFromCart(item, currency, value)
    }

    fun viewCart(items: List<CypienItem>, currency: String = "USD", value: Double? = null) {
        CypienSDK.conversionManager?.trackViewCart(items, currency, value)
    }

    fun beginCheckout(items: List<CypienItem>, currency: String = "USD", value: Double? = null, coupon: String? = null) {
        CypienSDK.conversionManager?.trackBeginCheckout(items, currency, value, coupon)
    }

    fun purchase(
        transactionId: String,
        items: List<CypienItem>,
        currency: String = "USD",
        value: Double,
        tax: Double? = null,
        shipping: Double? = null,
        coupon: String? = null,
        paymentMethod: String? = null
    ) {
        CypienSDK.conversionManager?.trackPurchase(transactionId, items, currency, value, tax, shipping, coupon, paymentMethod)
    }

    fun addPaymentInfo(items: List<CypienItem>, currency: String = "USD", value: Double? = null, paymentType: String? = null) {
        CypienSDK.conversionManager?.trackAddPaymentInfo(items, currency, value, paymentType)
    }

    fun addShippingInfo(items: List<CypienItem>, currency: String = "USD", value: Double? = null, shippingTier: String? = null) {
        CypienSDK.conversionManager?.trackAddShippingInfo(items, currency, value, shippingTier)
    }
}

// MARK: - Trigger API

object CypienTriggerAPI {
    /** Register callback for trigger events (popup, banner, toast, bottomSheet, ghostDiv). */
    fun onTrigger(callback: (CypienTriggerEvent) -> Unit) {
        CypienSDK.triggerManager?.onTrigger(callback)
    }

    /** Manually evaluate triggers for a screen. */
    fun evaluate(forScreen: String) {
        CypienSDK.triggerManager?.evaluate(forScreen)
    }
}

// MARK: - Debug API

/**
 * Debug/test API — exposes internal SDK state for test & debug apps.
 * Access via `CypienSDK.debug`.
 */
object CypienDebugAPI {

    /** Fetch interest from backend (suspend). */
    suspend fun fetchInterest(): String? = CypienSDK.interestManager?.fetchInterest()

    /** Set an interest override for testing. */
    fun setInterestOverride(interest: String, durationDays: Int) {
        CypienSDK.interestManager?.setOverride(interest, durationDays)
    }

    /** Clear interest override. */
    fun clearInterestOverride() {
        CypienSDK.interestManager?.clearOverride()
    }

    /** Current dominant segment name (e.g. "QUICK_SCANNER", "SIMPLE_VISITOR", "DETAIL_ORIENTED"). */
    val currentSegment: String? get() = ProcessorManager.latestSegmentName()

    /** Current A/B test variant assignments ([{experiment_id, variant_id}]). */
    val variantAssignments: List<Map<String, String>>
        get() = CypienSDK.abTestManager?.variantAssignments ?: emptyList()

    /** Workspace identifier (for debug apps). */
    val workspaceId: String? get() = CypienSDK.config?.workspaceId

    /** Workspace space identifier from resolved settings (for debug apps). */
    val workspaceSpace: String? get() = CypienSDK.workspaceSettings.workspaceSpace

    /** Resolved emit mode from workspace settings (for debug apps). */
    val resolvedEmitMode: String get() = CypienSDK.workspaceSettings.sdkSettings.emitMode ?: "dual"

    /** SDK configuration (for debug/test apps — mirrors iOS's public config access). */
    val config: CypienConfig? get() = CypienSDK.config

    /** Resolved workspace settings (for debug/test apps — mirrors iOS's public workspaceSettings access). */
    val workspaceSettings: CypienWorkspaceSettings get() = CypienSDK.workspaceSettings

    /** Whether Firebase Analytics (GA4) is available at runtime. */
    val isFirebaseAvailable: Boolean get() = io.cypien.sdk.emitters.GA4Bridge.isAvailable()

    /** Force flush the event buffer immediately. */
    fun forceEmit() { CypienSDK.emitter?.flushBuffer() }
}
