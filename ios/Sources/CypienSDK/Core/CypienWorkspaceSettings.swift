import Foundation

// MARK: - Root

/// Mobile equivalent of `WorkspacePageSettings` + `WorkspaceConversionSettings` combined.
/// Also serves as the mobile remote config — the full equivalent of web's `SCRIPT_CONSTANTS`.
/// Fetched from `GET /script/workspace/mobile-settings` and cached locally.
///
/// Settings are grouped by phase:
///   - Phase 1 (tracking): pageSettings, conversionSettings, sdkSettings
///   - Phase 2 (content):  contentSettings, interestHierarchy, interestDetectRules
///   - Phase 3 (A/B test): abTests, dynamicContents, dynamicListings
///   - Phase 4 (triggers): triggers, overrides
public struct CypienWorkspaceSettings {

    /// Screen type rules — determines what type a screen is based on its path/name
    public let pageSettings: CypienWorkspacePageSettings

    /// Conversion rules — auto-fires events when screens/elements/forms/network match
    public let conversionSettings: CypienWorkspaceConversionSettings

    /// Remote-controlled SDK behavior settings — tunable from dashboard
    public let sdkSettings: CypienSDKSettings

    /// Versioned telemetry controls published by the workspace dashboard.
    public let mobileSettings: CypienMobileTelemetrySettings

    /// Geo-zones published by the workspace dashboard for location context.
    public let geoZones: [CypienGeoZone]

    /// Remote kill-switch, per-module toggles, version blocking, sampling, and OTA bridge override.
    public let remoteConfig: CypienRemoteConfig

    // MARK: - Phase 2: Content & Interest

    /// Content slot definitions and description settings
    public let contentSettings: CypienMobileContentSettings

    /// Interest parent-child hierarchy for sub-interest computation
    public let interestHierarchy: CypienInterestHierarchy?

    /// Rules for manual interest detection via `interestDetect()` API
    public let interestDetectRules: [CypienInterestDetectRule]

    // MARK: - Phase 3: A/B Test & Dynamic Content

    /// A/B test definitions fetched from dashboard
    public let abTests: [CypienABTestConfig]

    /// Dynamic content rules — slot-based show/hide/replace actions
    public let dynamicContents: [CypienDynamicContentRule]

    /// Published recommendation listings delivered as self-contained HTML
    public let dynamicListings: [CypienDynamicListing]

    /// Dynamic image replacement rules
    public let dynamicImages: [CypienDynamicImageRule]

    // MARK: - Phase 4: Triggers & Overrides

    /// UTM override rules for segment/interest overriding via deep links
    public let overrides: [CypienUTMOverrideRule]

    /// Trigger definitions — popup, banner, toast, ghost div conditions
    public let triggers: [CypienTriggerConfig]

    /// Feature toggles — enable/disable modules without SDK update
    public let moduleSettings: [String: Bool]

    /// Product URLs that have Cypien personalization — mirrors web's `cypienProductUrls`
    /// Used to set `isCypienProduct` flag on screen tracks.
    public let cypienProductUrls: [String]

    /// Workspace space/domain string (e.g. "brand.com") — returned from mobile-settings endpoint.
    /// Included with emitted backend events.
    public let workspaceSpace: String?

    public init(
        pageSettings: CypienWorkspacePageSettings,
        conversionSettings: CypienWorkspaceConversionSettings,
        sdkSettings: CypienSDKSettings = CypienSDKSettings(),
        contentSettings: CypienMobileContentSettings = CypienMobileContentSettings(),
        interestHierarchy: CypienInterestHierarchy? = nil,
        interestDetectRules: [CypienInterestDetectRule] = [],
        abTests: [CypienABTestConfig] = [],
        dynamicContents: [CypienDynamicContentRule] = [],
        dynamicListings: [CypienDynamicListing] = [],
        dynamicImages: [CypienDynamicImageRule] = [],
        overrides: [CypienUTMOverrideRule] = [],
        triggers: [CypienTriggerConfig] = [],
        moduleSettings: [String: Bool] = [:],
        cypienProductUrls: [String] = [],
        workspaceSpace: String? = nil,
        mobileSettings: CypienMobileTelemetrySettings = CypienMobileTelemetrySettings(),
        geoZones: [CypienGeoZone] = [],
        remoteConfig: CypienRemoteConfig = CypienRemoteConfig()
    ) {
        self.pageSettings = pageSettings
        self.conversionSettings = conversionSettings
        self.sdkSettings = sdkSettings
        self.mobileSettings = mobileSettings
        self.geoZones = geoZones
        self.remoteConfig = remoteConfig
        self.contentSettings = contentSettings
        self.interestHierarchy = interestHierarchy
        self.interestDetectRules = interestDetectRules
        self.abTests = abTests
        self.dynamicContents = dynamicContents
        self.dynamicListings = dynamicListings
        self.dynamicImages = dynamicImages
        self.overrides = overrides
        self.triggers = triggers
        self.moduleSettings = moduleSettings
        self.cypienProductUrls = cypienProductUrls
        self.workspaceSpace = workspaceSpace
    }

