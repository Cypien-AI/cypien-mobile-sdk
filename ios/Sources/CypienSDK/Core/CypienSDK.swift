import Foundation
import UIKit

/// Main entry point for the Cypien Mobile SDK.
/// All SDK functionality is accessed through the `shared` singleton.
///
/// Usage:
/// ```swift
/// Cypien.shared.initialize(config: config)
/// Cypien.shared.trackScreen("ProductDetail", title: "Running Shoes")
/// Cypien.shared.track(event: "add_to_cart", parameters: ["item_id": "SKU-123"])
/// ```
public final class Cypien {

    // MARK: - Singleton

    public static let shared = Cypien()
    private init() {}

    // MARK: - Internal state

    public private(set) var config: CypienConfig?
    public private(set) var isInitialized = false

    /// Optional log observer — called for every SDK log message.
    /// Set before `initialize()` to capture all initialization logs (config fetch, emit, etc.).
    /// Called on whatever thread the log originates from.
    public var logObserver: ((String) -> Void)?

    // Managers — lazily resolved after initialize()
    internal var sessionManager: SessionManager?
    internal var screenManager: ScreenManager?
    internal var conversionManager: ConversionManager?
    internal var interestManager: InterestManager?
    internal var searchManager: SearchManager?
    internal var contentManager: ContentManager?
    internal var abTestManager: ABTestManager?
    internal var experimentV2Manager: ExperimentV2Manager?
    internal var recommendationManager: RecommendationManager?
    internal var inAppPresenter: CypienInAppPresenter?
    internal var studioPairing: CypienStudioPairing?
    internal var dynamicContentManager: DynamicContentManager?
    internal var triggerManager: TriggerManager?
    internal var runtimeCoordinator: RuntimeCoordinator?
    internal var emitter: Emitter?
    internal var storage: StorageProvider?
    public internal(set) var diagnostics: CypienDiagnostics?

    /// Current SDK version string.
    public var sdkVersion: String { CypienWebViewBridge.sdkVersion }

