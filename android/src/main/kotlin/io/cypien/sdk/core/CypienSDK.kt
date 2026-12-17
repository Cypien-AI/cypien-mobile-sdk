package io.cypien.sdk.core

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import android.util.Log
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.emitters.EmitWorker
import io.cypien.sdk.inapp.CypienInAppMessage
import io.cypien.sdk.inapp.CypienInAppPresentation
import io.cypien.sdk.inapp.CypienInAppPresenter
import io.cypien.sdk.studio.CypienStudioPairing
import java.lang.ref.WeakReference
import io.cypien.sdk.content.ContentManager
import io.cypien.sdk.content.CypienContentResult
import io.cypien.sdk.content.CypienDynamicAction
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.content.TriggerManager
import io.cypien.sdk.content.CypienTriggerEvent
import io.cypien.sdk.experiment.ExperimentV2ArmAssignment
import io.cypien.sdk.experiment.ExperimentV2Manager
import io.cypien.sdk.experiment.ExperimentV2Manifest
import io.cypien.sdk.managers.ConversionManager
import io.cypien.sdk.managers.DeepLinkManager
import io.cypien.sdk.managers.ABTestManager
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SearchManager
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.recommendations.CypienProductCard
import io.cypien.sdk.recommendations.CypienRecommendationResult
import io.cypien.sdk.recommendations.RecommendationManager
import io.cypien.sdk.storage.StorageProvider
import io.cypien.sdk.trackers.*
import android.net.Uri
import androidx.work.WorkManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.net.URL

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
    internal var experimentV2Manager: ExperimentV2Manager? = null
    internal var recommendationManager: RecommendationManager? = null
    internal var inAppPresenter: CypienInAppPresenter? = null
    internal var studioPairing: CypienStudioPairing? = null
    internal var dynamicContentManager: DynamicContentManager? = null
    @Volatile private var currentActivityRef: WeakReference<Activity>? = null
    private var activityCallbacksRegistered = false
    internal var triggerManager: TriggerManager? = null
    internal var runtimeCoordinator: RuntimeCoordinator? = null
    @SuppressLint("StaticFieldLeak")
    internal var emitter: Emitter? = null
    private var geofenceManager: CypienGeofenceManager? = null
    var diagnostics: CypienDiagnostics? = null
        internal set

    /** Current SDK version string. */
    val sdkVersion: String get() = io.cypien.sdk.webview.CypienWebViewBridge.SDK_VERSION

    /** Host app versionName, or `"unknown"`. */
    val appVersion: String
        get() = try {
            val app = application ?: return "unknown"
            @Suppress("DEPRECATION")
            app.packageManager.getPackageInfo(app.packageName, 0).versionName ?: "unknown"
        } catch (_: Throwable) {
            "unknown"
        }

    /** Current resolved remote config (kill-switch, per-module toggles, sampling, OTA bridge override). */
    val remoteConfig: CypienRemoteConfig
        get() = workspaceSettings.remoteConfig

    /** Whether the SDK is globally enabled (kill-switch & version blocking). */
    val isSdkEnabled: Boolean
        get() = remoteConfig.isSdkEnabled(sdkVersion, appVersion)

    /** Whether a specific SDK module is enabled by remote config (also checks global kill-switch & version blocking). */
    @JvmStatic
    fun isModuleEnabled(module: CypienRemoteModule): Boolean =
        remoteConfig.isModuleEnabled(module, sdkVersion, appVersion)

    /** Whether verbose debug logging is enabled either locally (`config.debugMode`) or remotely (`debugDeviceIds`). */
    val isRemoteDebugEnabled: Boolean
        get() = config?.debugMode == true || remoteConfig.isRemoteDebugEnabled(storage?.getOrCreateAnonymousId())

    /** Sends a crash-proof, throttled, PII-free diagnostic report to `POST /sdk/v1/diagnostics`. */
    @JvmStatic
    @JvmOverloads
    fun reportDiagnostic(
        module: String,
        severity: CypienDiagnosticSeverity = CypienDiagnosticSeverity.ERROR,
        errorCode: String,
        message: String,
        screenName: String? = null
    ): Boolean = diagnostics?.report(module, severity, errorCode, message, screenName) ?: false

    /** Resolved workspace settings — starts as provided or cached, refreshed in background. */
    @Volatile internal var workspaceSettings: CypienWorkspaceSettings = CypienWorkspaceSettings.empty
    @Volatile private var telemetrySettingsResolved = false
    private var startupEventsSent = false
    private val locationController = CypienLocationController(
        telemetryEnabled = { isTelemetryEnabled },
        locationEnabled = { workspaceSettings.mobileSettings.locationEnabled },
        authorizationGranted = { CypienLocationAuthorization.isGranted(application) },
        precisionProvider = { CypienLocationAuthorization.precision(application) },
        onSnapshotAccepted = { reconcileGeofences(near = it) }
    )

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
        val storage = StorageProvider(ctx)
        val deviceId = storage.getOrCreateAnonymousId()
        val currentAppVersion = appVersion
        val currentSdkVersion = sdkVersion
        val diag = CypienDiagnostics(
            baseURL = (config.workspaceBaseURL ?: config.endpointURL).toString(),
            apiKey = config.apiKey,
            appId = ctx.packageName ?: "",
            sdkVersion = currentSdkVersion,
            appVersion = currentAppVersion,
            osVersion = android.os.Build.VERSION.RELEASE ?: "unknown",
            deviceIdProvider = { storage.getOrCreateAnonymousId() },
            screenNameProvider = { screenManager?.currentScreen?.screen },
            enabledProvider = { isSdkEnabled }
        )
        this.diagnostics = diag

        // ── Resolve workspace settings (stale-while-revalidate) ───────────────
        val fetcher = WorkspaceSettingsFetcher(
            workspaceId  = config.workspaceId,
            endpointURL  = (config.workspaceBaseURL ?: config.endpointURL).toString(),
            prefs        = ctx.getSharedPreferences("io.cypien.sdk", Context.MODE_PRIVATE),
            apiKey       = config.apiKey,
            appId        = ctx.packageName,
            debugMode    = config.debugMode,
            sdkVersion   = currentSdkVersion,
            appVersion   = currentAppVersion,
            deviceId     = deviceId,
            diagnostics  = diag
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

        val sessionMgr   = SessionManager(storage)
        val screenMgr    = ScreenManager(resolvedConfig)
        val emitter      = Emitter(
            ctx,
            resolvedConfig,
            telemetryEnabled = { isTelemetryEnabled },
            flushIntervalSecProvider = {
                val remoteFlush = workspaceSettings.remoteConfig.effectiveFlushIntervalSec
                if (remoteFlush > 0.0) remoteFlush.toLong().coerceAtLeast(1L) else resolvedConfig.emitInterval
            },
            maxBatchSizeProvider = { workspaceSettings.remoteConfig.effectiveMaxBatchSize },
            diagnostics = diag
        )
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
        val expV2Mgr      = ExperimentV2Manager(
            workspaceId = resolvedConfig.workspaceId,
            apiKey = resolvedConfig.apiKey,
            baseURL = (resolvedConfig.workspaceBaseURL ?: resolvedConfig.endpointURL).toString(),
            visitorIdProvider = { storage.getOrCreateAnonymousId() },
            sessionIdProvider = { sessionMgr.currentSession?.sessionId },
            eventEmitter = { event, params -> conversionMgr.track(event, params, deduplicate = false) },
            prefs = ctx.getSharedPreferences(TELEMETRY_PREFS_NAME, Context.MODE_PRIVATE)
        )
        val recoMgr       = RecommendationManager(
            workspaceId = resolvedConfig.workspaceId,
            apiKey = resolvedConfig.apiKey,
            baseURL = (resolvedConfig.workspaceBaseURL ?: resolvedConfig.endpointURL).toString(),
            visitorIdProvider = { storage.getOrCreateAnonymousId() },
            eventEmitter = { event, params -> conversionMgr.track(event, params, deduplicate = false) },
            prefs = ctx.getSharedPreferences(TELEMETRY_PREFS_NAME, Context.MODE_PRIVATE)
        )
        val inAppMgr      = CypienInAppPresenter(
            workspaceId = resolvedConfig.workspaceId,
            apiKey = resolvedConfig.apiKey,
            baseURL = (resolvedConfig.workspaceBaseURL ?: resolvedConfig.endpointURL).toString(),
            activityProvider = { currentActivityRef?.get() },
            eventEmitter = { event, params -> track(event, params) },
            prefs = ctx.getSharedPreferences(TELEMETRY_PREFS_NAME, Context.MODE_PRIVATE),
            isEnabledProvider = { isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI) },
            cooldownSecProvider = { workspaceSettings.remoteConfig.effectiveInAppCooldownSec },
            bridgeOverrideJsProvider = { workspaceSettings.remoteConfig.effectiveWebViewBridgeOverrideJs },
            diagnostics = diag
        )
        val studioMgr     = CypienStudioPairing(
            workspaceId = resolvedConfig.workspaceId,
            apiKey = resolvedConfig.apiKey,
            baseURL = (resolvedConfig.workspaceBaseURL ?: resolvedConfig.endpointURL).toString(),
            presenter = inAppMgr,
            activityProvider = { currentActivityRef?.get() },
            logHandler = { log(it) },
            isEnabledProvider = { isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING) },
            diagnostics = diag
        )
        val dynContentMgr = DynamicContentManager()

        this.storage               = storage
        this.sessionManager        = sessionMgr
        this.screenManager         = screenMgr
        this.conversionManager     = conversionMgr
        this.interestManager       = interestMgr
        this.contentManager        = contentMgr
        this.abTestManager         = abTestMgr
        this.experimentV2Manager   = expV2Mgr
        this.recommendationManager = recoMgr
        this.inAppPresenter        = inAppMgr
        this.studioPairing         = studioMgr
        this.dynamicContentManager = dynContentMgr
        this.triggerManager        = triggerMgr
        this.emitter               = emitter
        this.geofenceManager        = CypienGeofenceManager(
            context = ctx,
            locationAllowed = { geofenceAvailability == CypienGeofenceAvailability.AVAILABLE },
            onEvent = { event, zoneId ->
                conversionManager?.track(event, mapOf("zone_id" to zoneId), deduplicate = false)
            }
        )
        this.locationController.installProvider(CypienLocationProvider(ctx))
        telemetryPreferences(ctx).edit()
            .putBoolean(TRACKING_CONSENT_KEY, locationController.trackingConsentGranted)
            .apply()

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
        registerActivityTracker(application)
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

        // ── Background Experiment V2 manifest prefetch ─────────────────────────
        sdkScope.launch {
            if (isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) {
                expV2Mgr.refreshManifest()
            }
        }

        // ── Background GenUI In-App manifest prefetch ──────────────────────────
        sdkScope.launch {
            if (isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) {
                inAppMgr.refreshManifest()
            }
        }
    }

    private fun registerActivityTracker(app: Application) {
        if (activityCallbacksRegistered) return
        activityCallbacksRegistered = true
        app.registerActivityLifecycleCallbacks(object : Application.ActivityLifecycleCallbacks {
            override fun onActivityResumed(activity: Activity) {
                currentActivityRef = WeakReference(activity)
            }
            override fun onActivityPaused(activity: Activity) {
                if (currentActivityRef?.get() === activity) {
                    currentActivityRef = null
                }
            }
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {
                currentActivityRef = WeakReference(activity)
            }
            override fun onActivityStarted(activity: Activity) {
                currentActivityRef = WeakReference(activity)
            }
            override fun onActivityStopped(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {
                if (currentActivityRef?.get() === activity) {
                    currentActivityRef = null
                }
            }
        })
    }

    // MARK: - Screen Tracking

    @JvmStatic
    @JvmOverloads
    fun trackScreen(screenName: String, title: String? = null, params: Map<String, Any>? = null) {
        if (isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING)) {
            studioPairing?.onScreenTracked(screenName)
        }
        if (isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) {
            inAppPresenter?.evaluateForScreen(screenName)
        }
        if (!checkTracking()) return
        screenManager?.trackScreen(screenName, title, params)
    }

    @JvmStatic
    @JvmOverloads
    fun trackScreenWithPath(
        screenName: String,
        path: String,
        title: String? = null,
        params: Map<String, Any>? = null
    ) {
        if (isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING)) {
            studioPairing?.onScreenTracked(screenName)
        }
        if (isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) {
            inAppPresenter?.evaluateForScreen(screenName)
        }
        if (!checkTracking()) return
        val merged = mutableMapOf<String, Any>(
            "page_location" to path,
            "screen_path" to path
        )
        params?.let { merged.putAll(it) }
        screenManager?.trackScreen(screenName, title, merged)
    }

    // MARK: - WebView Bridge

    @JvmStatic
    fun attachWebView(webView: android.webkit.WebView) {
        io.cypien.sdk.webview.CypienWebViewBridge.attach(webView)
    }

    @JvmStatic
    fun detachWebView(webView: android.webkit.WebView) {
        io.cypien.sdk.webview.CypienWebViewBridge.detach(webView)
    }

    // MARK: - Event Tracking

    @JvmStatic
    @JvmOverloads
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
    val anonymousId: String?      get() = storage?.getOrCreateAnonymousId()
    val trackingConsentGranted: Boolean get() = locationController.trackingConsentGranted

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

    /** Experiment V2 API (`MURMUR3_32_BPS_V1` deterministic bucketing + manifest + QA preview). */
    val experiments: CypienExperimentsAPI get() = CypienExperimentsAPI

    /** Native JSON Recommendations API (`GET /sdk/v1/recommendations/:slotKey` + local `RECENTLY_VIEWED`). */
    val recommendations: CypienRecommendationsAPI get() = CypienRecommendationsAPI

    /** GenUI In-App Messaging API (`popup`, `bottomSheet`, `banner`, `toast`, `inlineSlot`). */
    val inApp: CypienInAppAPI get() = CypienInAppAPI

    /** Zero-Upload Studio Pair & Snap API (`cypien-studio?session=<token>`). */
    val studio: CypienStudioAPI get() = CypienStudioAPI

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
        if (isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) {
            experimentV2Manager?.applyDeepLinkOverride(uri)
        }
        if (isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING)) {
            studioPairing?.handleDeepLink(uri)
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
        locationController.reconcile()
        if (config?.requireLocationPermissionForTracking == true) applyTelemetryState()
        if (sessionManager?.onForeground() != true) return
        conversionManager?.track("app_foreground")
        if (isTelemetryEnabled) emitter?.startPeriodicEmit()
        reconcileGeofences()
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

    internal const val TRACKING_CONSENT_KEY = "cypien_tracking_consent_granted"
    internal const val OPT_OUT_KEY = "cypien_opted_out"
    internal const val TELEMETRY_PREFS_NAME = "io.cypien.sdk"
    internal const val STORAGE_PREFS_NAME = "io.cypien.sdk.prefs"

    /** Whether the user has opted out of all tracking. */
    val isOptedOut: Boolean
        get() = storage?.prefs?.getString(OPT_OUT_KEY) == "true"

    /** Whether remote telemetry collection and delivery are enabled. */
    val isTelemetryEnabled: Boolean
        get() {
            val sampleIdentifier = storage?.getOrCreateAnonymousId() ?: sessionManager?.currentSession?.sessionId ?: ""
            val remoteTrackingAllowed = workspaceSettings.mobileSettings.telemetryEnabled &&
                isModuleEnabled(CypienRemoteModule.TRACKING) &&
                remoteConfig.shouldSample(sampleIdentifier)
            return CypienTelemetryPolicy.allows(
                initialized = isInitialized,
                settingsResolved = telemetrySettingsResolved,
                optedOut = isOptedOut,
                remoteEnabled = remoteTrackingAllowed,
                trackingConsentGranted = locationController.trackingConsentGranted,
                locationPermissionGranted = CypienLocationAuthorization.isGranted(application),
                requireLocationPermissionForTracking = config?.requireLocationPermissionForTracking == true
            )
        }

    /** Whether location work may be performed by host integrations. */
    val isLocationEnabled: Boolean
        get() = workspaceSettings.mobileSettings.locationEnabled

    /** Whether a location provider may run. The SDK never requests permission. */
    val canUseLocation: Boolean
        get() = locationController.canUseLocation

    /** Effective OS location precision, respecting the user's approximate choice. */
    val locationPrecision: CypienLocationPrecision
        get() = locationController.precision

    /** Most recent valid foreground snapshot while consent and OS permission are active. */
    val locationSnapshot: CypienLocationSnapshot?
        get() = locationController.currentSnapshot()

    /** Current Android geofence support state. */
    val geofenceAvailability: CypienGeofenceAvailability
        get() = when {
            !isTelemetryEnabled || !locationController.canUseLocation -> CypienGeofenceAvailability.DISABLED
            locationController.precision != CypienLocationPrecision.FINE ->
                CypienGeofenceAvailability.FINE_LOCATION_PERMISSION_REQUIRED
            (config?.maxCypienGeofences ?: 0) <= 0 -> CypienGeofenceAvailability.CAPACITY_NOT_CONFIGURED
            else -> CypienGeofenceAvailability.AVAILABLE
        }

    /** Pass the host application's tracking consent to the SDK. */
    fun setTrackingConsent(granted: Boolean) {
        locationController.setTrackingConsent(granted)
        application?.let { telemetryPreferences(it).edit().putBoolean(TRACKING_CONSENT_KEY, granted).apply() }
        applyTelemetryState()
        if (granted) emitStartupEventsIfReady()
    }

    /** Pass the host application's location consent to the SDK. */
    fun setLocationConsent(granted: Boolean) {
        locationController.setLocationConsent(granted)
        reconcileGeofences()
    }

    /** Stop all tracking immediately. Persists across app restarts. */
    fun optOut() {
        locationController.setTrackingConsent(false)
        locationController.setLocationConsent(false)
        application?.let { telemetryPreferences(it).edit().putBoolean(TRACKING_CONSENT_KEY, false).apply() }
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
        experimentV2Manager?.reset()
        recommendationManager?.reset()
        inAppPresenter?.reset()
        studioPairing?.unpair()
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
        locationController.reconcile()
        val active = isTelemetryEnabled
        val trackers = workspaceSettings.sdkSettings.enabledTrackers
        if (active && trackers.touch) TouchTracker.start() else TouchTracker.stop()
        if (active && trackers.scroll) ScrollTracker.start() else ScrollTracker.stop()
        if (active && trackers.form) application?.let(FormTracker::start) else FormTracker.stop()
        if (active && trackers.error) application?.let(ErrorTracker::start) else ErrorTracker.stop()

        val networkActive = active && config?.autoInterceptNetwork == true &&
            (workspaceSettings.mobileSettings.revision == 0 || trackers.network)
        if (networkActive) NetworkInterceptor.register() else NetworkInterceptor.unregister()
        if (active) emitter?.startPeriodicEmit() else {
            emitter?.stopPeriodicEmit()
            application?.let {
                WorkManager.getInstance(it).cancelUniqueWork(EmitWorker.UNIQUE_NAME)
            }
        }
        if (active) triggerManager?.start() else triggerManager?.stop()
        if (!isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING) && studioPairing?.isPaired == true) {
            studioPairing?.unpair()
        }
        if (!isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) {
            inAppPresenter?.dismiss(emitCloseEvent = false)
        }
        reconcileGeofences()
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
        return isTelemetryEnabled
    }

    private fun checkInit(): Boolean {
        if (!isInitialized) {
            Log.w("CypienSDK", "SDK not initialized. Call CypienSDK.initialize() first.")
        }
        return isInitialized
    }

    private fun captureForegroundLocation() {
        locationController.captureForegroundSnapshot()
    }

    private fun reconcileGeofences(near: CypienLocationSnapshot? = null) {
        geofenceManager?.reconcile(
            zones = workspaceSettings.geoZones,
            near = near ?: locationController.currentSnapshot(),
            enabled = geofenceAvailability == CypienGeofenceAvailability.AVAILABLE,
            limit = config?.maxCypienGeofences ?: 0
        )
    }

    internal fun handleGeofenceTransition(identifier: String, transition: CypienGeoTransition) {
        geofenceManager?.handleTransition(identifier, transition)
    }

    private fun telemetryPreferences(context: Context) =
        context.getSharedPreferences(TELEMETRY_PREFS_NAME, Context.MODE_PRIVATE)

    internal fun log(msg: String) {
        if (isRemoteDebugEnabled) {
            Log.d("CypienSDK", msg)
            logObserver?.invoke(msg)
        }
    }
}

