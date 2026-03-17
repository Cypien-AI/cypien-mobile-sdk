import Foundation

// MARK: - Root

/// Mobile equivalent of `WorkspacePageSettings` + `WorkspaceConversionSettings` combined.
/// Passed at `initialize()` time — all matching is done client-side on device.
public struct CypienWorkspaceSettings {

    /// Screen type rules — determines what type a screen is based on its path/name
    public let pageSettings: CypienWorkspacePageSettings

    /// Conversion rules — auto-fires GA4 events when screens/elements/forms/network match
    public let conversionSettings: CypienWorkspaceConversionSettings

    /// Remote-controlled SDK behavior settings — tunable from dashboard
    public let sdkSettings: CypienSDKSettings

    public init(
        pageSettings: CypienWorkspacePageSettings,
        conversionSettings: CypienWorkspaceConversionSettings,
        sdkSettings: CypienSDKSettings = CypienSDKSettings()
    ) {
        self.pageSettings = pageSettings
        self.conversionSettings = conversionSettings
        self.sdkSettings = sdkSettings
    }

    /// Empty settings — used as initial value while remote fetch is in flight.
    public static let empty = CypienWorkspaceSettings(
        pageSettings: CypienWorkspacePageSettings(excludePaths: [], pages: []),
        conversionSettings: CypienWorkspaceConversionSettings()
    )
}

// MARK: - SDK Remote Settings

/// Remote-controlled SDK behavior settings.
/// All values have sensible defaults. Dashboard overrides are applied on next fetch.
/// This eliminates the need for app updates when changing SDK behavior.
public struct CypienSDKSettings {

    /// Event emission mode: "dual", "ga4_only", "backend_only". Overrides CypienConfig.emitMode
    public let emitMode: String?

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

    /// GA4 custom parameters to send. Add new params without SDK update
    public let ga4CustomParams: [String]

    /// Site search URL parameter names (web SDK)
    public let searchParams: [String]

    /// Maximum touch move events stored per screen
    public let maxTouchMoveEvents: Int

    /// Processor calculation interval in seconds
    public let processorInterval: TimeInterval

    public init(
        emitMode: String? = nil,
        emitInterval: TimeInterval? = nil,
        enabledTrackers: CypienTrackerConfig = CypienTrackerConfig(),
        segmentConfig: CypienSegmentConfig = CypienSegmentConfig(),
        patternConfig: CypienPatternConfig = CypienPatternConfig(),
        bounceRiskThresholds: CypienThresholds = CypienThresholds(low: 0.4, high: 0.7),
        intentThresholds: CypienThresholds = CypienThresholds(low: 0.3, high: 0.6),
        ga4CustomParams: [String] = ["cypien_active", "cypien_segment", "cypien_intent", "cypien_pattern", "cypien_bounce_risk", "cypien_user_id", "cypien_interest", "cypien_variant"],
        searchParams: [String] = ["q", "query", "search", "keyword", "search_term", "k", "s", "term"],
        maxTouchMoveEvents: Int = 2000,
        processorInterval: TimeInterval = 30.0
    ) {
        self.emitMode = emitMode
        self.emitInterval = emitInterval
        self.enabledTrackers = enabledTrackers
        self.segmentConfig = segmentConfig
        self.patternConfig = patternConfig
        self.bounceRiskThresholds = bounceRiskThresholds
        self.intentThresholds = intentThresholds
        self.ga4CustomParams = ga4CustomParams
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

    /// Auto-fire a GA4 event when a screen with matching path is shown
    public let screens: [CypienScreenConversionRule]

    /// Auto-fire a GA4 event when a UI element with matching accessibilityIdentifier is tapped
    public let elements: [CypienElementConversionRule]

    /// Auto-fire a GA4 event when a form with matching identifier is submitted
    public let forms: [CypienFormConversionRule]

    /// Auto-fire a GA4 event when a network request URL matches a pattern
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
    public let type: CypienGA4EventType
    public let path: String
    public let matchType: CypienPathMatchType

    public init(type: CypienGA4EventType, path: String, matchType: CypienPathMatchType = .contains) {
        self.type = type
        self.path = path
        self.matchType = matchType
    }
}

/// Mirror of `WorkspaceConversionSettings.buttons[n]` — uses accessibilityIdentifier instead of xPath
public struct CypienElementConversionRule {
    public let type: CypienGA4EventType
    public let elementId: String       // accessibilityIdentifier / tag

    public init(type: CypienGA4EventType, elementId: String) {
        self.type = type
        self.elementId = elementId
    }
}

/// Mirror of `WorkspaceConversionSettings.forms[n]`
public struct CypienFormConversionRule {
    public let type: CypienGA4EventType
    public let formId: String
    public let name: String?
    public let trackFieldDetails: Bool

    public init(
        type: CypienGA4EventType,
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
    public let type: CypienGA4EventType?
    public let urlPattern: String      // substring or regex pattern to match request URL

    public init(type: CypienGA4EventType? = nil, urlPattern: String) {
        self.type = type
        self.urlPattern = urlPattern
    }
}

// MARK: - GA4 Event Types

/// Mirror of `GA4ConversionTypes` in interfaces.ts
public enum CypienGA4EventType: String, Codable {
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
    // Session
    case session_start
    case first_visit
}