    /// Host app marketing version (`CFBundleShortVersionString`), or `"unknown"`.
    public var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown"
    }

    /// Current resolved remote config (kill-switch, per-module toggles, sampling, OTA bridge override).
    public var remoteConfig: CypienRemoteConfig {
        workspaceSettings.remoteConfig
    }

    /// Whether the SDK is globally enabled (kill-switch & version blocking).
    public var isSdkEnabled: Bool {
        remoteConfig.isSdkEnabled(sdkVersion: sdkVersion, appVersion: appVersion)
    }

    /// Whether a specific SDK module is enabled by remote config (also checks global kill-switch & version blocking).
    public func isModuleEnabled(_ module: CypienRemoteModule) -> Bool {
        remoteConfig.isModuleEnabled(module, sdkVersion: sdkVersion, appVersion: appVersion)
    }

    /// Whether verbose debug logging is enabled either locally (`config.debugMode`) or remotely (`debugDeviceIds`).
    public var isRemoteDebugEnabled: Bool {
        config?.debugMode == true || remoteConfig.isRemoteDebugEnabled(deviceId: anonymousId)
    }

    /// Sends a crash-proof, throttled, PII-free diagnostic report to `POST /sdk/v1/diagnostics`.
    @discardableResult
    public func reportDiagnostic(
        module: String,
        severity: CypienDiagnosticSeverity = .error,
        errorCode: String,
        message: String,
        screenName: String? = nil
    ) -> Bool {
        diagnostics?.report(
            module: module,
            severity: severity,
            errorCode: errorCode,
            message: message,
            screenName: screenName
        ) ?? false
    }

    /// Resolved workspace settings — starts as provided value or cached, then
    /// refreshed from remote in the background (stale-while-revalidate).
    public internal(set) var workspaceSettings: CypienWorkspaceSettings = .empty
    private var telemetrySettingsResolved = false
    private var startupEventsSent = false
    internal lazy var locationController = CypienLocationController(
        provider: CypienLocationProvider(),
        telemetryEnabled: { [weak self] in self?.isTelemetryEnabled ?? false },
        locationEnabled: { [weak self] in self?.workspaceSettings.mobileSettings.locationEnabled ?? false },
        onAuthorizationChanged: { [weak self] in self?.applyTelemetryState() },
        onSnapshotAccepted: { [weak self] in self?.reconcileGeofences(near: $0) }
    )
    internal lazy var geofenceManager = CypienGeofenceManager(
        locationAllowed: { [weak self] in self?.locationController.canUseLocation ?? false }
    ) { [weak self] event, zoneId in
        guard let self else { return }
        self.conversionManager?.track(
            event: event,
            parameters: ["zone_id": zoneId],
            deduplicate: false
        )
    }

    /// Deep link URL stored when it arrives before workspace settings are fetched.
    /// Re-evaluated once overrides are available.
    private var pendingDeepLinkURL: URL?
    private var lifecycleObservers: [NSObjectProtocol] = []

    // MARK: - Initialize

    /// Convenience alias for `initialize(config:)` aligned with v2 API.
    public func configure(_ config: CypienConfig) {
        initialize(config: config)
    }

    /// Initialize the SDK. Must be called before any tracking.
    /// Typically called in `application(_:didFinishLaunchingWithOptions:)`.
    ///
    /// - Parameter config: SDK configuration. If `workspaceSettings` is nil the SDK
    ///   fetches them from `{endpointURL host}/script/workspace/conversion-settings`
    ///   automatically, using cached settings from the previous launch while the
    ///   network request is in flight.
    public func initialize(config: CypienConfig) {
        guard !isInitialized else {
            log("SDK already initialized — skipping.")
            return
        }

        // Suppress tracking on simulator / test environment (mirror: bot detection on web)
        // Allow tracking on simulator/emulator when debugMode is enabled (for test apps)
        if Environment.shouldSuppressTracking && !config.debugMode {
            print("[CypienSDK] Tracking suppressed in \(Environment.description) environment.")
            return
        }

        let storage = StorageProvider()
        let deviceId = storage.getOrCreateAnonymousId()
        let currentAppVersion = appVersion
        let currentSdkVersion = sdkVersion
        let diag = CypienDiagnostics(
            baseURL: config.workspaceBaseURL ?? config.endpointURL,
            apiKey: config.apiKey,
            sdkVersion: currentSdkVersion,
            appVersion: currentAppVersion,
            osVersion: DeviceTracker.shared.deviceTrack.osVersion,
            deviceIdProvider: { [weak storage] in storage?.getOrCreateAnonymousId() ?? "" },
            screenNameProvider: { [weak self] in self?.screenManager?.currentScreen?.screen },
            enabledProvider: { [weak self] in self?.isSdkEnabled ?? true }
        )
        self.diagnostics = diag

        // ── Resolve workspace settings (stale-while-revalidate) ───────────────
        let fetcher = WorkspaceSettingsFetcher(
            workspaceId: config.workspaceId,
            endpointURL: config.endpointURL,
            workspaceBaseURL: config.workspaceBaseURL,
            apiKey: config.apiKey,
            debugMode: config.debugMode,
            sdkVersion: currentSdkVersion,
            appVersion: currentAppVersion,
            deviceId: deviceId,
            diagnostics: diag
        )
        let settingsLoad = fetcher.load(
            manualSettings: config.workspaceSettings,
            installFreshSettings: { [weak self] fresh in
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    let pendingDeepLink = self.pendingDeepLinkURL
                    self.pendingDeepLinkURL = nil
                    self.runtimeCoordinator?.settingsDidInstall(fresh, pendingDeepLink: pendingDeepLink)
                    self.log("✅ WorkspaceSettings refreshed — space=\(fresh.workspaceSpace ?? "nil") pages=\(fresh.pageSettings.pages.count) conversions=\(fresh.conversionSettings.screens.count) abTests=\(fresh.abTests.count) triggers=\(fresh.triggers.count) overrides=\(fresh.overrides.count) interests=\(fresh.interestHierarchy?.interests.count ?? 0) modules=\(fresh.moduleSettings)")
                }
            }
        )
        let initial = settingsLoad.initial
        self.workspaceSettings = initial
        self.telemetrySettingsResolved = settingsLoad.telemetryResolved

        // Build a resolved config with the initial settings for managers
        let resolvedConfig = config.resolved(with: initial)
        self.config = resolvedConfig

        let sessionMgr = SessionManager(storage: storage)
        let screenMgr = ScreenManager(settingsProvider: { [weak self] in
            self?.workspaceSettings ?? .empty
        })
        let emitter = Emitter(
            config: resolvedConfig,
            storage: storage,
            telemetryEnabled: { [weak self] in
                self?.isTelemetryEnabled ?? false
            },
            flushIntervalProvider: { [weak self] in
                guard let self else { return resolvedConfig.emitInterval }
                let remoteFlush = self.workspaceSettings.remoteConfig.flushIntervalSec
                return remoteFlush > 0 ? remoteFlush : (self.config?.emitInterval ?? 15.0)
            },
            maxBatchSizeProvider: { [weak self] in
                self?.workspaceSettings.remoteConfig.maxBatchSize ?? 50
            },
            diagnostics: diag
        )
        let conversionMgr = ConversionManager(
            storage: storage,
            sessionManager: sessionMgr,
            screenManager: screenMgr,
            emitter: emitter,
            settingsProvider: { [weak self] in self?.workspaceSettings ?? .empty },
            onEventRegistered: { [weak self] in self?.triggerManager?.reevaluate() },
            telemetryEnabled: { [weak self] in self?.isTelemetryEnabled ?? false }
        )

        let interestMgr = InterestManager(
            storage: storage,
            config: resolvedConfig,
            settingsProvider: { [weak self] in self?.workspaceSettings ?? .empty }
        )
        let searchMgr   = SearchManager()
        let contentMgr  = ContentManager(config: resolvedConfig)
        let abTestMgr   = ABTestManager(storage: storage, config: resolvedConfig)
        let expV2Mgr    = ExperimentV2Manager(
            config: resolvedConfig,
            visitorIdProvider: { [weak storage] in storage?.getOrCreateAnonymousId() },
            sessionIdProvider: { [weak sessionMgr] in sessionMgr?.currentSession?.sessionId },
            eventEmitter: { [weak conversionMgr] event, params in
                conversionMgr?.track(event: event, parameters: params, deduplicate: false)
            }
        )
        let recoMgr     = RecommendationManager(
            config: resolvedConfig,
            visitorIdProvider: { [weak storage] in storage?.getOrCreateAnonymousId() },
            eventEmitter: { [weak conversionMgr] event, params in
                conversionMgr?.track(event: event, parameters: params, deduplicate: false)
            }
        )
        let inAppMgr    = CypienInAppPresenter(
            config: resolvedConfig,
            eventEmitter: { [weak self] event, params in
                self?.track(event: event, parameters: params)
            },
            isEnabledProvider: { [weak self] in
                self?.isModuleEnabled(.inAppGenUi) ?? false
            },
            cooldownSecProvider: { [weak self] in
                self?.workspaceSettings.remoteConfig.inAppCooldownSec ?? 0
            },
            bridgeOverrideJsProvider: { [weak self] in
                self?.workspaceSettings.remoteConfig.webViewBridgeOverrideJs
            },
            diagnostics: diag
        )
        let studioMgr   = CypienStudioPairing(
            config: resolvedConfig,
            presenter: inAppMgr,
            logHandler: { [weak self] message in
                self?.log(message)
            },
            isEnabledProvider: { [weak self] in
                self?.isModuleEnabled(.studioPairing) ?? false
            },
            diagnostics: diag
        )
        let dynContentMgr = DynamicContentManager()
        let triggerMgr    = TriggerManager()

        self.storage = storage
        self.sessionManager = sessionMgr
        self.screenManager = screenMgr
        self.conversionManager = conversionMgr
        self.interestManager = interestMgr
        self.searchManager = searchMgr
        self.contentManager = contentMgr
        self.abTestManager = abTestMgr
        self.experimentV2Manager = expV2Mgr
        self.recommendationManager = recoMgr
        self.inAppPresenter = inAppMgr
        self.studioPairing = studioMgr
        self.dynamicContentManager = dynContentMgr
        self.triggerManager = triggerMgr
        self.emitter = emitter
        let runtime = RuntimeCoordinator(
            screenManager: screenMgr,
            interestManager: interestMgr,
            searchManager: searchMgr,
            contentManager: contentMgr,
            dynamicContentManager: dynContentMgr,
            triggerManager: triggerMgr,
            installSettings: { [weak self] settings in
                guard let self else { return }
                self.workspaceSettings = settings
                self.telemetrySettingsResolved = true
                self.applyTelemetryState()
                self.emitStartupEventsIfReady()
            },
            handleDeepLink: { DeepLinkManager.shared.handle(url: $0, trackScreen: $1) }
        )
        self.runtimeCoordinator = runtime

        sessionMgr.onNewSession = { [weak runtime] in runtime?.sessionDidStart() }
        screenMgr.onScreenTracked = { [weak runtime] screenName, screenType in
            runtime?.screenDidChange(screenName, screenType: screenType)
        }

        runtime.settingsDidInstall(initial, pendingDeepLink: nil)
        telemetrySettingsResolved = settingsLoad.telemetryResolved

        sessionMgr.startSession()

        isInitialized = true
        observeApplicationLifecycle()
        applyTelemetryState()
        emitStartupEventsIfReady()
        NotificationCenter.default.post(name: .cypienDidInitialize, object: self)
        log("✅ SDK initialized — workspaceId=\(config.workspaceId) env=\(Environment.description) emitInterval=\(config.emitInterval)s endpoint=\(config.endpointURL.absoluteString)")

        // ── Background settings refresh ────────────────────────────────────────
        Task.detached(priority: .utility) {
            await settingsLoad.refresh()
        }

        // ── Background interest fetch ──────────────────────────────────────────
        Task.detached(priority: .utility) { [weak interestMgr] in
            await interestMgr?.fetchInterest()
        }

        // ── Background Experiment V2 manifest prefetch ─────────────────────────
        Task.detached(priority: .utility) { [weak self, weak expV2Mgr] in
            guard self?.isModuleEnabled(.experiments) == true else { return }
            _ = await expV2Mgr?.refreshManifest()
        }

        // ── Background GenUI In-App manifest prefetch ──────────────────────────
        Task.detached(priority: .utility) { [weak self, weak inAppMgr] in
            guard self?.isModuleEnabled(.inAppGenUi) == true else { return }
            _ = await inAppMgr?.refreshManifest()
        }
    }

    // MARK: - Screen Tracking

    /// Track a screen view.
    ///
    /// - Parameters:
    ///   - screenName: Screen identifier — route name, ViewController class name, or deep link path.
    ///   - title: Human-readable screen title (optional).
    ///   - params: Additional parameters attached to the `screen_view` event.
    public func trackScreen(
        _ screenName: String,
        title: String? = nil,
        params: [String: Any]? = nil
    ) {
        if isModuleEnabled(.studioPairing) {
            studioPairing?.onScreenTracked(screenName)
        }
        if isModuleEnabled(.inAppGenUi) {
            inAppPresenter?.evaluateForScreen(screenName)
        }
        guard checkTracking() else { return }
        screenManager?.trackScreen(screenName, title: title, params: params)
    }

    /// Track a screen view with an explicit screen path (e.g. `/products/SKU-123`).
    public func trackScreen(
        _ screenName: String,
        path: String,
        title: String? = nil,
        params: [String: Any]? = nil
    ) {
        if isModuleEnabled(.studioPairing) {
            studioPairing?.onScreenTracked(screenName)
        }
        if isModuleEnabled(.inAppGenUi) {
            inAppPresenter?.evaluateForScreen(screenName)
        }
        guard checkTracking() else { return }
        var merged = params ?? [:]
        merged["page_location"] = path
        merged["screen_path"] = path
        screenManager?.trackScreen(screenName, title: title, params: merged)
    }

    // MARK: - Custom Event Tracking

    /// Track a custom or standard analytics event.
    ///
    /// - Parameters:
    ///   - event: Event name (e.g. "generate_lead", "form_submit", "search")
    ///   - parameters: Event-specific parameters.
    public func track(event: String, parameters: [String: Any]? = nil) {
        guard checkTracking() else { return }
        conversionManager?.track(event: event, parameters: parameters)
    }

    // MARK: - E-Commerce

    /// Convenience namespace for e-commerce events.
    public var commerce: CypienCommerceAPI {
        return CypienCommerceAPI(sdk: self)
    }

    // MARK: - Form Tracking

    /// Notify SDK that a form was started (first field interaction).
    public func trackFormStart(formId: String, formName: String? = nil) {
        guard checkTracking() else { return }
        conversionManager?.trackFormStart(formId: formId, formName: formName)
    }

    /// Notify SDK that a form was submitted.
    public func trackFormSubmit(formId: String, formName: String? = nil, fields: [String: String]? = nil) {
        guard checkTracking() else { return }
        conversionManager?.trackFormSubmit(formId: formId, formName: formName, fields: fields)
    }

    // MARK: - User Management

    /// Associate a known user ID with all subsequent events.
    public func setUserId(_ userId: String) {
        guard checkInitialized() else { return }
        storage?.setUserId(userId)
        log("userId set: \(userId)")
    }

    /// Set user properties sent with every event payload.
    public func setUserProperties(_ properties: [String: Any]) {
        guard checkInitialized() else { return }
        storage?.setUserProperties(properties)
    }

    /// Clear user identity (e.g. on logout). New anonymous ID is generated.
    public func resetUser() {
        guard checkInitialized() else { return }
        storage?.resetUser()
        sessionManager?.forceNewSession()
        log("User reset — new anonymous ID generated.")
    }

    // MARK: - Search

    /// Track a search event.
    public func trackSearch(_ query: String, params: [String: Any]? = nil) {
        guard checkTracking() else { return }
        var merged: [String: Any] = ["search_term": query]
        params?.forEach { merged[$0.key] = $0.value }
        conversionManager?.track(event: "search", parameters: merged)
        // Also record in SearchManager for payload inclusion
        let screenType = screenManager?.currentScreen?.screenType.rawValue ?? "SEARCH"
        searchManager?.track(query: query, screenType: screenType)
    }

    // MARK: - Session

    /// Force-start a new session (e.g. after login).
    public func startNewSession() {
        guard checkInitialized() else { return }
        sessionManager?.forceNewSession()
    }

    /// Returns the current session ID or nil if not initialized.
    public var currentSessionId: String? {
        sessionManager?.currentSession?.sessionId
    }

    /// Returns the current user ID (identified).
    public var currentUserId: String? {
        storage?.getUserId()
    }

    /// Returns the stable anonymous installation ID, if initialized.
    public var anonymousId: String? {
        storage?.getOrCreateAnonymousId()
    }

    /// Whether explicit tracking consent has been granted by the user.
    public var trackingConsentGranted: Bool {
        locationController.trackingConsentGranted
    }

    /// Returns the current effective interest (override if active, otherwise backend interest).
    public var currentInterest: String? {
        interestManager?.effectiveInterest
    }

    /// Returns sub-interests computed from the interest hierarchy.
    public var currentSubInterests: [String] {
        interestManager?.subInterests ?? []
    }

    // MARK: - Interest Detection

    /// Detect user interest based on predefined rules in workspace settings.
    ///
    /// Evaluates `interestDetectRules` from remote config against the given parameters.
    /// If a matching rule is found, sets the interest (with 30-day override) and returns the name.
    ///
    /// - Parameters:
    ///   - source: Traffic source (e.g. "facebook", "google", "email")
    ///   - userType: User classification (e.g. "logined_user", "anonymous")
    ///   - trigger: Triggering event (e.g. "first_visit", "deep_link")
    /// - Returns: The matched interest name (e.g. "Pet Lovers"), or nil if no rule matches.
    @discardableResult
    public func interestDetect(source: String, userType: String, trigger: String) -> String? {
        guard checkInitialized() else { return nil }
        return interestManager?.detectInterest(source: source, userType: userType, trigger: trigger)
    }

    /// Register a callback to be notified when the user's interest changes.
    public func onInterestUpdated(_ callback: @escaping (String?) -> Void) {
        interestManager?.onInterestUpdated(callback)
    }

    // MARK: - Content Delivery

    /// Content delivery API — tag-based content slot system.
    /// Access via `Cypien.shared.content`.
    public var content: CypienContentAPI {
        return CypienContentAPI(sdk: self)
    }

    // MARK: - A/B Testing

    /// A/B test API.
    /// Access via `Cypien.shared.abTest`.
    public var abTest: CypienABTestAPI {
        return CypienABTestAPI(sdk: self)
    }

    /// Experiment V2 API (`MURMUR3_32_BPS_V1` deterministic bucketing + manifest + QA preview).
    /// Access via `Cypien.shared.experiments`.
    public var experiments: CypienExperimentsAPI {
        return CypienExperimentsAPI(sdk: self)
    }

    /// JSON Recommendations API (`GET /sdk/v1/recommendations/:slotKey` + local `RECENTLY_VIEWED`).
    /// Access via `Cypien.shared.recommendations`.
    public var recommendations: CypienRecommendationsAPI {
        return CypienRecommendationsAPI(sdk: self)
    }

    /// GenUI In-App Messaging API (`popup`, `bottomSheet`, `banner`, `toast`, `inlineSlot`).
    /// Access via `Cypien.shared.inApp`.
    public var inApp: CypienInAppAPI {
        return CypienInAppAPI(sdk: self)
    }

    /// Zero-Upload Studio Pair & Snap API (`cypien-studio?session=<token>`).
    /// Access via `Cypien.shared.studio`.
    public var studio: CypienStudioAPI {
        return CypienStudioAPI(sdk: self)
    }

    // MARK: - Dynamic Content

    /// Dynamic content API — condition-based show/hide/replace.
    /// Access via `Cypien.shared.dynamicContent`.
    public var dynamicContent: CypienDynamicContentAPI {
        return CypienDynamicContentAPI(sdk: self)
    }

    /// Published recommendation listings for the current screen/audience.
    public var dynamicListing: CypienDynamicListingAPI {
        return CypienDynamicListingAPI(sdk: self)
    }

    /// Trigger API — condition-based popup, banner, toast, bottomSheet, ghostDiv.
    /// Access via `Cypien.shared.triggers`.
    public var triggers: CypienTriggerAPI {
        return CypienTriggerAPI(sdk: self)
    }

    // MARK: - Lifecycle hooks (call from AppDelegate / SceneDelegate)

    private func observeApplicationLifecycle() {
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in self?.applicationDidBecomeActive() },
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in self?.applicationDidEnterBackground() },
        ]
    }

    /// Call when app enters foreground.
    public func applicationDidBecomeActive() {
        guard isInitialized else { return }
        locationController.reconcile()
        if config?.requireLocationPermissionForTracking == true { applyTelemetryState() }
        guard sessionManager?.applicationDidBecomeActive() == true else { return }
        conversionManager?.track(event: "app_foreground")
        if isTelemetryEnabled { emitter?.startPeriodicEmit() }
        reconcileGeofences()
        captureForegroundLocation()
    }

    /// Call when app enters background — flushes the emit buffer.
    public func applicationDidEnterBackground() {
        guard isInitialized else { return }
        guard sessionManager?.applicationDidEnterBackground() == true else { return }
        conversionManager?.track(event: "app_background")
        if isTelemetryEnabled { emitter?.flushBackground() }
    }

    /// Call on app termination — final flush.
    public func applicationWillTerminate() {
        guard isInitialized else { return }
        emitter?.flushImmediate()
    }

    // MARK: - GDPR / Privacy

    private static let optOutKey = "cypien_opted_out"
    private var optOutDefaults: UserDefaults? { UserDefaults(suiteName: "io.cypien.sdk") }

    /// Whether the user has opted out of all tracking.
    public var isOptedOut: Bool {
        optOutDefaults?.bool(forKey: Cypien.optOutKey) ?? false
    }

    /// Whether remote telemetry collection and delivery are enabled.
    public var isTelemetryEnabled: Bool {
        let sampleIdentifier = storage?.getOrCreateAnonymousId() ?? sessionManager?.currentSession?.sessionId ?? ""
        let remoteTrackingAllowed = workspaceSettings.mobileSettings.telemetryEnabled
            && isModuleEnabled(.tracking)
            && remoteConfig.shouldSample(identifier: sampleIdentifier)
        return CypienTelemetryPolicy.allows(
            initialized: isInitialized,
            settingsResolved: telemetrySettingsResolved,
            optedOut: isOptedOut,
            remoteEnabled: remoteTrackingAllowed,
            trackingConsentGranted: locationController.trackingConsentGranted,
            locationPermissionGranted: CypienLocationAuthorization.isGranted,
            requireLocationPermissionForTracking: config?.requireLocationPermissionForTracking == true
        )
    }

    /// Stop all tracking and data collection immediately.
    /// Persists across app restarts — call `optIn()` to resume.
    public func optOut() {
        locationController.setTrackingConsent(false)
        locationController.setLocationConsent(false)
        optOutDefaults?.set(true, forKey: Cypien.optOutKey)
        applyTelemetryState()
        log("User opted out — tracking stopped.")
    }

    /// Resume tracking after a previous `optOut()` call.
    public func optIn() {
        optOutDefaults?.set(false, forKey: Cypien.optOutKey)
        guard isInitialized else { return }
        applyTelemetryState()
        log("User opted in — tracking resumed.")
    }

    /// Delete all locally stored user data (GDPR Article 17 — right to erasure).
    /// Also calls `optOut()` to halt further collection.
    public func deleteUserData() {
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
        ErrorTracker.shared.clearPendingCrash()
        TouchTracker.shared.clearAll()
        ScrollTracker.shared.clearAll()
        FormTracker.shared.resetForNewSession()
        searchManager?.reset()
        screenManager?.reset()
        log("User data deleted (GDPR Art. 17).")
    }

    // MARK: - Debug API

    /// Debug/test API — exposes internal SDK state for test apps.
    /// Access via `Cypien.shared.debug`.
    public var debug: CypienDebugAPI {
        CypienDebugAPI(sdk: self)
    }

    // MARK: - Deep Link Handling

    /// Call this from your App's `onOpenURL` or `application(_:open:options:)`.
    /// SDK parses UTM parameters and applies workspace override rules (segment/interest lock).
    /// If workspace settings are not yet available, the URL will be re-evaluated once they load.
    public func handleDeepLink(_ url: URL) {
        guard checkInitialized() else { return }
        if workspaceSettings.overrides.isEmpty {
            // Overrides not yet loaded — store URL and process after settings fetch completes
            pendingDeepLinkURL = url
            log("📎 Deep link stored pending workspace overrides: \(url.absoluteString)")
        }
        // Always apply Experiment V2 QA preview override (`cypien_ab_test_arm`) when experiments enabled
        if isModuleEnabled(.experiments) {
            experimentV2Manager?.applyDeepLinkOverride(url: url)
        }
        // Handle Zero-Upload Studio pairing (`cypien-studio?session=<token>`) when studioPairing enabled
        if isModuleEnabled(.studioPairing) {
            studioPairing?.handleDeepLink(url)
        }
        // Always call handle immediately so UTM params are stored even without overrides
        DeepLinkManager.shared.handle(url: url)
    }

    // MARK: - Private helpers

    internal func applyTelemetryState() {
        guard isInitialized else { return }
        locationController.reconcile()
        let active = isTelemetryEnabled
        let trackers = workspaceSettings.sdkSettings.enabledTrackers
        if active && trackers.touch { TouchTracker.shared.start() } else { TouchTracker.shared.stop() }
        if active && trackers.scroll { ScrollTracker.shared.start() } else { ScrollTracker.shared.stop() }
        if active && trackers.form { FormTracker.shared.start() } else { FormTracker.shared.stop() }
        if active && trackers.error { ErrorTracker.shared.start() } else { ErrorTracker.shared.stop() }

        let networkActive = active && config?.autoInterceptNetwork == true &&
            (workspaceSettings.mobileSettings.revision == 0 || trackers.network)
        if networkActive { NetworkInterceptor.register() } else { NetworkInterceptor.unregister() }
        if active { emitter?.startPeriodicEmit() } else { emitter?.stopPeriodicEmit() }
        if active { triggerManager?.start() } else { triggerManager?.stop() }
        if !isModuleEnabled(.studioPairing) && studioPairing?.isPaired == true {
            studioPairing?.unpair()
        }
        if !isModuleEnabled(.inAppGenUi) {
            inAppPresenter?.dismiss(emitCloseEvent: false)
        }
        reconcileGeofences()
    }

    internal func emitStartupEventsIfReady() {
        guard isInitialized, isTelemetryEnabled, !startupEventsSent else { return }
        conversionManager?.flushPendingSessionStart()
        if workspaceSettings.mobileSettings.isAutomaticEventEnabled("app_first_open"),
           storage?.markAppFirstOpenIfNeeded() == true {
            conversionManager?.track(event: "app_first_open")
        }
        conversionManager?.track(event: "sdk_initialized")
        startupEventsSent = true
        applicationDidBecomeActive()
    }

    @discardableResult
    private func checkTracking() -> Bool {
        guard isInitialized else {
            log("WARNING: SDK not initialized. Call Cypien.shared.initialize(config:) first.")
            return false
        }
        return isTelemetryEnabled
    }

    @discardableResult
    private func checkInitialized() -> Bool {
        if !isInitialized {
            log("WARNING: SDK not initialized. Call Cypien.shared.initialize(config:) first.")
            return false
        }
        return true
    }

    private func captureForegroundLocation() {
        locationController.captureForegroundSnapshot()
    }

    internal func reconcileGeofences(near location: CypienLocationSnapshot? = nil) {
        geofenceManager.reconcile(
            zones: workspaceSettings.geoZones,
            near: location ?? locationController.currentSnapshot(),
            enabled: isTelemetryEnabled && locationController.canUseLocation
        )
    }

    internal func log(_ message: String) {
        let full = "[CypienSDK] \(message)"
        if isRemoteDebugEnabled {
            print(full)
        }
        logObserver?(full)
    }
}