    /// Empty settings — used as initial value while remote fetch is in flight.
    public static let empty = CypienWorkspaceSettings(
        pageSettings: CypienWorkspacePageSettings(excludePaths: [], pages: []),
        conversionSettings: CypienWorkspaceConversionSettings()
    )

    /// Check if a feature module is enabled (defaults to false if not specified)
    public func isModuleEnabled(_ module: String) -> Bool {
        moduleSettings[module] ?? false
    }
}

public enum CypienGeoTransition: String, CaseIterable {
    case enter
    case exit

    internal var eventName: String { "geo_\(rawValue)" }
}

/// A validated circular geo-zone delivered by remote workspace settings.
public struct CypienGeoZone: Equatable {
    public let zoneId: String
    public let name: String
    public let latitude: Double
    public let longitude: Double
    public let radiusMeters: Double
    public let priority: Int
    public let transitions: Set<CypienGeoTransition>
    public let enabled: Bool

    public init?(
        zoneId: String,
        name: String,
        latitude: Double,
        longitude: Double,
        radiusMeters: Double,
        priority: Int = 0,
        transitions: Set<CypienGeoTransition> = [.enter, .exit],
        enabled: Bool = true
    ) {
        guard !zoneId.isEmpty, !name.isEmpty,
              latitude.isFinite, (-90...90).contains(latitude),
              longitude.isFinite, (-180...180).contains(longitude),
              radiusMeters.isFinite, radiusMeters > 0,
              !transitions.isEmpty else { return nil }
        self.zoneId = zoneId
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radiusMeters = radiusMeters
        self.priority = priority
        self.transitions = transitions
        self.enabled = enabled
    }
}

/// Versioned remote controls for collection and automatic lifecycle events.
public struct CypienMobileTelemetrySettings {
    public let revision: Int
    public let checksum: String
    public let expiresAt: Date?
    public let telemetryEnabled: Bool
    public let locationEnabled: Bool
    public let automaticEvents: [String: Bool]

    public init(
        revision: Int = 0,
        checksum: String = "",
        expiresAt: Date? = nil,
        telemetryEnabled: Bool = true,
        locationEnabled: Bool = true,
        automaticEvents: [String: Bool] = Self.defaultAutomaticEvents
    ) {
        self.revision = revision
        self.checksum = checksum
        self.expiresAt = expiresAt
        self.telemetryEnabled = telemetryEnabled
        self.locationEnabled = locationEnabled
        self.automaticEvents = automaticEvents
    }

    public static let defaultAutomaticEvents: [String: Bool] = [
        "app_first_open": true,
        "session_start": true,
        "app_foreground": true,
        "app_background": true,
        "screen_view": true,
        "sdk_initialized": true,
    ]

    public func isAutomaticEventEnabled(_ event: String) -> Bool {
        if event == "first_visit" {
            return automaticEvents["app_first_open"] ?? true
        }
        if event == "cypien_screen_view" {
            return automaticEvents["screen_view"] ?? true
        }
        return automaticEvents[event] ?? true
    }
}

// MARK: - SDK Remote Settings

/// Remote-controlled SDK behavior settings.
/// All values have sensible defaults. Dashboard overrides are applied on next fetch.
/// This eliminates the need for app updates when changing SDK behavior.
public struct CypienSDKSettings {

