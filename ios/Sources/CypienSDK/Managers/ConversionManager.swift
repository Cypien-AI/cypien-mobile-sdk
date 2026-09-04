import Foundation

/// Builds event payloads and routes them through the 3-tier emit strategy.
///
/// Direct mirror of `conversionManager.ts`:
/// - Tier 1 (immediate): purchase, begin_checkout, add_to_cart
/// - Tier 2 (build now, emit in 15s buffer): view_item, sign_up, form_submit, generate_lead
/// - Tier 3 (15s periodic buffer): everything else
///
/// Duplicate detection: in-memory set (per-session, key = event+params hash).
internal final class ConversionManager {

    // MARK: - Tier definitions
    // Mirror of `TIER_1_EVENTS`, `TIER_2_EVENTS` in conversionManager.ts

    private let tier1Events: Set<String> = [
        "purchase", "begin_checkout", "add_to_cart"
    ]

    private let tier2Events: Set<String> = [
        "view_item", "sign_up", "generate_lead", "form_submit",
        "add_payment_info", "add_shipping_info"
    ]

    // MARK: - Duplicate detection (in-memory, per-session)

    private var sentEventKeys = Set<String>()
    private let dedupeQueue = DispatchQueue(label: "io.cypien.sdk.dedupe")
    private let dedupeWindowMs: Double = 2000   // 2s window — same as web
    private let geoEventNames: Set<String> = ["geo_enter", "geo_exit", "geo_dwell"]
    private let geoStateKeyPrefix = "cypien_geo_dedupe_"

    // MARK: - Dependencies

    private let storage: StorageProvider
    private let sessionManager: SessionManager
    private let screenManager: ScreenManager
    private let emitter: Emitter
    private let settingsProvider: () -> CypienWorkspaceSettings
    private let onEventRegistered: () -> Void
    private let telemetryEnabled: () -> Bool
    private var pendingSessionStart = false

    // MARK: - Init