// MARK: - Content API

/// Convenience wrapper for content delivery.
/// Access via `Cypien.shared.content`.
public struct CypienContentAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Register a callback for when content is ready for a specific tag.
    public func onContentReady(tag: String, callback: @escaping (CypienContentResult) -> Void) {
        sdk?.contentManager?.onContentReady(tag: tag, callback: callback)
    }

    /// Fetch a personalized description for a product.
    ///
    /// - Parameters:
    ///   - sku: Product SKU identifier
    ///   - tag: Content slot tag for callback delivery
    ///   - category: Product category (optional)
    ///   - lang: Language code (optional)
    public func fetchDescription(sku: String, tag: String, category: String? = nil, lang: String? = nil) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchDescription(sku: sku, tag: tag, category: category, lang: lang)
        }
    }

    /// Fetch a personalized product image for a product.
    ///
    /// - Parameters:
    ///   - sku: Product SKU identifier
    ///   - tag: Content slot tag for callback delivery
    ///   - category: Product category (optional)
    ///   - lang: Language code (optional)
    public func fetchProductImage(sku: String, tag: String, category: String? = nil, lang: String? = nil) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchProductImage(sku: sku, tag: tag, category: category, lang: lang)
        }
    }

    /// Fetch a dynamic image for a content slot.
    ///
    /// - Parameters:
    ///   - tag: Content slot tag (e.g. "product_main_image", "product_thumbnail")
    ///   - lang: Language code (optional)
    public func fetchImage(tag: String, lang: String? = nil) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchImage(tag: tag, lang: lang)
        }
    }

    /// Register + fetch personalized description in one call.
    /// Shorthand for `onContentReady` + `fetchDescription`.
    ///
    /// ```swift
    /// Cypien.shared.content.bindDescription(sku: product.sku, tag: "product_description") { result in
    ///     if case .description(let text) = result { self.desc = text }
    /// }
    /// ```
    public func bindDescription(
        sku: String,
        tag: String = "product_description",
        category: String? = nil,
        lang: String? = nil,
        callback: @escaping (CypienContentResult) -> Void
    ) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchDescription(
                sku: sku, tag: tag, category: category, lang: lang,
                completion: { result in DispatchQueue.main.async { callback(result) } }
            )
        }
    }

    /// Register + fetch personalized product image in one call.
    /// Shorthand for `onContentReady` + `fetchProductImage`.
    ///
    /// ```swift
    /// Cypien.shared.content.bindProductImage(sku: product.sku, tag: "product_image") { result in
    ///     if case .image(let url, _) = result { self.imageUrl = url }
    /// }
    /// ```
    public func bindProductImage(
        sku: String,
        tag: String = "product_image",
        category: String? = nil,
        lang: String? = nil,
        callback: @escaping (CypienContentResult) -> Void
    ) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchProductImage(
                sku: sku, tag: tag, category: category, lang: lang,
                completion: { result in DispatchQueue.main.async { callback(result) } }
            )
        }
    }

    /// Register + fetch a dynamic image in one call.
    /// Shorthand for `onContentReady` + `fetchImage`.
    ///
    /// ```swift
    /// Cypien.shared.content.bindImage(tag: "home_banner") { result in
    ///     if case .image(let url, _) = result { self.bannerUrl = url }
    /// }
    /// ```
    public func bindImage(
        tag: String,
        lang: String? = nil,
        callback: @escaping (CypienContentResult) -> Void
    ) {
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchImage(
                tag: tag, lang: lang,
                completion: { result in DispatchQueue.main.async { callback(result) } }
            )
        }
    }
}