    /// Periodic emit interval in seconds. Overrides CypienConfig.emitInterval
    public let emitInterval: TimeInterval?

    /// Which trackers are enabled
    public let enabledTrackers: CypienTrackerConfig

    /// Segment classification thresholds
    public let segmentConfig: CypienSegmentConfig

    /// Pattern detection weights
    public let patternConfig: CypienPatternConfig

    /// Bounce risk thresholds (0.0 - 1.0)
    public let bounceRiskThresholds: CypienThresholds

    /// Conversion intent thresholds (0.0 - 1.0)
    public let intentThresholds: CypienThresholds

    /// Site search URL parameter names (web SDK)
    public let searchParams: [String]

    /// Maximum touch move events stored per screen
    public let maxTouchMoveEvents: Int

    /// Processor calculation interval in seconds
    public let processorInterval: TimeInterval

    public init(
        emitInterval: TimeInterval? = nil,
        enabledTrackers: CypienTrackerConfig = CypienTrackerConfig(),
        segmentConfig: CypienSegmentConfig = CypienSegmentConfig(),
        patternConfig: CypienPatternConfig = CypienPatternConfig(),
        bounceRiskThresholds: CypienThresholds = CypienThresholds(low: 0.4, high: 0.7),
        intentThresholds: CypienThresholds = CypienThresholds(low: 0.3, high: 0.6),
        searchParams: [String] = ["q", "query", "search", "keyword", "search_term", "k", "s", "term"],
        maxTouchMoveEvents: Int = 2000,
        processorInterval: TimeInterval = 30.0
    ) {
        self.emitInterval = emitInterval
        self.enabledTrackers = enabledTrackers
        self.segmentConfig = segmentConfig
        self.patternConfig = patternConfig
        self.bounceRiskThresholds = bounceRiskThresholds
        self.intentThresholds = intentThresholds
        self.searchParams = searchParams
        self.maxTouchMoveEvents = maxTouchMoveEvents
        self.processorInterval = processorInterval
    }
}

/// Controls which trackers are active — toggle from dashboard
public struct CypienTrackerConfig {
    public let touch: Bool
    public let scroll: Bool
    public let form: Bool
    public let error: Bool
    public let network: Bool
    public let device: Bool

    public init(touch: Bool = true, scroll: Bool = true, form: Bool = true,
                error: Bool = true, network: Bool = false, device: Bool = true) {
        self.touch = touch; self.scroll = scroll; self.form = form
        self.error = error; self.network = network; self.device = device
    }
}

/// Segment classification config — tunable from dashboard
public struct CypienSegmentConfig {
    public let detailOrientedMinDuration: TimeInterval
    public let quickScannerMaxPagesPerMin: Double
    public let decayFactor: Double
    public let minConfidence: Double

    public init(detailOrientedMinDuration: TimeInterval = 120_000,
                quickScannerMaxPagesPerMin: Double = 4.0,
                decayFactor: Double = 0.85, minConfidence: Double = 0.3) {
        self.detailOrientedMinDuration = detailOrientedMinDuration
        self.quickScannerMaxPagesPerMin = quickScannerMaxPagesPerMin
        self.decayFactor = decayFactor; self.minConfidence = minConfidence
    }
}

/// Pattern detection config — tunable from dashboard
public struct CypienPatternConfig {
    public let decayFactor: Double
    public let minConfidence: Double
    public let adaptiveTargetSize: Int

    public init(decayFactor: Double = 0.85, minConfidence: Double = 0.3, adaptiveTargetSize: Int = 100) {
        self.decayFactor = decayFactor; self.minConfidence = minConfidence
        self.adaptiveTargetSize = adaptiveTargetSize
    }
}

/// Generic low/high thresholds for bucketing scores into low/medium/high
public struct CypienThresholds {
    public let low: Double
    public let high: Double

    public init(low: Double = 0.3, high: Double = 0.7) {
        self.low = low; self.high = high
    }
}

// MARK: - Page Settings

/// Mirror of `WorkspacePageSettings` in interfaces.ts
public struct CypienWorkspacePageSettings {

    /// Screen paths/names that should be excluded from tracking entirely
    public let excludePaths: [String]

    /// Rules that map a screen path/name to a `CypienScreenType`
    public let pages: [CypienPageRule]