internal object CypienTelemetryPolicy {
    fun allows(
        initialized: Boolean,
        settingsResolved: Boolean,
        optedOut: Boolean,
        remoteEnabled: Boolean,
        trackingConsentGranted: Boolean,
        locationPermissionGranted: Boolean = true,
        requireLocationPermissionForTracking: Boolean = false
    ) = initialized && settingsResolved && !optedOut && remoteEnabled && trackingConsentGranted &&
        (!requireLocationPermissionForTracking || locationPermissionGranted)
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
        CypienSDK.recommendationManager?.recordViewedProduct(item.itemId)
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


// MARK: - Experiment V2 API

/**
 * Convenience wrapper for Experiment V2 (`MURMUR3_32_BPS_V1` deterministic bucketing + manifest + QA preview).
 * Accessible from Kotlin as `CypienSDK.experiments` and from Java as `Cypien.experiments()`.
 */
object CypienExperimentsAPI {

    /** Kotlin coroutine API: fetches manifest if needed and returns assigned arm. */
    suspend fun getArm(experimentKey: String): ExperimentV2ArmAssignment? {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return null
        return CypienSDK.experimentV2Manager?.getArm(experimentKey)
    }

    /** Java-friendly callback API: fetches manifest if needed and delivers assigned arm on Main dispatcher. */
    fun getArm(experimentKey: String, callback: CypienCallback<ExperimentV2ArmAssignment?>) {
        CypienSDK.sdkScope.launch {
            val result = if (CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) {
                CypienSDK.experimentV2Manager?.getArm(experimentKey)
            } else null
            callback.onResult(result)
        }
    }