// MARK: - A/B Test API

/// Convenience wrapper for A/B testing.
/// Access via `Cypien.shared.abTest`.
public struct CypienABTestAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Check if user is in variant group for a specific test.
    /// Returns true (variant), false (control), or nil (not evaluated/expired).
    public func isInVariant(_ testUid: String) -> Bool? {
        sdk?.abTestManager?.isInVariant(testUid)
    }

    /// Get variant assignment string: "variant", "control", or nil.
    public func getVariant(_ testUid: String) -> String? {
        sdk?.abTestManager?.getVariant(testUid)
    }

    /// Manually track an A/B test exposure event.
    public func trackExposure(_ testUid: String, screen: String, sku: String? = nil) {
        sdk?.abTestManager?.trackExposure(testUid, screen: screen, sku: sku)
    }

    /// Evaluate A/B tests for a screen.
    public func evaluate(screenName: String, sku: String? = nil) {
        sdk?.abTestManager?.evaluate(screenName: screenName, sku: sku)
    }
}

// MARK: - Dynamic Content API

/// Convenience wrapper for dynamic content.
/// Access via `Cypien.shared.dynamicContent`.
public struct CypienDynamicContentAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Register a callback for dynamic content actions (show/hide/replace).
    public func onAction(_ callback: @escaping (CypienDynamicAction) -> Void) {
        sdk?.dynamicContentManager?.onAction(callback)
    }

    /// Manually evaluate dynamic content rules for a screen.
    public func evaluate(forScreen screenName: String) {
        sdk?.dynamicContentManager?.evaluate(forScreen: screenName)
    }
}