    init(
        storage: StorageProvider,
        sessionManager: SessionManager,
        screenManager: ScreenManager,
        emitter: Emitter,
        settingsProvider: @escaping () -> CypienWorkspaceSettings,
        onEventRegistered: @escaping () -> Void,
        telemetryEnabled: @escaping () -> Bool = { true }
    ) {
        self.storage = storage
        self.sessionManager = sessionManager
        self.screenManager = screenManager
        self.emitter = emitter
        self.settingsProvider = settingsProvider
        self.onEventRegistered = onEventRegistered
        self.telemetryEnabled = telemetryEnabled

        // Wire back-reference into ScreenManager
        screenManager.setConversionManager(self)

        // Listen for session_start events fired by SessionManager
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(onSessionStarted(_:)),
            name: .cypienSessionStarted,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Core track method

    /// Route an arbitrary event through the 3-tier emit system.
    func track(event: String, parameters: [String: Any]? = nil) {
        let mobileSettings = settingsProvider().mobileSettings
        guard telemetryEnabled(), mobileSettings.telemetryEnabled,
              mobileSettings.isAutomaticEventEnabled(event) else { return }
        // Geo callbacks represent a transition, so their state outlives the short generic window.
        let geoZoneId = geoZoneId(for: event, parameters: parameters)
        let isGeoEvent = geoZoneId != nil
        let dedupeKey = "\(event):\(stableHash(parameters))"
        let isDuplicate = dedupeQueue.sync { () -> Bool in
            if let geoZoneId {
                return !shouldEmitGeoEvent(event: event, zoneId: geoZoneId)
            }
            if sentEventKeys.contains(dedupeKey) { return true }
            sentEventKeys.insert(dedupeKey)
            return false
        }
        if isDuplicate { return }

        // Clear dedup key after window
        if !isGeoEvent {
            dedupeQueue.asyncAfter(deadline: .now() + dedupeWindowMs / 1000) { [weak self] in
                self?.sentEventKeys.remove(dedupeKey)
            }
        }

        sessionManager.updateEngagementTime()

        // Register before trigger evaluation so `eventFired` popups react immediately.
        ProcessorManager.shared.registerEvent(event, skus: itemIds(from: parameters))
        onEventRegistered()

        // Build after engagement update so a timeout rollover uses the new session ID.
        let payload = buildPayload(event: event, parameters: parameters)
        routeToTier(event: event, payload: payload)
    }

    private func routeToTier(event: String, payload: [String: Any]) {
        if tier1Events.contains(event) {
            log("Tier1 (immediate): \(event)")
            emitter.emitImmediate(events: [payload])
        } else if tier2Events.contains(event) {
            log("Tier2 (buffer+15s): \(event)")
            emitter.enqueue(payload, tier: .tier2)
        } else {
            log("Tier3 (15s periodic): \(event)")
            emitter.enqueue(payload, tier: .tier3)
        }
    }

    // MARK: - Payload builder

    private func buildPayload(event: String, parameters: [String: Any]?) -> [String: Any] {
        let device = DeviceTracker.shared.payloadDict()
        let anonymousId = storage.getOrCreateAnonymousId()
        var payload: [String: Any] = [
            "event": event,
            "event_id": UUID().uuidString,
            "event_name": event,
            "occurred_at": ISO8601DateFormatter().string(from: Date()),
            "session_id": sessionManager.currentSession?.sessionId ?? "",
            "anonymous_id": anonymousId,
            "platform": "ios",
            "app_version": device["app_version"] as? String ?? "unknown",
            "app_build": device["build_number"] as? String ?? "unknown",
            "sdk_version": "1.0.0",
            "properties": parameters ?? [:],
        ]

        if let userId = storage.getUserId() {
            payload["user_id"] = userId
        }

        if let session = sessionManager.currentSession {
            payload["session_number"] = session.sessionNumber
            payload["engagement_time_msec"] = session.engagementTimeMs
        }

        if let screen = screenManager.currentScreen {
            payload["screen_name"] = screen.screen
            payload["screen_type"] = screen.screenType.rawValue
        }

        if let userProps = storage.getUserProperties() {
            payload["user_properties"] = userProps
        }

        // Attach latest segment/pattern/risk scores
        let analytics = ProcessorManager.shared.analyticsPayload()
        analytics.forEach { payload[$0.key] = $0.value }

        return payload
    }

    // MARK: - Screen view auto-tracking
    // Mirror of `trackPageView` call in pageManager.ts

    func autoTrackScreenView(screenTrack: CypienScreenTrack, extraParams: [String: Any]?) {
        var params: [String: Any] = [
            "screen_name": screenTrack.screen,
            "screen_type": screenTrack.screenType.rawValue,
        ]
        if let title = screenTrack.title { params["screen_title"] = title }
        extraParams?.forEach { params[$0.key] = $0.value }
        track(event: "screen_view", parameters: params)
    }

    // Mirror of automatic page conversion events in pageManager.ts
    func autoTrackScreenEvents(screenTrack: CypienScreenTrack) {
        switch screenTrack.screenType {
        case .detail:
            // auto view_item is fired via commerce.viewItem — not auto-tracked here
            // (product ID needs to come from app layer, we can't extract DOM)
            break

        case .list:
            track(event: "view_item_list", parameters: [
                "item_list_name": screenTrack.title ?? screenTrack.screen
            ])

        case .cart:
            track(event: "view_cart", parameters: [:])

        case .search:
            if let query = screenTrack.queryParams["q"] ??
                           screenTrack.queryParams["query"] ??
                           screenTrack.queryParams["search"] {
                track(event: "search", parameters: ["search_term": query])
            }

        case .checkout:
            break  // begin_checkout must be fired manually (needs items)

        case .home, .form, .other:
            break  // no automatic event
        }
    }

    // MARK: - Form tracking

    func trackFormStart(formId: String, formName: String?) {
        checkFormConversionRule(formId: formId, event: "form_start")
        var params: [String: Any] = ["form_id": formId]
        if let name = formName { params["form_name"] = name }
        track(event: "form_start", parameters: params)
    }

    func trackFormSubmit(formId: String, formName: String?, fields: [String: String]?) {
        let rule = settingsProvider().conversionSettings.forms
            .first { $0.formId == formId }

        var params: [String: Any] = ["form_id": formId]
        if let name = formName { params["form_name"] = name }
        if let r = rule, r.trackFieldDetails, let fields = fields {
            params["form_fields"] = fields
        }

        let event = rule?.type.rawValue ?? "form_submit"
        track(event: event, parameters: params)
    }

    private func checkFormConversionRule(formId: String, event: String) {
        guard settingsProvider().conversionSettings.forms
            .contains(where: { $0.formId == formId }) else { return }
        log("Form rule matched: formId=\(formId) event=\(event)")
    }

    // MARK: - E-Commerce methods (called from CypienCommerceAPI)

    func trackViewItem(item: CypienItem, currency: String, value: Double?, extraParams: [String: Any]?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": [itemToDict(item)]
        ]
        if let v = value { params["value"] = v }
        extraParams?.forEach { params[$0.key] = $0.value }
        track(event: "view_item", parameters: params)
    }

    func trackViewItemList(items: [CypienItem], listName: String?, listId: String?) {
        var params: [String: Any] = ["items": items.map { itemToDict($0) }]
        if let n = listName { params["item_list_name"] = n }
        if let i = listId  { params["item_list_id"] = i }
        track(event: "view_item_list", parameters: params)
    }

    func trackSelectItem(item: CypienItem, listName: String?) {
        var params: [String: Any] = ["items": [itemToDict(item)]]
        if let n = listName { params["item_list_name"] = n }
        track(event: "select_item", parameters: params)
    }