    public init(excludePaths: [String] = [], pages: [CypienPageRule]) {
        self.excludePaths = excludePaths
        self.pages = pages
    }
}

/// A single screen-type rule.
/// Mobile equivalent of `WorkspacePageSettings.pages[n]`.
public struct CypienPageRule {

    /// Pattern to match against the screen name or path
    public let path: String

    /// How to apply `path` against the screen identifier
    public let matchType: CypienPathMatchType

    /// Screen type assigned when this rule matches
    public let type: CypienScreenType

    public init(path: String, matchType: CypienPathMatchType = .contains, type: CypienScreenType) {
        self.path = path
        self.matchType = matchType
        self.type = type
    }
}

/// Mirror of `PathMatchType` in pageManager.ts
public enum CypienPathMatchType: String, Codable {
    case contains
    case exact
    case startsWith
    case endsWith
    case regex
}

/// Screen types — sector-agnostic, superset of web's page_type.
/// Maps web types: PRODUCT→detail, CATEGORY→list
public enum CypienScreenType: String, Codable {
    case detail     // Product detail, article detail, flight detail, etc.
    case list       // Category, search results, listing page
    case cart
    case checkout
    case search
    case home
    case form       // Lead form, booking form, insurance form
    case other
}

// MARK: - Conversion Settings

/// Mirror of `WorkspaceConversionSettings` in interfaces.ts — adapted for mobile.
public struct CypienWorkspaceConversionSettings {

    /// Auto-fire an event when a screen with matching path is shown
    public let screens: [CypienScreenConversionRule]

    /// Auto-fire an event when a UI element with matching accessibilityIdentifier is tapped
    public let elements: [CypienElementConversionRule]

    /// Auto-fire an event when a form with matching identifier is submitted
    public let forms: [CypienFormConversionRule]

    /// Auto-fire an event when a network request URL matches a pattern
    public let networkPatterns: [CypienNetworkConversionRule]

    public init(
        screens: [CypienScreenConversionRule] = [],
        elements: [CypienElementConversionRule] = [],
        forms: [CypienFormConversionRule] = [],
        networkPatterns: [CypienNetworkConversionRule] = []
    ) {
        self.screens = screens
        self.elements = elements
        self.forms = forms
        self.networkPatterns = networkPatterns
    }
}

/// Mirror of `WorkspaceConversionSettings.pages[n]`
public struct CypienScreenConversionRule {
    public let type: CypienEventType
    public let path: String
    public let matchType: CypienPathMatchType

    public init(type: CypienEventType, path: String, matchType: CypienPathMatchType = .contains) {
        self.type = type
        self.path = path
        self.matchType = matchType
    }
}

/// Mirror of `WorkspaceConversionSettings.buttons[n]` — uses accessibilityIdentifier instead of xPath
public struct CypienElementConversionRule {
    public let type: CypienEventType
    public let elementId: String       // accessibilityIdentifier / tag

    public init(type: CypienEventType, elementId: String) {
        self.type = type
        self.elementId = elementId
    }
}

/// Mirror of `WorkspaceConversionSettings.forms[n]`
public struct CypienFormConversionRule {
    public let type: CypienEventType
    public let formId: String
    public let name: String?
    public let trackFieldDetails: Bool

    public init(
        type: CypienEventType,
        formId: String,
        name: String? = nil,
        trackFieldDetails: Bool = false
    ) {
        self.type = type
        self.formId = formId
        self.name = name
        self.trackFieldDetails = trackFieldDetails
    }
}

/// Mirror of `WorkspaceConversionSettings.fetchs[n]`
public struct CypienNetworkConversionRule {
    public let type: CypienEventType?
    public let urlPattern: String      // substring or regex pattern to match request URL

    public init(type: CypienEventType? = nil, urlPattern: String) {
        self.type = type
        self.urlPattern = urlPattern
    }
}

// MARK: - Standard Event Types

/// Standard event names accepted by workspace conversion rules.
public enum CypienEventType: String, Codable {
    // Page / screen
    case page_view
    // E-commerce
    case view_item
    case view_item_list
    case select_item
    case add_to_cart
    case remove_from_cart
    case view_cart
    case begin_checkout
    case add_payment_info
    case add_shipping_info
    case add_to_wishlist
    case purchase
    // User
    case sign_up
    case login
    case search
    case share
    case generate_lead
    // Form
    case form_start
    case form_input_fill
    case form_submit
    case screen_view
    case element_tap
    // Session
    case session_start
    case first_visit
}