// MARK: - Dynamic Listing API

public struct CypienDynamicListingAPI {
    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Receive an eligible listing. Render its HTML in a WebView or native component.
    public func onListing(_ callback: @escaping (CypienDynamicListing) -> Void) {
        sdk?.dynamicContentManager?.onListing(callback)
    }

    public func evaluate(forScreen screenName: String) {
        sdk?.dynamicContentManager?.evaluateListings(forScreen: screenName)
    }
}

// MARK: - Commerce API

/// Convenience wrapper for e-commerce events.
/// Access via `Cypien.shared.commerce`.
public struct CypienCommerceAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) {
        self.sdk = sdk
    }

    // MARK: view_item

    public func viewItem(
        item: CypienItem,
        currency: String = "USD",
        value: Double? = nil,
        extraParams: [String: Any]? = nil
    ) {
        sdk?.recommendationManager?.recordViewedProduct(sku: item.itemId)
        sdk?.conversionManager?.trackViewItem(item: item, currency: currency, value: value, extraParams: extraParams)
    }

    // MARK: view_item_list

    public func viewItemList(
        items: [CypienItem],
        listName: String? = nil,
        listId: String? = nil
    ) {
        sdk?.conversionManager?.trackViewItemList(items: items, listName: listName, listId: listId)
    }

    // MARK: select_item

    public func selectItem(item: CypienItem, listName: String? = nil) {
        sdk?.conversionManager?.trackSelectItem(item: item, listName: listName)
    }

    // MARK: add_to_cart

    public func addToCart(
        item: CypienItem,
        currency: String = "USD",
        value: Double? = nil
    ) {
        sdk?.conversionManager?.trackAddToCart(item: item, currency: currency, value: value)
    }

    // MARK: remove_from_cart

    public func removeFromCart(
        item: CypienItem,
        currency: String = "USD",
        value: Double? = nil
    ) {
        sdk?.conversionManager?.trackRemoveFromCart(item: item, currency: currency, value: value)
    }

    // MARK: view_cart

    public func viewCart(
        items: [CypienItem],
        currency: String = "USD",
        value: Double? = nil
    ) {
        sdk?.conversionManager?.trackViewCart(items: items, currency: currency, value: value)
    }

    // MARK: begin_checkout

    public func beginCheckout(
        items: [CypienItem],
        currency: String = "USD",
        value: Double? = nil,
        coupon: String? = nil
    ) {
        sdk?.conversionManager?.trackBeginCheckout(items: items, currency: currency, value: value, coupon: coupon)
    }

    // MARK: purchase

    public func purchase(
        transactionId: String,
        items: [CypienItem],
        currency: String = "USD",
        value: Double,
        tax: Double? = nil,
        shipping: Double? = nil,
        coupon: String? = nil,
        paymentMethod: String? = nil
    ) {
        sdk?.conversionManager?.trackPurchase(
            transactionId: transactionId,
            items: items,
            currency: currency,
            value: value,
            tax: tax,
            shipping: shipping,
            coupon: coupon,
            paymentMethod: paymentMethod
        )
    }

    // MARK: add_payment_info

    public func addPaymentInfo(
        items: [CypienItem],
        currency: String = "USD",
        value: Double? = nil,
        paymentType: String? = nil
    ) {
        sdk?.conversionManager?.trackAddPaymentInfo(items: items, currency: currency, value: value, paymentType: paymentType)
    }

    // MARK: add_shipping_info

    public func addShippingInfo(
        items: [CypienItem],
        currency: String = "USD",
        value: Double? = nil,
        shippingTier: String? = nil
    ) {
        sdk?.conversionManager?.trackAddShippingInfo(items: items, currency: currency, value: value, shippingTier: shippingTier)
    }
}

