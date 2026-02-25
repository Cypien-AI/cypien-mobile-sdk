import Foundation

// MARK: - Root

/// Mobile equivalent of `WorkspacePageSettings` + `WorkspaceConversionSettings` combined.
/// Passed at `initialize()` time — all matching is done client-side on device.
public struct CypienWorkspaceSettings {

    /// Screen type rules — determines what type a screen is based on its path/name
    public let pageSettings: CypienWorkspacePageSettings

    /// Conversion rules — auto-fires GA4 events when screens/elements/forms/network match
    public let conversionSettings: CypienWorkspaceConversionSettings

    public init(
        pageSettings: CypienWorkspacePageSettings,
        conversionSettings: CypienWorkspaceConversionSettings
    ) {
        self.pageSettings = pageSettings
        self.conversionSettings = conversionSettings
    }

    /// Empty settings — used as initial value while remote fetch is in flight.
    public static let empty = CypienWorkspaceSettings(
        pageSettings: CypienWorkspacePageSettings(excludePaths: [], pages: []),
        conversionSettings: CypienWorkspaceConversionSettings()
    )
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