// MARK: - Content Settings (Phase 2)

/// Mobile content slot definitions — replaces web's XPath-based contentSettings.
/// Each slot maps a developer-defined tag to a content type and fetch strategy.
public struct CypienMobileContentSettings: Codable {

    /// Whether personalized descriptions are enabled for this workspace
    public let descriptionEnabled: Bool

    /// Content slot definitions keyed by tag name.
    /// Developer places `cypienTag="product_description"` in their UI,
    /// SDK matches against this config to know what content to fetch.
    public let slots: [String: CypienContentSlotConfig]

    public init(descriptionEnabled: Bool = false, slots: [String: CypienContentSlotConfig] = [:]) {
        self.descriptionEnabled = descriptionEnabled
        self.slots = slots
    }
}

/// Configuration for a single content slot.
public struct CypienContentSlotConfig: Codable {

    /// Content type: "description", "dynamic_image", "dynamic_content"
    public let type: String

    /// Which screen types this slot applies to (e.g. ["detail", "list"])
    public let screenTypes: [String]

    /// Whether SDK should auto-fetch content when the screen is tracked
    public let autoFetch: Bool

    public init(type: String, screenTypes: [String] = [], autoFetch: Bool = true) {
        self.type = type
        self.screenTypes = screenTypes
        self.autoFetch = autoFetch
    }
}

// MARK: - Interest Hierarchy (Phase 2)

/// Interest parent-child hierarchy — mirrors web's `SCRIPT_CONSTANTS.interestHierarchy`.
/// Used to compute sub-interests for personalized content fetching.
public struct CypienInterestHierarchy: Codable {

    /// All interest nodes in the hierarchy
    public let interests: [CypienInterestNode]

    /// Module-level tracking toggles (e.g. "description": true)
    public let tracking: [String: Bool]

    /// Default interest ID per module
    public let defaults: [String: String?]

    public init(interests: [CypienInterestNode] = [], tracking: [String: Bool] = [:], defaults: [String: String?] = [:]) {
        self.interests = interests
        self.tracking = tracking
        self.defaults = defaults
    }
}

/// A single node in the interest hierarchy tree.
public struct CypienInterestNode: Codable {
    public let id: String
    public let secondId: String?
    public let name: String
    public let parentId: String?
    public let priority: Int

    public init(id: String, secondId: String? = nil, name: String, parentId: String? = nil, priority: Int = 0) {
        self.id = id
        self.secondId = secondId
        self.name = name
        self.parentId = parentId
        self.priority = priority
    }
}

// MARK: - Interest Detect Rules (Phase 2)

/// Rule for manual interest detection via `Cypien.shared.interestDetect()`.
/// Maps source+userType+trigger combinations to interest IDs.
public struct CypienInterestDetectRule: Codable {
    public let source: String
    public let userType: String
    public let trigger: String
    public let interestId: String
    public let interestName: String

    public init(source: String, userType: String, trigger: String, interestId: String, interestName: String) {
        self.source = source
        self.userType = userType
        self.trigger = trigger
        self.interestId = interestId
        self.interestName = interestName
    }
}

// MARK: - A/B Test Config (Phase 3)

/// A/B test definition — mirrors web's `SCRIPT_CONSTANTS.abTest[n]`.
public struct CypienABTestConfig: Codable {
    public let uid: String
    public let name: String
    /// Test type: "PRODUCT_DESCRIPTION_DISABLE", "PRODUCT_DESCRIPTION", "PRODUCT_IMAGE", "DYNAMIC_CONTENT"
    public let type: String
    /// How many days the test result persists
    public let days: Int
    /// Only apply to users with this interest (empty = all)
    public let fromInterest: String
    /// Override interest to this value for variant group
    public let toInterest: String
    /// Only apply to users with this segment (empty = all)
    public let fromSegment: String
    /// Override segment to this value for variant group
    public let toSegment: String
    /// SKU filter — only apply when viewing these products
    public let productSku: [String]
    /// Percentage of users assigned to variant (0-100)
    public let percent: Double