// MARK: - Trigger API

/// Convenience wrapper for trigger events.
/// Access via `Cypien.shared.triggers`.
public struct CypienTriggerAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Register a callback for trigger events (popup, banner, toast, bottomSheet, ghostDiv).
    public func onTrigger(_ callback: @escaping (CypienTriggerEvent) -> Void) {
        sdk?.triggerManager?.onTrigger(callback)
    }

    /// Manually evaluate triggers for a screen.
    public func evaluate(forScreen screenName: String) {
        sdk?.triggerManager?.evaluate(forScreen: screenName)
    }

    /// Register a global trigger callback. SDK evaluates triggers automatically on every trackScreen.
    ///
    /// Recommended one-line trigger setup — place in AppDelegate or root view:
    /// ```swift
    /// Cypien.shared.triggers.bind { trigger in
    ///     switch trigger.type {
    ///     case "popup":       MyPopup.show(trigger.content)
    ///     case "banner":      MyBanner.show(trigger.content)
    ///     case "bottomSheet": MySheet.show(trigger.content)
    ///     default: break
    ///     }
    /// }
    /// ```
    @discardableResult
    public func bind(callback: @escaping (CypienTriggerEvent) -> Void) -> Bool {
        guard let triggerManager = sdk?.triggerManager else { return false }
        triggerManager.onTrigger { event in
            DispatchQueue.main.async { callback(event) }
        }
        return true
    }
}