    func trackAddToCart(item: CypienItem, currency: String, value: Double?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": [itemToDict(item)]
        ]
        if let v = value { params["value"] = v }
        track(event: "add_to_cart", parameters: params)
    }

    func trackRemoveFromCart(item: CypienItem, currency: String, value: Double?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": [itemToDict(item)]
        ]
        if let v = value { params["value"] = v }
        track(event: "remove_from_cart", parameters: params)
    }

    func trackViewCart(items: [CypienItem], currency: String, value: Double?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": items.map { itemToDict($0) }
        ]
        if let v = value { params["value"] = v }
        track(event: "view_cart", parameters: params)
    }

    func trackBeginCheckout(items: [CypienItem], currency: String, value: Double?, coupon: String?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": items.map { itemToDict($0) }
        ]
        if let v = value  { params["value"] = v }
        if let c = coupon { params["coupon"] = c }
        track(event: "begin_checkout", parameters: params)
    }

    func trackPurchase(
        transactionId: String,
        items: [CypienItem],
        currency: String,
        value: Double,
        tax: Double?,
        shipping: Double?,
        coupon: String?,
        paymentMethod: String?
    ) {
        var params: [String: Any] = [
            "transaction_id": transactionId,
            "currency": currency,
            "value": value,
            "items": items.map { itemToDict($0) }
        ]
        if let t = tax           { params["tax"] = t }
        if let s = shipping      { params["shipping"] = s }
        if let c = coupon        { params["coupon"] = c }
        if let p = paymentMethod { params["payment_type"] = p }
        track(event: "purchase", parameters: params)
    }

    func trackAddPaymentInfo(items: [CypienItem], currency: String, value: Double?, paymentType: String?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": items.map { itemToDict($0) }
        ]
        if let v = value       { params["value"] = v }
        if let p = paymentType { params["payment_type"] = p }
        track(event: "add_payment_info", parameters: params)
    }

    func trackAddShippingInfo(items: [CypienItem], currency: String, value: Double?, shippingTier: String?) {
        var params: [String: Any] = [
            "currency": currency,
            "items": items.map { itemToDict($0) }
        ]
        if let v = value        { params["value"] = v }
        if let s = shippingTier { params["shipping_tier"] = s }
        track(event: "add_shipping_info", parameters: params)
    }

    // MARK: - Session event listener

    private func geoZoneId(for event: String, parameters: [String: Any]?) -> String? {
        guard geoEventNames.contains(event),
              let zoneId = parameters?["zone_id"] as? String,
              !zoneId.isEmpty else { return nil }
        return zoneId
    }

    private func shouldEmitGeoEvent(event: String, zoneId: String) -> Bool {
        let key = geoStateKeyPrefix + zoneId
        let state = storage.defaults.get(key: key) as String?

        switch event {
        case "geo_enter":
            guard state != "inside" && state != "inside:dwell" else { return false }
            storage.defaults.set(key: key, value: "inside")
        case "geo_exit":
            guard state != "outside" else { return false }
            storage.defaults.set(key: key, value: "outside")
        case "geo_dwell":
            guard state != "outside" && state != "inside:dwell" else { return false }
            storage.defaults.set(key: key, value: "inside:dwell")
        default:
            return true
        }
        return true
    }

    @objc private func onSessionStarted(_ notification: Notification) {
        dedupeQueue.sync { sentEventKeys.removeAll() }

        if telemetryEnabled() {
            track(event: "session_start", parameters: nil)
        } else {
            pendingSessionStart = true
        }
    }

    func flushPendingSessionStart() {
        guard pendingSessionStart, telemetryEnabled() else { return }
        pendingSessionStart = false
        track(event: "session_start", parameters: nil)
    }

    // MARK: - Helpers

    private func itemToDict(_ item: CypienItem) -> [String: Any] {
        var d: [String: Any] = ["item_id": item.itemId]
        if let v = item.itemName     { d["item_name"] = v }
        if let v = item.itemCategory { d["item_category"] = v }
        if let v = item.itemBrand    { d["item_brand"] = v }
        if let v = item.price        { d["price"] = v }
        if let v = item.quantity     { d["quantity"] = v }
        if let v = item.currency     { d["currency"] = v }
        if let v = item.discount     { d["discount"] = v }
        if let v = item.index        { d["index"] = v }
        if let v = item.itemListName { d["item_list_name"] = v }
        return d
    }

    func itemIds(from parameters: [String: Any]?) -> [String] {
        var ids = (parameters?["items"] as? [[String: Any]])?
            .compactMap { $0["item_id"] as? String } ?? []
        if let itemId = parameters?["item_id"] as? String { ids.append(itemId) }
        return ids
    }

    private func stableHash(_ params: [String: Any]?) -> String {
        guard let p = params else { return "nil" }
        let sorted = p.keys.sorted().map { "\($0)=\(p[$0]!)" }.joined(separator: ",")
        return String(sorted.hashValue)
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[ConversionManager] \(msg)")
    }
}