    public init(uid: String, name: String, type: String, days: Int = 30,
                fromInterest: String = "", toInterest: String = "",
                fromSegment: String = "", toSegment: String = "",
                productSku: [String] = [], percent: Double = 50) {
        self.uid = uid; self.name = name; self.type = type; self.days = days
        self.fromInterest = fromInterest; self.toInterest = toInterest
        self.fromSegment = fromSegment; self.toSegment = toSegment
        self.productSku = productSku; self.percent = percent
    }
}

// MARK: - Dynamic Content Rules (Phase 3)

/// Dynamic content rule — slot-based equivalent of web's `SCRIPT_CONSTANTS.dynamicContents[n]`.
/// Instead of XPath targeting, uses slot tags that the developer places in their app.
public struct CypienDynamicContentRule: Codable {
    public let uid: String
    /// Action: "show", "hide", "replace", "swap"
    public let action: String
    /// Target slot tag (developer-defined)
    public let slotTag: String
    /// Conditions that must be met for the action to trigger
    public let conditions: CypienDynamicConditions?
    /// Content to show/replace (for "show" and "replace" actions)
    public let content: CypienDynamicContentPayload?
    /// Interest filter — only applies if user's interest matches
    public let interestId: String?
    /// Segment filter
    public let segmentId: String?
    /// Associated A/B test ID (if this content is part of an experiment)
    public let abTestId: String?

    public init(uid: String, action: String, slotTag: String,
                conditions: CypienDynamicConditions? = nil, content: CypienDynamicContentPayload? = nil,
                interestId: String? = nil, segmentId: String? = nil, abTestId: String? = nil) {
        self.uid = uid; self.action = action; self.slotTag = slotTag
        self.conditions = conditions; self.content = content
        self.interestId = interestId; self.segmentId = segmentId; self.abTestId = abTestId
    }
}

/// Conditions for dynamic content activation.
public struct CypienDynamicConditions: Codable {
    public let screenContains: String?
    public let screenEquals: String?
    public let sessionTimeGte: TimeInterval?
    public let sessionTimeLte: TimeInterval?
    public let scrollDepthGte: Double?
    public let inactivityMs: TimeInterval?
    public let rageTapCount: Int?

    public init(screenContains: String? = nil, screenEquals: String? = nil,
                sessionTimeGte: TimeInterval? = nil, sessionTimeLte: TimeInterval? = nil,
                scrollDepthGte: Double? = nil, inactivityMs: TimeInterval? = nil, rageTapCount: Int? = nil) {
        self.screenContains = screenContains; self.screenEquals = screenEquals
        self.sessionTimeGte = sessionTimeGte; self.sessionTimeLte = sessionTimeLte
        self.scrollDepthGte = scrollDepthGte; self.inactivityMs = inactivityMs; self.rageTapCount = rageTapCount
    }
}

/// Content payload for dynamic content actions.
public struct CypienDynamicContentPayload: Codable {
    /// Content type: "image", "text", "html", "markdown"
    public let type: String
    public let url: String?
    public let text: String?
    public let link: String?

    public init(type: String, url: String? = nil, text: String? = nil, link: String? = nil) {
        self.type = type; self.url = url; self.text = text; self.link = link
    }
}

/// A published dynamic listing. Render `html` in a WebView or map it to a native component.
public struct CypienDynamicListing: Codable {
    public let uid: String
    public let html: String
    public let templateType: String?
    public let pageTitle: String?
    public let segmentId: String?
    public let audience: CypienDynamicListingAudience?
    public let conditions: CypienDynamicConditions?
    public let isMobileEnabled: Bool

    public init(
        uid: String,
        html: String,
        templateType: String? = nil,
        pageTitle: String? = nil,
        segmentId: String? = nil,
        audience: CypienDynamicListingAudience? = nil,
        conditions: CypienDynamicConditions? = nil,
        isMobileEnabled: Bool = true
    ) {
        self.uid = uid
        self.html = html
        self.templateType = templateType
        self.pageTitle = pageTitle
        self.segmentId = segmentId
        self.audience = audience
        self.conditions = conditions
        self.isMobileEnabled = isMobileEnabled
    }
}