    /** Synchronously resolves the arm from the cached manifest without network I/O. */
    fun cachedArm(experimentKey: String): ExperimentV2ArmAssignment? {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return null
        return CypienSDK.experimentV2Manager?.cachedArm(experimentKey)
    }

    /** Returns all currently assigned arms from the cached manifest (read-only, for debug/inspection). */
    fun allAssignedArms(): List<ExperimentV2ArmAssignment> {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return emptyList()
        return CypienSDK.experimentV2Manager?.allAssignedArms() ?: emptyList()
    }

    /** Refreshes the Experiment V2 manifest from the backend. */
    suspend fun refreshManifest(force: Boolean = true): ExperimentV2Manifest? {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return null
        return CypienSDK.experimentV2Manager?.refreshManifest(force)
    }

    /** Java-friendly manifest refresh callback. */
    @JvmOverloads
    fun refreshManifest(force: Boolean = true, callback: CypienCallback<ExperimentV2Manifest?>? = null) {
        CypienSDK.sdkScope.launch {
            val manifest = if (CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) {
                CypienSDK.experimentV2Manager?.refreshManifest(force)
            } else null
            callback?.onResult(manifest)
        }
    }

    /** Tracks a canonical `cypien_experiment_exposed` event, deduplicated per session. */
    @JvmOverloads
    fun trackExposure(
        experimentKey: String,
        surface: String = "mobile_app",
        placementKey: String? = null,
        bindingUid: String? = null,
        moduleType: String? = null
    ) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return
        CypienSDK.experimentV2Manager?.trackExposure(
            experimentKey = experimentKey,
            surface = surface,
            placementKey = placementKey,
            bindingUid = bindingUid,
            moduleType = moduleType
        )
    }

