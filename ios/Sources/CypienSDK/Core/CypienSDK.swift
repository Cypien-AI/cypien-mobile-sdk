import Foundation
import UIKit
import CoreLocation

/// Effective OS-provided location precision. The SDK never upgrades this value.
public enum CypienLocationPrecision: String {
    case fine
    case coarse
    case unavailable
}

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
    internal var dynamicContentManager: DynamicContentManager?
    internal var triggerManager: TriggerManager?
    internal var runtimeCoordinator: RuntimeCoordinator?
    internal var emitter: Emitter?
    internal var storage: StorageProvider?

    /// Resolved workspace settings — starts as provided value or cached, then
    /// refreshed from remote in the background (stale-while-revalidate).
    public internal(set) var workspaceSettings: CypienWorkspaceSettings = .empty
    private var telemetrySettingsResolved = false
    private var startupEventsSent = false
    private var trackingConsentGranted = false
    private var locationConsentGranted = false
    private var locationProvider: CypienLocationProvider?

    /// Deep link URL stored when it arrives before workspace settings are fetched.
    /// Re-evaluated once overrides are available.
    private var pendingDeepLinkURL: URL?
    private var lifecycleObservers: [NSObjectProtocol] = []

    // MARK: - Initialize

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

        // ── Resolve workspace settings (stale-while-revalidate) ───────────────
        let fetcher = WorkspaceSettingsFetcher(
            workspaceId: config.workspaceId,
            endpointURL: config.endpointURL,
            workspaceBaseURL: config.workspaceBaseURL,
            apiKey: config.apiKey,
            debugMode: config.debugMode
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

        let storage = StorageProvider()
        let sessionMgr = SessionManager(storage: storage)
        let screenMgr = ScreenManager(settingsProvider: { [weak self] in
            self?.workspaceSettings ?? .empty
        })
        let emitter = Emitter(
            config: resolvedConfig,
            storage: storage,
            telemetryEnabled: { [weak self] in
                self?.isTelemetryEnabled ?? false
            }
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
        self.dynamicContentManager = dynContentMgr
        self.triggerManager = triggerMgr
        self.emitter = emitter
        self.locationProvider = CypienLocationProvider()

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
        guard checkTracking() else { return }
        screenManager?.trackScreen(screenName, title: title, params: params)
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

    /// Returns the current user ID (anonymous or identified).
    public var currentUserId: String? {
        storage?.getUserId()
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
        guard sessionManager?.applicationDidBecomeActive() == true else { return }
        conversionManager?.track(event: "app_foreground")
        if isTelemetryEnabled { emitter?.startPeriodicEmit() }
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
        isInitialized && telemetrySettingsResolved && !isOptedOut &&
            workspaceSettings.mobileSettings.telemetryEnabled
    }

    /// Whether location work may be performed by host integrations.
    public var isLocationEnabled: Bool { workspaceSettings.mobileSettings.locationEnabled }

    /// Whether a location provider may run. The SDK never requests permission.
    /// Host consent and OS authorization must both be granted.
    public var canUseLocation: Bool {
        isInitialized && isTelemetryEnabled && isLocationEnabled &&
            trackingConsentGranted && locationConsentGranted &&
            Self.hasLocationAuthorization
    }

    /// Effective OS location precision, respecting the user's reduced-accuracy choice.
    public var locationPrecision: CypienLocationPrecision {
        Self.locationPrecision
    }

    /// Most recent valid foreground snapshot. It is available only while the
    /// location consent and OS authorization gates remain active.
    public var locationSnapshot: CypienLocationSnapshot? {
        guard canUseLocation else { return nil }
        return locationProvider?.currentSnapshot(
            maxAge: Self.locationCacheTTL,
            maxAccuracyMeters: Self.maxLocationAccuracyMeters
        )
    }

    /// Pass the host application's tracking consent to the SDK.
    public func setTrackingConsent(_ granted: Bool) {
        trackingConsentGranted = granted
    }

    /// Pass the host application's location consent to the SDK.
    public func setLocationConsent(_ granted: Bool) {
        locationConsentGranted = granted
    }

    /// Stop all tracking and data collection immediately.
    /// Persists across app restarts — call `optIn()` to resume.
    public func optOut() {
        trackingConsentGranted = false
        locationConsentGranted = false
        locationProvider?.clearCachedSnapshot()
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
        dynamicContentManager?.reset()
        triggerManager?.reset()
        ProcessorManager.shared.resetForNewSession()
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
        // Always call handle immediately so UTM params are stored even without overrides
        DeepLinkManager.shared.handle(url: url)
    }

    // MARK: - Private helpers

    private func applyTelemetryState() {
        guard isInitialized else { return }
        let active = isTelemetryEnabled
        let trackers = workspaceSettings.sdkSettings.enabledTrackers
        if active && trackers.touch { TouchTracker.shared.start() } else { TouchTracker.shared.stop() }
        if active && trackers.scroll { ScrollTracker.shared.start() } else { ScrollTracker.shared.stop() }
        if active && trackers.form { FormTracker.shared.start() } else { FormTracker.shared.stop() }
        if active && trackers.error { ErrorTracker.shared.start() } else { ErrorTracker.shared.stop() }

        let networkActive = active && config?.autoInterceptNetwork == true &&
            (workspaceSettings.mobileSettings.revision == 0 || trackers.network)
        if networkActive { NetworkInterceptor.register() } else { NetworkInterceptor.unregister() }
        if active { ProcessorManager.shared.start() } else { ProcessorManager.shared.stop() }
        if active { emitter?.startPeriodicEmit() } else { emitter?.stopPeriodicEmit() }
        if active { triggerManager?.start() } else { triggerManager?.stop() }
    }

    private func emitStartupEventsIfReady() {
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
        guard !isOptedOut else { return false }
        return true
    }

    @discardableResult
    private func checkInitialized() -> Bool {
        if !isInitialized {
            log("WARNING: SDK not initialized. Call Cypien.shared.initialize(config:) first.")
            return false
        }
        return true
    }

    private static var hasLocationAuthorization: Bool {
        switch CLLocationManager.authorizationStatus() {
        case .authorizedAlways, .authorizedWhenInUse:
            return true
        case .notDetermined, .restricted, .denied:
            return false
        @unknown default:
            return false
        }
    }

    private static var locationPrecision: CypienLocationPrecision {
        guard hasLocationAuthorization else { return .unavailable }
        if #available(iOS 14.0, *) {
            return CLLocationManager().accuracyAuthorization == .reducedAccuracy ? .coarse : .fine
        }
        return .fine
    }

    private static let locationCacheTTL: TimeInterval = 15 * 60
    private static let maxLocationAccuracyMeters = 500.0

    private func captureForegroundLocation() {
        guard canUseLocation else {
            locationProvider?.clearCachedSnapshot()
            return
        }
        let precision = locationPrecision
        guard precision != .unavailable else {
            locationProvider?.clearCachedSnapshot()
            return
        }
        locationProvider?.captureForegroundSnapshot(
            precision: precision,
            maxAge: Self.locationCacheTTL,
            maxAccuracyMeters: Self.maxLocationAccuracyMeters
        ) { [weak self] _ in
            guard let self, self.canUseLocation else {
                self?.locationProvider?.clearCachedSnapshot()
                return
            }
        }
    }

    internal func log(_ message: String) {
        let full = "[CypienSDK] \(message)"
        if config?.debugMode == true {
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
