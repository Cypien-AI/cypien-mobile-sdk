package io.cypien.sdk.core

import android.annotation.SuppressLint
import android.app.Application
import android.content.Context
import android.content.pm.PackageManager
import android.Manifest
import android.os.Build
import android.util.Log
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.emitters.EmitWorker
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
import io.cypien.sdk.managers.SearchManager
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
import io.cypien.sdk.trackers.*
import android.net.Uri
import androidx.work.WorkManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.net.URL

/** Effective OS-provided location precision. The SDK never upgrades this value. */
enum class CypienLocationPrecision {
    FINE,
    COARSE,
    UNAVAILABLE
}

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
    @Volatile internal var application: Application? = null

    @SuppressLint("StaticFieldLeak")
    internal var storage: StorageProvider? = null
    internal var sessionManager: SessionManager? = null
    internal var screenManager: ScreenManager? = null
    internal var conversionManager: ConversionManager? = null
    internal var interestManager: InterestManager? = null
    internal var contentManager: ContentManager? = null
    internal var abTestManager: ABTestManager? = null
    internal var dynamicContentManager: DynamicContentManager? = null
    internal var triggerManager: TriggerManager? = null
    internal var runtimeCoordinator: RuntimeCoordinator? = null
    @SuppressLint("StaticFieldLeak")
    internal var emitter: Emitter? = null

    /** Resolved workspace settings — starts as provided or cached, refreshed in background. */
    @Volatile internal var workspaceSettings: CypienWorkspaceSettings = CypienWorkspaceSettings.empty
    @Volatile private var telemetrySettingsResolved = false
    private var startupEventsSent = false
    @Volatile private var trackingConsentGranted = false
    @Volatile private var locationConsentGranted = false
    @Volatile private var locationProvider: CypienLocationProvider? = null

    /** Deep link stored until workspace override rules are available. */
    private var pendingDeepLink: Uri? = null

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
            endpointURL  = (config.workspaceBaseURL ?: URL("https://gateway.cypien.ai")).toString(),
            prefs        = ctx.getSharedPreferences("io.cypien.sdk", Context.MODE_PRIVATE),
            apiKey       = config.apiKey,
            debugMode    = config.debugMode
        )
        val settingsLoad = fetcher.load(config.workspaceSettings) { fresh ->
            val runtime = runtimeCoordinator ?: return@load
            val deepLink = pendingDeepLink
            pendingDeepLink = null
            runtime.settingsDidInstall(fresh, deepLink)
            log("WorkspaceSettings refreshed from remote.")
        }
        val initial = settingsLoad.initial
        workspaceSettings = initial
        telemetrySettingsResolved = settingsLoad.telemetryResolved
        ctx.getSharedPreferences("io.cypien.sdk", Context.MODE_PRIVATE).edit()
            .putBoolean(WorkspaceSettingsFetcher.TELEMETRY_ENABLED_KEY, initial.mobileSettings.telemetryEnabled)
            .putBoolean(WorkspaceSettingsFetcher.TELEMETRY_RESOLVED_KEY, settingsLoad.telemetryResolved)
            .apply()

        val resolvedConfig = config.resolved(initial)
        this.config = resolvedConfig

        val storage      = StorageProvider(ctx)
        val sessionMgr   = SessionManager(storage)
        val screenMgr    = ScreenManager(resolvedConfig)
        val emitter      = Emitter(ctx, resolvedConfig, telemetryEnabled = { isTelemetryEnabled })
        val triggerMgr    = TriggerManager()
        val conversionMgr = ConversionManager(
            storage,
            sessionMgr,
            screenMgr,
            emitter,
            onEventRegistered = triggerMgr::reevaluate,
            settingsProvider = { workspaceSettings },
            telemetryEnabled = { isTelemetryEnabled }
        )
        val interestMgr   = InterestManager(storage, resolvedConfig)
        val contentMgr    = ContentManager(resolvedConfig)
        val abTestMgr     = ABTestManager(storage, resolvedConfig)
        val dynContentMgr = DynamicContentManager()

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
        this.locationProvider      = CypienLocationProvider(ctx)

        val runtime = RuntimeCoordinator(
            scope = sdkScope,
            screenManager = screenMgr,
            interestManager = interestMgr,
            searchManager = SearchManager,
            contentManager = contentMgr,
            dynamicContentManager = dynContentMgr,
            triggerManager = triggerMgr,
            installSettings = {
                workspaceSettings = it
                telemetrySettingsResolved = true
                applyTelemetryState()
                emitStartupEventsIfReady()
            },
            handleDeepLink = { uri, trackScreen -> DeepLinkManager.handle(uri, trackScreen) }
        )
        runtimeCoordinator = runtime

        screenMgr.setConversionManager(conversionMgr)
        screenMgr.onScreenTracked = { screenName, screenType ->
            runtime.screenDidChange(screenName, screenType)
        }
        sessionMgr.onNewSession = { runtime.sessionDidStart() }

        runtime.settingsDidInstall(initial, pendingDeepLink = null)
        telemetrySettingsResolved = settingsLoad.telemetryResolved

        sessionMgr.startSession()

        isInitialized = true
        AppLifecycleObserver.register()
        applyTelemetryState()
        emitStartupEventsIfReady()
        log("SDK initialized. workspaceId=${config.workspaceId}")

        // ── Background settings refresh ────────────────────────────────────────
        sdkScope.launch {
            settingsLoad.refresh()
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
        log("userId set: $userId")
    }

    fun setUserProperties(properties: Map<String, Any>) {
        if (!checkInit()) return
        storage?.setUserProperties(properties)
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
        SearchManager.track(query, screenManager?.currentScreen?.screenType?.name ?: "SEARCH")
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

    /** Published recommendation listings for the current screen/audience. */
    val dynamicListing: CypienDynamicListingAPI get() = CypienDynamicListingAPI

    /** Trigger API — condition-based popup, banner, toast, bottomSheet, ghostDiv. */
    val triggers: CypienTriggerAPI get() = CypienTriggerAPI

    // MARK: - Deep Link

    fun handleDeepLink(uri: Uri) {
        if (!checkInit()) return
        if (workspaceSettings.overrides.isEmpty()) {
            pendingDeepLink = uri
            log("Deep link stored pending workspace overrides: $uri")
        }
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
        if (sessionManager?.onForeground() != true) return
        conversionManager?.track("app_foreground")
        if (isTelemetryEnabled) emitter?.startPeriodicEmit()
        captureForegroundLocation()
        log("App foreground")
    }

    internal fun onBackground() {
        if (!isInitialized) return
        if (sessionManager?.onBackground() != true) return
        conversionManager?.track("app_background")
        if (isTelemetryEnabled) emitter?.flushBackground()
        log("App background")
    }

    // MARK: - GDPR / Privacy

    private const val OPT_OUT_KEY = "cypien_opted_out"
    private const val LOCATION_CACHE_TTL_MS = 15 * 60 * 1000L
    private const val MAX_LOCATION_ACCURACY_METERS = 500.0

    /** Whether the user has opted out of all tracking. */
    val isOptedOut: Boolean
        get() = storage?.prefs?.getString(OPT_OUT_KEY) == "true"

    /** Whether remote telemetry collection and delivery are enabled. */
    val isTelemetryEnabled: Boolean
        get() = isInitialized && telemetrySettingsResolved &&
            !isOptedOut && workspaceSettings.mobileSettings.telemetryEnabled

    /** Whether location work may be performed by host integrations. */
    val isLocationEnabled: Boolean
        get() = workspaceSettings.mobileSettings.locationEnabled

    /** Whether a location provider may run. The SDK never requests permission. */
    val canUseLocation: Boolean
        get() = isInitialized && isTelemetryEnabled && isLocationEnabled &&
            trackingConsentGranted && locationConsentGranted && hasLocationPermission()

    /** Effective OS location precision, respecting the user's approximate choice. */
    val locationPrecision: CypienLocationPrecision
        get() = when {
            hasFineLocationPermission() -> CypienLocationPrecision.FINE
            hasCoarseLocationPermission() -> CypienLocationPrecision.COARSE
            else -> CypienLocationPrecision.UNAVAILABLE
        }

    /** Most recent valid foreground snapshot while consent and OS permission are active. */
    val locationSnapshot: CypienLocationSnapshot?
        get() = if (canUseLocation) {
            locationProvider?.currentSnapshot(
                maxAgeMillis = LOCATION_CACHE_TTL_MS,
                maxAccuracyMeters = MAX_LOCATION_ACCURACY_METERS
            )
        } else {
            null
        }

    /** Pass the host application's tracking consent to the SDK. */
    fun setTrackingConsent(granted: Boolean) {
        trackingConsentGranted = granted
    }

    /** Pass the host application's location consent to the SDK. */
    fun setLocationConsent(granted: Boolean) {
        locationConsentGranted = granted
    }

    /** Stop all tracking immediately. Persists across app restarts. */
    fun optOut() {
        trackingConsentGranted = false
        locationConsentGranted = false
        locationProvider?.clearCachedSnapshot()
        storage?.prefs?.setString(OPT_OUT_KEY, "true")
        applyTelemetryState()
        log("User opted out — tracking stopped.")
    }

    /** Resume tracking after a previous optOut() call. */
    fun optIn() {
        storage?.prefs?.setString(OPT_OUT_KEY, "false")
        if (!isInitialized) return
        applyTelemetryState()
        log("User opted in — tracking resumed.")
    }

    /**
     * Delete all locally stored user data (GDPR Article 17 — right to erasure).
     * Also calls optOut() to halt further collection.
     */
    fun deleteUserData() {
        optOut()
        emitter?.clearQueue()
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

    private fun applyTelemetryState() {
        if (!isInitialized) return
        val active = isTelemetryEnabled
        val trackers = workspaceSettings.sdkSettings.enabledTrackers
        if (active && trackers.touch) TouchTracker.start() else TouchTracker.stop()
        if (active && trackers.scroll) ScrollTracker.start() else ScrollTracker.stop()
        if (active && trackers.form) application?.let(FormTracker::start) else FormTracker.stop()
        if (active && trackers.error) application?.let(ErrorTracker::start) else ErrorTracker.stop()

        val networkActive = active && config?.autoInterceptNetwork == true &&
            (workspaceSettings.mobileSettings.revision == 0 || trackers.network)
        if (networkActive) NetworkInterceptor.register() else NetworkInterceptor.unregister()
        if (active) ProcessorManager.start() else ProcessorManager.stop()
        if (active) emitter?.startPeriodicEmit() else {
            emitter?.stopPeriodicEmit()
            application?.let {
                WorkManager.getInstance(it).cancelUniqueWork(EmitWorker.UNIQUE_NAME)
            }
        }
        if (active) triggerManager?.start() else triggerManager?.stop()
    }

    private fun emitStartupEventsIfReady() {
        if (!isInitialized || !isTelemetryEnabled || startupEventsSent) return
        sessionManager?.flushPendingSessionStart()
        storage?.let { store ->
            if (workspaceSettings.mobileSettings.isAutomaticEventEnabled("app_first_open") &&
                store.markAppFirstOpenIfNeeded()) {
                conversionManager?.track("app_first_open")
            }
        }
        conversionManager?.track("sdk_initialized")
        startupEventsSent = true
        onForeground()
    }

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

    private fun hasLocationPermission(): Boolean {
        return hasCoarseLocationPermission() || hasFineLocationPermission()
    }

    private fun hasCoarseLocationPermission(): Boolean = hasPermission(Manifest.permission.ACCESS_COARSE_LOCATION)

    private fun hasFineLocationPermission(): Boolean = hasPermission(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun hasPermission(permission: String): Boolean {
        val app = application ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        } else {
            app.packageManager.checkPermission(permission, app.packageName) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun captureForegroundLocation() {
        val provider = locationProvider ?: return
        if (!canUseLocation) {
            provider.clearCachedSnapshot()
            return
        }
        val precision = locationPrecision
        if (precision == CypienLocationPrecision.UNAVAILABLE) {
            provider.clearCachedSnapshot()
            return
        }
        provider.captureForegroundSnapshot(
            precision,
            LOCATION_CACHE_TTL_MS,
            MAX_LOCATION_ACCURACY_METERS
        ) {
            if (!canUseLocation) provider.clearCachedSnapshot()
        }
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

object CypienDynamicListingAPI {
    /** Receive an eligible listing. Render its HTML in a WebView or native component. */
    fun onListing(callback: (CypienDynamicListing) -> Unit) {
        CypienSDK.dynamicContentManager?.onListing(callback)
    }

    fun evaluate(forScreen: String) {
        CypienSDK.dynamicContentManager?.evaluateListings(forScreen)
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

    /** SDK configuration (for debug/test apps — mirrors iOS's public config access). */
    val config: CypienConfig? get() = CypienSDK.config

    /** Resolved workspace settings (for debug/test apps — mirrors iOS's public workspaceSettings access). */
    val workspaceSettings: CypienWorkspaceSettings get() = CypienSDK.workspaceSettings

    /** Force flush the event buffer immediately. */
    fun forceEmit() { CypienSDK.emitter?.flushBuffer() }
}