extension Notification.Name {
    static let cypienDidInitialize = Notification.Name("io.cypien.sdk.didInitialize")
}

// MARK: - Debug API

/// Debug/test API — exposes internal SDK state for test & debug apps.
/// Access via `Cypien.shared.debug`.
public struct CypienDebugAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Fetch interest from backend (async).
    public func fetchInterest() async -> String? {
        await sdk?.interestManager?.fetchInterest()
    }

    /// Set an interest override for testing.
    public func setInterestOverride(interest: String, durationDays: Int) {
        sdk?.interestManager?.setOverride(interest: interest, durationDays: durationDays)
    }

    /// Clear interest override.
    public func clearInterestOverride() {
        sdk?.interestManager?.clearOverride()
    }

    /// Current dominant segment name (e.g. "QUICK_SCANNER", "SIMPLE_VISITOR", "DETAIL_ORIENTED").
    public var currentSegment: String? {
        ProcessorManager.shared.latestSegment?.dominantSegment.rawValue
    }

    /// Current A/B test variant assignments ([{experiment_id, variant_id}]).
    public var variantAssignments: [[String: String]] {
        sdk?.abTestManager?.variantAssignments ?? []
    }

    /// Force flush the event buffer immediately.
    public func forceEmit() {
        sdk?.emitter?.flushBuffer()
    }

    /// Show a trigger through the SDK renderer while debug mode is enabled.
    public func showTrigger(type: String, content: CypienTriggerContent) {
        guard let sdk, sdk.config?.debugMode == true,
              ["popup", "banner", "toast", "bottomSheet"].contains(type) else { return }
        sdk.triggerManager?.showDebugTrigger(type: type, content: content)
    }
}


// MARK: - Experiment V2 API

/// Convenience wrapper for Experiment V2 (`MURMUR3_32_BPS_V1` bucketing + manifest + QA preview).
/// Access via `Cypien.shared.experiments`.
public struct CypienExperimentsAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Fetches (or uses cached) Experiment V2 manifest and resolves the deterministic arm for `experimentKey`.
    /// Emits `cypien_experiment_assigned` once per session for non-preview assignments.
    public func getArm(experimentKey: String) async -> ExperimentV2ArmAssignment? {
        guard sdk?.isModuleEnabled(.experiments) == true else { return nil }
        return await sdk?.experimentV2Manager?.getArm(experimentKey: experimentKey)
    }

    /// Synchronously resolves the arm from the cached manifest without network I/O.
    public func cachedArm(experimentKey: String) -> ExperimentV2ArmAssignment? {
        guard sdk?.isModuleEnabled(.experiments) == true else { return nil }
        return sdk?.experimentV2Manager?.cachedArm(experimentKey: experimentKey)
    }

    /// Refreshes the Experiment V2 manifest from the backend.
    @discardableResult
    public func refreshManifest(force: Bool = true) async -> ExperimentV2Manifest? {
        guard sdk?.isModuleEnabled(.experiments) == true else { return nil }
        return await sdk?.experimentV2Manager?.refreshManifest(force: force)
    }

    /// Returns all currently assigned arms from the cached manifest (read-only, for debug/inspection).
    public func allAssignedArms() -> [ExperimentV2ArmAssignment] {
        guard sdk?.isModuleEnabled(.experiments) == true else { return [] }
        return sdk?.experimentV2Manager?.allAssignedArms() ?? []
    }

    /// Tracks a canonical `cypien_experiment_exposed` event, deduplicated per session.
    public func trackExposure(
        experimentKey: String,
        surface: String = "mobile_app",
        placementKey: String? = nil,
        bindingUid: String? = nil,
        moduleType: String? = nil
    ) {
        guard sdk?.isModuleEnabled(.experiments) == true else { return }
        sdk?.experimentV2Manager?.trackExposure(
            experimentKey: experimentKey,
            surface: surface,
            placementKey: placementKey,
            bindingUid: bindingUid,
            moduleType: moduleType
        )
    }

    /// Tracks a canonical `cypien_experiment_exposed` event for a resolved assignment, deduplicated per session.
    public func trackExposure(
        assignment: ExperimentV2ArmAssignment,
        surface: String = "mobile_app",
        placementKey: String? = nil,
        bindingUid: String? = nil,
        moduleType: String? = nil
    ) {
        guard sdk?.isModuleEnabled(.experiments) == true else { return }
        sdk?.experimentV2Manager?.trackExposure(
            assignment: assignment,
            surface: surface,
            placementKey: placementKey,
            bindingUid: bindingUid,
            moduleType: moduleType
        )
    }

    /// Active global QA preview override (`"control"`, `"variant"`, or arm key), if any.
    public var activePreviewOverride: String? {
        sdk?.experimentV2Manager?.activePreviewOverride
    }

    /// Manually sets a QA preview override (`"control"`, `"variant"`, arm key, or `nil`/`"off"` to clear).
    public func setPreviewOverride(_ armOverride: String?) {
        sdk?.experimentV2Manager?.setPreviewOverride(armOverride)
    }

    /// Clears all QA preview overrides.
    public func clearPreviewOverride() {
        sdk?.experimentV2Manager?.clearPreviewOverride()
    }
}

