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
    /// Set before `initialize()` to capture all initialization logs (config fetch, GA4 status, emit, etc.).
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
    internal var emitter: Emitter?
    internal var storage: StorageProvider?

    /// Resolved workspace settings — starts as provided value or cached, then
    /// refreshed from remote in the background (stale-while-revalidate).
    public internal(set) var workspaceSettings: CypienWorkspaceSettings = .empty

    /// Deep link URL stored when it arrives before workspace settings are fetched.
    /// Re-evaluated once overrides are available.
    private var pendingDeepLinkURL: URL?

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
            apiKey: config.apiKey
        )
        let cached = fetcher.cachedSettings()
        let initial = config.workspaceSettings ?? cached ?? .empty
        let hadInitialData = config.workspaceSettings != nil || cached != nil
        self.workspaceSettings = initial

        // Build a resolved config with the initial settings for managers
        let resolvedConfig = config.resolved(with: initial)
        self.config = resolvedConfig

        let storage = StorageProvider()
        let sessionMgr = SessionManager(storage: storage, config: resolvedConfig)
        let screenMgr = ScreenManager(config: resolvedConfig)
        let emitter = Emitter(config: resolvedConfig, storage: storage)
        let conversionMgr = ConversionManager(
            config: resolvedConfig,
            storage: storage,
            sessionManager: sessionMgr,
            screenManager: screenMgr,
            emitter: emitter
        )

        let interestMgr = InterestManager(storage: storage, config: resolvedConfig)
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

        // Start /script/collect emitter BEFORE session starts so session_start / first_visit
        // events fired during startSession() get enqueued.
        if resolvedConfig.collectEnabled {
            log("🔧 CollectEmitter config — collectBaseURL=\(resolvedConfig.collectBaseURL.absoluteString)")
            CollectEmitter.shared.start(config: resolvedConfig, clientId: storage.getOrCreateUserId())
        }

        sessionMgr.startSession()
        configureFirebaseIfNeeded()
        emitter.startPeriodicEmit()

        // Start trackers
        TouchTracker.shared.start()
        ScrollTracker.shared.start()
        FormTracker.shared.start()
        ErrorTracker.shared.start()

        // Network interceptor (opt-in only)
        if resolvedConfig.autoInterceptNetwork {
            NetworkInterceptor.register()
        }

        // Start processors
        ProcessorManager.shared.start()

        isInitialized = true
        wireLifecycleNotifications()

        // Emit initial consent_status (calc-aggregator: event_name='consent_status' → consent table).
        let initialStatus = isOptedOut ? "denied" : "granted"
        conversionMgr.track(event: "consent_status", parameters: ["status": initialStatus])
        log("✅ SDK initialized — workspaceId=\(config.workspaceId) env=\(Environment.description) emitMode=\(config.emitMode) emitInterval=\(config.emitInterval)s endpoint=\(config.endpointURL.absoluteString)")

        // ── Background settings refresh ────────────────────────────────────────
        // Skip fetch if settings were provided manually or cache is still fresh
        if config.workspaceSettings == nil && !fetcher.isCacheFresh {
            log("📡 WorkspaceSettings: cache stale/empty — fetching mobile-settings for workspace_id=\(config.workspaceId)")
            Task.detached(priority: .utility) { [weak self] in
                guard let fresh = await fetcher.fetch() else {
                    await MainActor.run { [weak self] in
                        self?.log("❌ WorkspaceSettings remote fetch failed — using \(hadInitialData ? "cached data" : "empty defaults")")
                    }
                    return
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.workspaceSettings = fresh
                    let ws = fresh
                    self.log("✅ WorkspaceSettings refreshed — space=\(ws.workspaceSpace ?? "nil") pages=\(ws.pageSettings.pages.count) conversions=\(ws.conversionSettings.screens.count) abTests=\(ws.abTests.count) triggers=\(ws.triggers.count) overrides=\(ws.overrides.count) interests=\(ws.interestHierarchy?.interests.count ?? 0) modules=\(ws.moduleSettings)")
                    let modeStr: String
                    switch self.config?.emitMode {
                    case .dual: modeStr = "dual"
                    case .ga4Only: modeStr = "ga4Only"
                    case .backendOnly: modeStr = "backendOnly"
                    case .none: modeStr = "?"
                    }
                    self.log("📋 Config — workspaceId=\(self.config?.workspaceId ?? "?") emitMode=\(modeStr) emitInterval=\(self.config?.emitInterval ?? 0)s endpoint=\(self.config?.endpointURL.host ?? "?")")
                    // Apply module settings (emit mode override from backend)
                    self.applyModuleSettings(fresh)
                    // Re-evaluate any pending deep link that arrived before overrides were ready
                    if let url = self.pendingDeepLinkURL {
                        self.pendingDeepLinkURL = nil
                        self.handleDeepLink(url)
                    }
                }
            }
        } else if fetcher.isCacheFresh {
            log("✅ WorkspaceSettings (cache) — pages=\(initial.pageSettings.pages.count) conversions=\(initial.conversionSettings.screens.count) abTests=\(initial.abTests.count) interests=\(initial.interestHierarchy?.interests.count ?? 0) triggers=\(initial.triggers.count) space=\(initial.workspaceSpace ?? "nil")")
            applyModuleSettings(initial)
        }

        // ── Background interest fetch ──────────────────────────────────────────
        Task.detached(priority: .utility) { [weak interestMgr] in
            await interestMgr?.fetchInterest()
        }
    }

    /// Configures Firebase via runtime reflection if not already configured.
    /// Called internally during initialize() so host apps don't need to import FirebaseCore.
    private func configureFirebaseIfNeeded() {
        guard let appClass = NSClassFromString("FIRApp") else { return }
        let isConfiguredSel = NSSelectorFromString("isConfigured")
        if appClass.responds(to: isConfiguredSel),
           let result = (appClass as AnyObject).perform(isConfiguredSel),
           result.takeUnretainedValue() as? Bool == true {
            log("Firebase already configured — skipping")
            return
        }
        let configureSel = NSSelectorFromString("configure")
        if appClass.responds(to: configureSel) {
            _ = (appClass as AnyObject).perform(configureSel)
            log("✅ Firebase configured by SDK")
        }
    }

    /// Whether Firebase Analytics is available at runtime (GA4Bridge detected FIRAnalytics).
    public var isFirebaseAvailable: Bool { GA4Bridge.shared.isAvailable() }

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

    /// Track a custom or GA4 standard event.
    ///
    /// - Parameters:
    ///   - event: GA4 event name (e.g. "generate_lead", "form_submit", "search")
    ///   - parameters: Event-specific parameters.
    public func track(event: String, parameters: [String: Any]? = nil) {
        guard checkTracking() else { return }
        conversionManager?.track(event: event, parameters: parameters)
    }

    // MARK: - E-Commerce

    /// Convenience namespace for GA4 e-commerce events.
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
        CollectEmitter.shared.setUserId(userId)
        log("userId set: \(userId)")
    }

    /// Set user properties sent with every event payload.
    public func setUserProperties(_ properties: [String: Any]) {
        guard checkInitialized() else { return }
        storage?.setUserProperties(properties)
        CollectEmitter.shared.setUserProperties(properties)
    }

    /// Clear user identity (e.g. on logout). New anonymous ID is generated.
    public func resetUser() {
        guard checkInitialized() else { return }
        storage?.resetUser()
        sessionManager?.forceNewSession()
        log("User reset — new anonymous ID generated.")
    }

    // MARK: - Search

    /// Track a search event (GA4: `search`).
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

    /// Trigger API — condition-based popup, banner, toast, bottomSheet, ghostDiv.
    /// Access via `Cypien.shared.triggers`.
    public var triggers: CypienTriggerAPI {
        return CypienTriggerAPI(sdk: self)
    }

    // MARK: - Lifecycle hooks

    private func wireLifecycleNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self,
                       selector: #selector(handleDidBecomeActive),
                       name: UIApplication.didBecomeActiveNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(handleDidEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(handleWillTerminate),
                       name: UIApplication.willTerminateNotification,
                       object: nil)
    }

    @objc private func handleDidBecomeActive() { applicationDidBecomeActive() }
    @objc private func handleDidEnterBackground() { applicationDidEnterBackground() }
    @objc private func handleWillTerminate() { applicationWillTerminate() }

    /// Called automatically via `UIApplication` notifications after `initialize()`.
    /// You do not need to call this manually unless you have a custom lifecycle setup.
    public func applicationDidBecomeActive() {
        guard isInitialized else { return }
        sessionManager?.applicationDidBecomeActive()
        emitter?.startPeriodicEmit()
    }

    /// Called automatically via `UIApplication` notifications after `initialize()`.
    /// You do not need to call this manually unless you have a custom lifecycle setup.
    public func applicationDidEnterBackground() {
        guard isInitialized else { return }
        sessionManager?.applicationDidEnterBackground()
        emitter?.flushBackground()
        CollectEmitter.shared.flush(reason: "background")
    }

    /// Called automatically via `UIApplication` notifications after `initialize()`.
    /// You do not need to call this manually unless you have a custom lifecycle setup.
    public func applicationWillTerminate() {
        guard isInitialized else { return }
        emitter?.flushImmediate()
        CollectEmitter.shared.flushSync()
    }

    // MARK: - GDPR / Privacy

    private static let optOutKey = "cypien_opted_out"
    private var optOutDefaults: UserDefaults? { UserDefaults(suiteName: "io.cypien.sdk") }

    /// Whether the user has opted out of all tracking.
    public var isOptedOut: Bool {
        optOutDefaults?.bool(forKey: Cypien.optOutKey) ?? false
    }

    /// Stop all tracking and data collection immediately.
    /// Persists across app restarts — call `optIn()` to resume.
    public func optOut() {
        // Fire `consent_status` BEFORE flipping the flag so the event still reaches the wire.
        conversionManager?.track(event: "consent_status", parameters: ["status": "denied"])
        optOutDefaults?.set(true, forKey: Cypien.optOutKey)
        emitter?.stopPeriodicEmit()
        emitter?.flushBuffer()
        TouchTracker.shared.stop()
        ScrollTracker.shared.stop()
        FormTracker.shared.stop()
        log("User opted out — tracking stopped.")
    }

    /// Resume tracking after a previous `optOut()` call.
    public func optIn() {
        optOutDefaults?.set(false, forKey: Cypien.optOutKey)
        guard isInitialized else { return }
        TouchTracker.shared.start()
        ScrollTracker.shared.start()
        FormTracker.shared.start()
        emitter?.startPeriodicEmit()
        conversionManager?.track(event: "consent_status", parameters: ["status": "granted"])
        log("User opted in — tracking resumed.")
    }

    /// Delete all locally stored user data (GDPR Article 17 — right to erasure).
    /// Also calls `optOut()` to halt further collection.
    public func deleteUserData() {
        optOut()
        storage?.resetUser()
        storage?.clearSession()
        interestManager?.reset()
        contentManager?.reset()
        abTestManager?.reset()
        dynamicContentManager?.reset()
        triggerManager?.reset()
        ProcessorManager.shared.resetForNewSession()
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

    /// Apply emit mode and other module-level settings from workspace config.
    /// Called after background settings fetch completes — overrides the initial config values.
    private func applyModuleSettings(_ settings: CypienWorkspaceSettings) {
        let newMode: EmitMode
        if settings.moduleSettings["calculation_engine"] == true {
            newMode = .backendOnly
        } else if settings.moduleSettings["ga4"] == true {
            newMode = .ga4Only
        } else {
            newMode = config?.emitMode ?? .dual
        }
        if var updated = config {
            updated.emitMode = newMode
            config = updated
        }
        emitter?.updateEmitMode(newMode)
        log("✅ [ModuleSettings] Effective emit mode: \(newMode) — calculation_engine=\(settings.moduleSettings["calculation_engine"] ?? false) ga4=\(settings.moduleSettings["ga4"] ?? false)")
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

    /// Manually fire a `cypien_content_viewed` event for a personalized content module
    /// the SDK doesn't fetch directly (e.g. when your app renders category description,
    /// product title, or product subtitle from your own backend).
    ///
    /// Resolves `interestId` through `interestHierarchy.tracking` + `defaults[module]`
    /// (same logic as web), then sends a GA4 event with module-specific param keys:
    ///   - `cypien_<module>_interest_id`
    ///   - `cypien_<module>_interest`
    ///
    /// Supported module values (calc-aggregator showing-interest fallback chain):
    ///   - `"product_description"`
    ///   - `"category_description"`
    ///   - `"product_title"`
    ///   - `"product_subtitle"`
    ///   - `"product_image"`
    public func notifyContentViewed(module: String, interestId: String) {
        sdk?.contentManager?.fireContentViewedEvent(interestId: interestId, module: module)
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
        sdk?.contentManager?.onContentReady(tag: tag) { result in
            DispatchQueue.main.async { callback(result) }
        }
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchDescription(sku: sku, tag: tag, category: category, lang: lang)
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
        sdk?.contentManager?.onContentReady(tag: tag) { result in
            DispatchQueue.main.async { callback(result) }
        }
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchProductImage(sku: sku, tag: tag, category: category, lang: lang)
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
        sdk?.contentManager?.onContentReady(tag: tag) { result in
            DispatchQueue.main.async { callback(result) }
        }
        Task.detached(priority: .utility) { [weak sdk] in
            await sdk?.contentManager?.fetchImage(tag: tag, lang: lang)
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

// MARK: - Commerce API

/// Convenience wrapper for GA4 e-commerce events.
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
    public func bind(callback: @escaping (CypienTriggerEvent) -> Void) {
        sdk?.triggerManager?.onTrigger { event in
            DispatchQueue.main.async { callback(event) }
        }
    }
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
}