    /** Tracks a canonical `cypien_experiment_exposed` event for a resolved assignment. */
    @JvmOverloads
    fun trackExposure(
        assignment: ExperimentV2ArmAssignment,
        surface: String = "mobile_app",
        placementKey: String? = null,
        bindingUid: String? = null,
        moduleType: String? = null
    ) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.EXPERIMENTS)) return
        CypienSDK.experimentV2Manager?.trackExposure(
            assignment = assignment,
            surface = surface,
            placementKey = placementKey,
            bindingUid = bindingUid,
            moduleType = moduleType
        )
    }

    /** Active global QA preview override (`"control"`, `"variant"`, or arm key), if any. */
    val activePreviewOverride: String?
        get() = CypienSDK.experimentV2Manager?.activePreviewOverride

    /** Manually sets a QA preview override (`"control"`, `"variant"`, arm key, or null/"off" to clear). */
    fun setPreviewOverride(armOverride: String?) {
        CypienSDK.experimentV2Manager?.setPreviewOverride(armOverride)
    }

    /** Clears all QA preview overrides. */
    fun clearPreviewOverride() {
        CypienSDK.experimentV2Manager?.clearPreviewOverride()
    }
}

// MARK: - Recommendations API

/**
 * Convenience wrapper for native JSON Recommendations and local `RECENTLY_VIEWED` tracking.
 * Accessible from Kotlin as `CypienSDK.recommendations` and from Java as `Cypien.recommendations()`.
 */