// MARK: - Recommendations API

/// Convenience wrapper for native JSON Recommendations and local `RECENTLY_VIEWED` tracking.
/// Access via `Cypien.shared.recommendations`.
public struct CypienRecommendationsAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Fetches JSON recommendation cards from `GET /sdk/v1/recommendations/{slotKey}`.
    public func fetch(
        slotKey: String,
        sku: String? = nil,
        limit: Int? = nil
    ) async -> CypienRecommendationResult {
        guard sdk?.isModuleEnabled(.recommendations) == true,
              let manager = sdk?.recommendationManager else {
            return CypienRecommendationResult(slotKey: slotKey)
        }
        return await manager.fetch(slotKey: slotKey, sku: sku, limit: limit)
    }

    /// Records a viewed product SKU into the local `RECENTLY_VIEWED` store (max 50, 30-day TTL).
    public func recordViewedProduct(sku: String) {
        guard sdk?.isModuleEnabled(.recommendations) == true else { return }
        sdk?.recommendationManager?.recordViewedProduct(sku: sku)
    }

    /// Returns active locally tracked recently viewed SKUs, newest first.
    public func getRecentlyViewedSkus(limit: Int = RecommendationManager.maxRecentlyViewedCount) -> [String] {
        guard sdk?.isModuleEnabled(.recommendations) == true else { return [] }
        return sdk?.recommendationManager?.getRecentlyViewedSkus(limit: limit) ?? []
    }

    /// Hydrates locally tracked recently viewed SKUs via `GET /script/products/v1/cards`.
    public func fetchRecentlyViewed(limit: Int = 10) async -> [CypienProductCard] {
        guard sdk?.isModuleEnabled(.recommendations) == true else { return [] }
        return await sdk?.recommendationManager?.fetchRecentlyViewed(limit: limit) ?? []
    }

    /// Emits `cypien_recommendation_impression`.
    public func trackImpression(
        slotKey: String,
        cards: [CypienProductCard],
        strategy: String? = nil,
        listingUid: String? = nil
    ) {
        guard sdk?.isModuleEnabled(.recommendations) == true else { return }
        sdk?.recommendationManager?.trackImpression(
            slotKey: slotKey,
            cards: cards,
            strategy: strategy,
            listingUid: listingUid
        )
    }

    /// Emits `cypien_recommendation_click`.
    public func trackClick(
        slotKey: String,
        card: CypienProductCard,
        rank: Int? = nil,
        strategy: String? = nil,
        listingUid: String? = nil
    ) {
        guard sdk?.isModuleEnabled(.recommendations) == true else { return }
        sdk?.recommendationManager?.trackClick(
            slotKey: slotKey,
            card: card,
            rank: rank,
            strategy: strategy,
            listingUid: listingUid
        )
    }
}

// MARK: - GenUI In-App API

/// Convenience wrapper for GenUI In-App presentation and manifest management.
/// Access via `Cypien.shared.inApp`.
public struct CypienInAppAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Fetches `GET /sdk/v1/in-app/manifest` and updates cached messages.
    @discardableResult
    public func refreshManifest() async -> [CypienInAppMessage] {
        guard sdk?.isModuleEnabled(.inAppGenUi) == true else { return [] }
        return await sdk?.inAppPresenter?.refreshManifest() ?? []
    }

    /// Returns currently cached manifest messages.
    public func cachedMessages() -> [CypienInAppMessage] {
        guard sdk?.isModuleEnabled(.inAppGenUi) == true else { return [] }
        return sdk?.inAppPresenter?.cachedMessagesSnapshot() ?? []
    }

    /// Presents a `CypienInAppMessage` using its configured presentation mode.
    public func present(_ message: CypienInAppMessage, ignoreFrequencyCap: Bool = false) {
        guard sdk?.isModuleEnabled(.inAppGenUi) == true else { return }
        sdk?.inAppPresenter?.present(message, ignoreFrequencyCap: ignoreFrequencyCap)
    }

    /// Convenience helper to present an HTML preview immediately (bypassing frequency caps).
    public func showPreview(
        html: String,
        presentation: CypienInAppPresentation = .popup,
        layerUid: String = "studio_preview",
        name: String = "Studio Preview"
    ) {
        guard sdk?.isModuleEnabled(.inAppGenUi) == true else { return }
        sdk?.inAppPresenter?.presentPreview(
            html: html,
            presentation: presentation,
            layerUid: layerUid,
            name: name
        )
    }

    /// Dismisses any currently visible in-app overlay.
    public func dismiss() {
        sdk?.inAppPresenter?.dismiss(emitCloseEvent: false)
    }
}

// MARK: - Zero-Upload Studio Pair & Snap API

/// Convenience wrapper for Zero-Upload Studio pairing and live screen snapshots.
/// Access via `Cypien.shared.studio`.
public struct CypienStudioAPI {

    internal weak var sdk: Cypien?

    internal init(sdk: Cypien) { self.sdk = sdk }

    /// Whether the SDK is currently paired with a Studio session.
    public var isPaired: Bool {
        sdk?.studioPairing?.isPaired ?? false
    }

    /// Active Studio session token, if paired.
    public var sessionToken: String? {
        sdk?.studioPairing?.sessionToken
    }

    /// Pairs the SDK with a Studio session token and starts 2.5s preview polling.
    public func pair(sessionToken: String) {
        guard sdk?.isModuleEnabled(.studioPairing) == true else { return }
        sdk?.studioPairing?.pair(sessionToken: sessionToken)
    }

    /// Unpairs the active Studio session and stops polling.
    public func unpair() {
        sdk?.studioPairing?.unpair()
    }

    /// Captures a privacy-safe JPEG snapshot of the current key window and POSTs to `/sdk/v1/studio/snap`.
    public func snapCurrentScreen(screenName: String? = nil) {
        guard sdk?.isModuleEnabled(.studioPairing) == true else { return }
        sdk?.studioPairing?.snapCurrentScreen(screenName: screenName)
    }
}