public struct CypienDynamicListingAudience: Codable {
    public let segmentIds: [String]
    public let mode: String
    public let allSegments: Bool

    public init(segmentIds: [String] = [], mode: String = "include", allSegments: Bool = false) {
        self.segmentIds = segmentIds
        self.mode = mode
        self.allSegments = allSegments
    }
}

// MARK: - Dynamic Image Rules (Phase 3)

/// Dynamic image replacement rule — mirrors web's `SCRIPT_CONSTANTS.dynamicImages[n]`.
/// Uses slot tags instead of XPath selectors.
public struct CypienDynamicImageRule: Codable {
    public let id: Int
    public let name: String
    /// Slot tag for this image replacement
    public let slotTag: String
    /// Screen path pattern where this image replacement applies
    public let screenPattern: String
    /// Associated A/B test IDs
    public let abTestIds: [String]

    public init(id: Int, name: String, slotTag: String, screenPattern: String = "", abTestIds: [String] = []) {
        self.id = id; self.name = name; self.slotTag = slotTag
        self.screenPattern = screenPattern; self.abTestIds = abTestIds
    }
}

// MARK: - UTM Override Rules (Phase 4)

/// UTM override rule — mirrors web's `SCRIPT_CONSTANTS.overrides[n]`.
/// Applies segment/interest override when deep link parameters match.
public struct CypienUTMOverrideRule: Codable {
    public let uid: String
    /// Segment to override to (nil = no segment override)
    public let segment: String?
    /// Interest to override to (nil = no interest override)
    public let interest: String?
    /// Override type: "QUERY" (deep link query params), "PATH" (deep link path), "STORAGE" (UserDefaults)
    public let type: String
    /// Key-value pairs that must all match for the override to trigger
    public let keys: [String: String]

    public init(uid: String, segment: String? = nil, interest: String? = nil, type: String, keys: [String: String]) {
        self.uid = uid; self.segment = segment; self.interest = interest
        self.type = type; self.keys = keys
    }
}

// MARK: - Trigger Config (Phase 4)

/// Trigger definition — popup, banner, toast, ghost div, bottom sheet.
/// Evaluated on conditions and shown to user at the right moment.
public struct CypienTriggerConfig: Codable {
    public let uid: String
    /// Trigger type: "popup", "banner", "toast", "bottomSheet", "ghostDiv"
    public let type: String
    /// Conditions that must all be met to fire the trigger
    public let conditions: [CypienTriggerCondition]
    /// Content to display when trigger fires
    public let content: CypienTriggerContent
    /// Max number of times this trigger can be shown (0 = unlimited)
    public let maxShowCount: Int
    /// Cooldown hours between shows
    public let cooldownHours: Int

    public init(uid: String, type: String, conditions: [CypienTriggerCondition] = [],
                content: CypienTriggerContent, maxShowCount: Int = 1, cooldownHours: Int = 24) {
        self.uid = uid; self.type = type; self.conditions = conditions
        self.content = content; self.maxShowCount = maxShowCount; self.cooldownHours = cooldownHours
    }
}

/// A single trigger condition.
public struct CypienTriggerCondition: Codable {
    /// Condition type: "sessionTime", "screenView", "scrollDepth", "inactivity",
    /// "rageTap", "backgrounding", "eventFired", "segmentMatch", "interestMatch"
    public let type: String
    /// Threshold value (interpretation depends on type)
    public let gte: Double?
    public let lte: Double?
    /// Pattern or value to match (for screenView, eventFired, segmentMatch, interestMatch)
    public let pattern: String?

    public init(type: String, gte: Double? = nil, lte: Double? = nil, pattern: String? = nil) {
        self.type = type; self.gte = gte; self.lte = lte; self.pattern = pattern
    }
}

/// Content displayed when a trigger fires.
public struct CypienTriggerContent: Codable {
    public let title: String?
    public let body: String?
    public let imageUrl: String?
    public let ctaText: String?
    public let ctaLink: String?

    public init(title: String? = nil, body: String? = nil, imageUrl: String? = nil,
                ctaText: String? = nil, ctaLink: String? = nil) {
        self.title = title; self.body = body; self.imageUrl = imageUrl
        self.ctaText = ctaText; self.ctaLink = ctaLink
    }
}