object CypienRecommendationsAPI {

    /** Kotlin coroutine API: fetches JSON recommendation cards from `GET /sdk/v1/recommendations/:slotKey`. */
    suspend fun fetch(
        slotKey: String,
        sku: String? = null,
        limit: Int? = null
    ): CypienRecommendationResult {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) {
            return CypienRecommendationResult(slotKey)
        }
        return CypienSDK.recommendationManager?.fetch(slotKey, sku, limit)
            ?: CypienRecommendationResult(slotKey)
    }

    /** Java-friendly callback API for `fetch(slotKey, sku, limit, callback)`. */
    @JvmOverloads
    fun fetch(
        slotKey: String,
        sku: String? = null,
        limit: Int? = null,
        callback: CypienCallback<CypienRecommendationResult>
    ) {
        CypienSDK.sdkScope.launch {
            val result = if (CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) {
                CypienSDK.recommendationManager?.fetch(slotKey, sku, limit)
                    ?: CypienRecommendationResult(slotKey)
            } else {
                CypienRecommendationResult(slotKey)
            }
            callback.onResult(result)
        }
    }

    /** Records a viewed product SKU into the local `RECENTLY_VIEWED` store (max 50, 30-day TTL). */
    fun recordViewedProduct(sku: String) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) return
        CypienSDK.recommendationManager?.recordViewedProduct(sku)
    }

    /** Returns active locally tracked recently viewed SKUs, newest first. */
    @JvmOverloads
    fun getRecentlyViewedSkus(limit: Int = RecommendationManager.MAX_RECENTLY_VIEWED_COUNT): List<String> {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) return emptyList()
        return CypienSDK.recommendationManager?.getRecentlyViewedSkus(limit) ?: emptyList()
    }

    /** Kotlin coroutine API: hydrates recently viewed SKUs via `GET /script/products/v1/cards`. */
    suspend fun fetchRecentlyViewed(limit: Int = 10): List<CypienProductCard> {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) return emptyList()
        return CypienSDK.recommendationManager?.fetchRecentlyViewed(limit) ?: emptyList()
    }

    /** Java-friendly callback API for `fetchRecentlyViewed`. */
    @JvmOverloads
    fun fetchRecentlyViewed(limit: Int = 10, callback: CypienCallback<List<CypienProductCard>>) {
        CypienSDK.sdkScope.launch {
            val cards = if (CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) {
                CypienSDK.recommendationManager?.fetchRecentlyViewed(limit) ?: emptyList()
            } else emptyList()
            callback.onResult(cards)
        }
    }

    /** Emits `cypien_recommendation_impression`. */
    @JvmOverloads
    fun trackImpression(
        slotKey: String,
        cards: List<CypienProductCard>,
        strategy: String? = null,
        listingUid: String? = null
    ) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) return
        CypienSDK.recommendationManager?.trackImpression(slotKey, cards, strategy, listingUid)
    }

    /** Emits `cypien_recommendation_click`. */
    @JvmOverloads
    fun trackClick(
        slotKey: String,
        card: CypienProductCard,
        rank: Int? = null,
        strategy: String? = null,
        listingUid: String? = null
    ) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.RECOMMENDATIONS)) return
        CypienSDK.recommendationManager?.trackClick(slotKey, card, rank, strategy, listingUid)
    }
}

/**
 * GenUI In-App Messaging API (`popup`, `bottomSheet`, `banner`, `toast`, `inlineSlot`).
 * Java-compatible via `Cypien.inApp()`.
 */
object CypienInAppAPI {

    suspend fun refreshManifest(): List<CypienInAppMessage> {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) return emptyList()
        return CypienSDK.inAppPresenter?.refreshManifest() ?: emptyList()
    }

    fun refreshManifest(callback: CypienCallback<List<CypienInAppMessage>>) {
        CypienSDK.sdkScope.launch {
            val messages = if (CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) {
                CypienSDK.inAppPresenter?.refreshManifest() ?: emptyList()
            } else emptyList()
            callback.onResult(messages)
        }
    }

    fun cachedMessages(): List<CypienInAppMessage> {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) return emptyList()
        return CypienSDK.inAppPresenter?.cachedMessages() ?: emptyList()
    }

    @JvmOverloads
    fun present(message: CypienInAppMessage, ignoreFrequencyCap: Boolean = false) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) return
        CypienSDK.inAppPresenter?.present(message, ignoreFrequencyCap)
    }

    @JvmOverloads
    fun showPreview(
        html: String,
        presentation: CypienInAppPresentation = CypienInAppPresentation.POPUP,
        layerUid: String = "studio_preview",
        name: String = "Studio Preview"
    ) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) return
        CypienSDK.inAppPresenter?.presentPreview(html, presentation, layerUid, name)
    }

    fun dismiss() {
        CypienSDK.inAppPresenter?.dismiss(emitCloseEvent = false)
    }

    fun messageForSlot(slotKey: String): CypienInAppMessage? {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.IN_APP_GEN_UI)) return null
        return CypienSDK.inAppPresenter?.messageForSlot(slotKey)
    }

    fun registerInlinePreviewListener(
        slotKey: String,
        listener: CypienInAppPresenter.InlinePreviewListener
    ) {
        CypienSDK.inAppPresenter?.registerInlinePreviewListener(slotKey, listener)
    }

    fun unregisterInlinePreviewListener(
        slotKey: String,
        listener: CypienInAppPresenter.InlinePreviewListener
    ) {
        CypienSDK.inAppPresenter?.unregisterInlinePreviewListener(slotKey, listener)
    }

    @JvmOverloads
    fun clearInlinePreview(slotKey: String? = null) {
        CypienSDK.inAppPresenter?.clearInlinePreview(slotKey)
    }
}

/**
 * Zero-Upload Studio Pair & Snap API (`cypien-studio?session=<token>`).
 * Java-compatible via `Cypien.studio()`.
 */
object CypienStudioAPI {

    fun isPaired(): Boolean = CypienSDK.studioPairing?.isPaired ?: false

    fun getSessionToken(): String? = CypienSDK.studioPairing?.sessionToken

    fun pair(sessionToken: String) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING)) return
        CypienSDK.studioPairing?.pair(sessionToken)
    }

    fun unpair() {
        CypienSDK.studioPairing?.unpair()
    }

    @JvmOverloads
    fun snapCurrentScreen(screenName: String? = null) {
        if (!CypienSDK.isModuleEnabled(CypienRemoteModule.STUDIO_PAIRING)) return
        CypienSDK.studioPairing?.snapCurrentScreen(screenName)
    }
}
