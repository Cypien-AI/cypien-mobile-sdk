package io.cypien.sdk.core

/**
 * Root workspace settings — Android mirror of iOS `CypienWorkspaceSettings`.
 * Also serves as the mobile remote config — the full equivalent of web's `SCRIPT_CONSTANTS`.
 * Fetched from `GET /script/workspace/mobile-settings` and cached locally.
 */
data class CypienWorkspaceSettings(
    val pageSettings: CypienWorkspacePageSettings,
    val conversionSettings: CypienWorkspaceConversionSettings,
    val sdkSettings: CypienSDKSettings = CypienSDKSettings(),
    // Phase 2: Content & Interest
    val contentSettings: CypienMobileContentSettings = CypienMobileContentSettings(),
    val interestHierarchy: CypienInterestHierarchy? = null,
    val interestDetectRules: List<CypienInterestDetectRule> = emptyList(),
    // Phase 3: A/B Test & Dynamic Content
    val abTests: List<CypienABTestConfig> = emptyList(),
    val dynamicContents: List<CypienDynamicContentRule> = emptyList(),
    val dynamicListings: List<CypienDynamicListing> = emptyList(),
    val dynamicImages: List<CypienDynamicImageRule> = emptyList(),
    // Phase 4: Triggers & Overrides
    val overrides: List<CypienUTMOverrideRule> = emptyList(),
    val triggers: List<CypienTriggerConfig> = emptyList(),
    val moduleSettings: Map<String, Boolean> = emptyMap(),
    /** Product URLs with Cypien personalization — mirrors web's cypienProductUrls */
    val cypienProductUrls: List<String> = emptyList(),
    /** Workspace space identifier from backend (used by description endpoint resolution) */
    val workspaceSpace: String? = null,
    /** Versioned telemetry controls published by the workspace dashboard. */
    val mobileSettings: CypienMobileTelemetrySettings = CypienMobileTelemetrySettings(),
    /** Geo-zones published by the workspace dashboard for location context. */
    val geoZones: List<CypienGeoZone> = emptyList(),
    /** Remote kill-switch, per-module toggles, version blocking, sampling, and OTA bridge override. */
    val remoteConfig: CypienRemoteConfig = CypienRemoteConfig()
) {
    companion object {
        /** Empty settings — used as initial value while remote fetch is in flight. */
        val empty = CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
            conversionSettings = CypienWorkspaceConversionSettings()
        )
    }

    /** Check if a feature module is enabled (defaults to false if not specified) */
    fun isModuleEnabled(module: String): Boolean = moduleSettings[module] ?: false
}

enum class CypienGeoTransition(val eventName: String) {
    ENTER("geo_enter"),
    EXIT("geo_exit")
}

/** A validated circular geo-zone delivered by remote workspace settings. */
data class CypienGeoZone(
    val zoneId: String,
    val name: String,
    val latitude: Double,
    val longitude: Double,
    val radiusMeters: Double,
    val priority: Int = 0,
    val transitions: Set<CypienGeoTransition> = setOf(CypienGeoTransition.ENTER, CypienGeoTransition.EXIT),
    val enabled: Boolean = true
) {
    init {
        require(zoneId.isNotEmpty() && name.isNotEmpty())
        require(latitude.isFinite() && latitude in -90.0..90.0)
        require(longitude.isFinite() && longitude in -180.0..180.0)
        require(radiusMeters.isFinite() && radiusMeters > 0.0 && radiusMeters <= Float.MAX_VALUE)
        require(transitions.isNotEmpty())
    }
}

/** Versioned remote controls for collection and automatic lifecycle events. */
data class CypienMobileTelemetrySettings(
    val revision: Int = 0,
    val checksum: String = "",
    val expiresAt: Long? = null,
    val telemetryEnabled: Boolean = true,
    val locationEnabled: Boolean = true,
    val automaticEvents: Map<String, Boolean> = defaultAutomaticEvents
) {
    companion object {
        val defaultAutomaticEvents = linkedMapOf(
            "app_first_open" to true,
            "session_start" to true,
            "app_foreground" to true,
            "app_background" to true,
            "screen_view" to true,
            "sdk_initialized" to true
        )
    }

    fun isAutomaticEventEnabled(event: String): Boolean {
        val key = when (event) {
            "first_visit" -> "app_first_open"
            "cypien_screen_view" -> "screen_view"
            else -> event
        }
        return automaticEvents[key] ?: true
    }
}

// ── SDK Remote Settings (overridable from dashboard) ─────────────────────────

/**
 * Remote-controlled SDK behavior settings.
 * All values have sensible defaults. Dashboard overrides are applied on next fetch.
 * This eliminates the need for app updates when changing SDK behavior.
 */
data class CypienSDKSettings(
    /** Periodic emit interval in seconds. Overrides CypienConfig.emitInterval */
    val emitInterval: Long? = null,

    /** Which trackers are enabled */
    val enabledTrackers: CypienTrackerConfig = CypienTrackerConfig(),

    /** Segment classification thresholds */
    val segmentConfig: CypienSegmentConfig = CypienSegmentConfig(),

    /** Pattern detection weights */
    val patternConfig: CypienPatternConfig = CypienPatternConfig(),

    /** Bounce risk thresholds (0.0 - 1.0) */
    val bounceRiskThresholds: CypienThresholds = CypienThresholds(low = 0.4, high = 0.7),

    /** Conversion intent thresholds (0.0 - 1.0) */
    val intentThresholds: CypienThresholds = CypienThresholds(low = 0.3, high = 0.6),

    /** Site search URL parameter names (web SDK) */
    val searchParams: List<String> = listOf("q", "query", "search", "keyword", "search_term", "k", "s", "term"),

    /** Maximum touch move events stored per screen. Default: 2000 */
    val maxTouchMoveEvents: Int = 2000,

    /** Processor calculation interval in seconds. Default: 30 */
    val processorInterval: Long = 30L
)

/** Controls which trackers are active — toggle from dashboard */
data class CypienTrackerConfig(
    val touch: Boolean = true,
    val scroll: Boolean = true,
    val form: Boolean = true,
    val error: Boolean = true,
    val network: Boolean = false,
    val device: Boolean = true
)

/** Segment classification config — tunable from dashboard */
data class CypienSegmentConfig(
    /** Minimum session duration (ms) for Detail Oriented classification */
    val detailOrientedMinDuration: Long = 120_000L,
    /** Maximum pages per minute for Quick Scanner threshold */
    val quickScannerMaxPagesPerMin: Double = 4.0,
    /** Decay factor for weighted moving average (0.0 - 1.0) */
    val decayFactor: Double = 0.85,
    /** Minimum confidence to report dominant segment */
    val minConfidence: Double = 0.3
)

/** Pattern detection config — tunable from dashboard */
data class CypienPatternConfig(
    /** Decay factor for pattern score moving average */
    val decayFactor: Double = 0.85,
    /** Minimum confidence to report dominant pattern */
    val minConfidence: Double = 0.3,
    /** Target point count for adaptive touch aggregation */
    val adaptiveTargetSize: Int = 100
)

/** Generic low/high thresholds for bucketing scores into low/medium/high */
data class CypienThresholds(
    val low: Double = 0.3,
    val high: Double = 0.7
)

// ── Page settings ─────────────────────────────────────────────────────────────

data class CypienWorkspacePageSettings(
    val excludePaths: List<String> = emptyList(),
    val pages: List<CypienPageRule>
)

data class CypienPageRule(
    val path: String,
    val matchType: CypienPathMatchType = CypienPathMatchType.CONTAINS,
    val type: CypienScreenType
)

enum class CypienPathMatchType {
    CONTAINS, EXACT, STARTS_WITH, ENDS_WITH, REGEX
}

enum class CypienScreenType {
    DETAIL, LIST, CART, CHECKOUT, SEARCH, HOME, FORM, OTHER
}

// ── Conversion settings ───────────────────────────────────────────────────────

data class CypienWorkspaceConversionSettings(
    val screens:         List<CypienScreenConversionRule>  = emptyList(),
    val elements:        List<CypienElementConversionRule> = emptyList(),
    val forms:           List<CypienFormConversionRule>    = emptyList(),
    val networkPatterns: List<CypienNetworkConversionRule> = emptyList()
)

data class CypienScreenConversionRule(
    val type:      CypienEventType,
    val path:      String,
    val matchType: CypienPathMatchType = CypienPathMatchType.CONTAINS
)

data class CypienElementConversionRule(
    val type:      CypienEventType,
    val elementId: String   // View tag / contentDescription
)

data class CypienFormConversionRule(
    val type:             CypienEventType,
    val formId:           String,
    val name:             String?  = null,
    val trackFieldDetails: Boolean = false
)

data class CypienNetworkConversionRule(
    val type:       CypienEventType? = null,
    val urlPattern: String
)

// ── Standard event types ─────────────────────────────────────────────────────

enum class CypienEventType(val value: String) {
    PAGE_VIEW("page_view"),
    VIEW_ITEM("view_item"),
    VIEW_ITEM_LIST("view_item_list"),
    SELECT_ITEM("select_item"),
    ADD_TO_CART("add_to_cart"),
    REMOVE_FROM_CART("remove_from_cart"),
    VIEW_CART("view_cart"),
    BEGIN_CHECKOUT("begin_checkout"),
    ADD_PAYMENT_INFO("add_payment_info"),
    ADD_SHIPPING_INFO("add_shipping_info"),
    ADD_TO_WISHLIST("add_to_wishlist"),
    PURCHASE("purchase"),
    SIGN_UP("sign_up"),
    LOGIN("login"),
    SEARCH("search"),
    SHARE("share"),
    GENERATE_LEAD("generate_lead"),
    FORM_START("form_start"),
    FORM_INPUT_FILL("form_input_fill"),
    FORM_SUBMIT("form_submit"),
    SCREEN_VIEW("screen_view"),
    ELEMENT_TAP("element_tap"),
    SESSION_START("session_start"),
    FIRST_VISIT("first_visit")
}

// ── Content Settings (Phase 2) ──────────────────────────────────────────────

/** Mobile content slot definitions — replaces web's XPath-based contentSettings. */
data class CypienMobileContentSettings(
    val descriptionEnabled: Boolean = false,
    val slots: Map<String, CypienContentSlotConfig> = emptyMap()
)

/** Configuration for a single content slot. */
data class CypienContentSlotConfig(
    /** Content type: "description", "dynamic_image", "dynamic_content" */
    val type: String,
    /** Which screen types this slot applies to */
    val screenTypes: List<String> = emptyList(),
    /** Whether SDK should auto-fetch content when the screen is tracked */
    val autoFetch: Boolean = true
)

// ── Interest Hierarchy (Phase 2) ────────────────────────────────────────────

/** Interest parent-child hierarchy — mirrors web's `SCRIPT_CONSTANTS.interestHierarchy`. */
data class CypienInterestHierarchy(
    val interests: List<CypienInterestNode> = emptyList(),
    val tracking: Map<String, Boolean> = emptyMap(),
    val defaults: Map<String, String?> = emptyMap()
)

/** A single node in the interest hierarchy tree. */
data class CypienInterestNode(
    val id: String,
    val secondId: String? = null,
    val name: String,
    val parentId: String? = null,
    val priority: Int = 0
)

// ── Interest Detect Rules (Phase 2) ─────────────────────────────────────────

/** Rule for manual interest detection via `CypienSDK.interestDetect()`. */
data class CypienInterestDetectRule(
    val source: String,
    val userType: String,
    val trigger: String,
    val interestId: String,
    val interestName: String
)

// ── A/B Test Config (Phase 3) ───────────────────────────────────────────────

/** A/B test definition — mirrors web's `SCRIPT_CONSTANTS.abTest[n]`. */
data class CypienABTestConfig(
    val uid: String,
    val name: String,
    val type: String,
    val days: Int = 30,
    val fromInterest: String = "",
    val toInterest: String = "",
    val fromSegment: String = "",
    val toSegment: String = "",
    val productSku: List<String> = emptyList(),
    val percent: Double = 50.0
)

// ── Dynamic Content Rules (Phase 3) ─────────────────────────────────────────

/** Dynamic content rule — slot-based equivalent of web's `SCRIPT_CONSTANTS.dynamicContents[n]`. */
data class CypienDynamicContentRule(
    val uid: String,
    val action: String,
    val slotTag: String,
    val conditions: CypienDynamicConditions? = null,
    val content: CypienDynamicContentPayload? = null,
    val interestId: String? = null,
    val segmentId: String? = null,
    val abTestId: String? = null
)

data class CypienDynamicConditions(
    val screenContains: String? = null,
    val screenEquals: String? = null,
    val sessionTimeGte: Double? = null,
    val sessionTimeLte: Double? = null,
    val scrollDepthGte: Double? = null,
    val inactivityMs: Double? = null,
    val rageTapCount: Int? = null
)

data class CypienDynamicContentPayload(
    val type: String,
    val url: String? = null,
    val text: String? = null,
    val link: String? = null
)

/** A published dynamic listing. Render [html] in a WebView or map it to a native component. */
data class CypienDynamicListing(
    val uid: String,
    val html: String,
    val templateType: String? = null,
    val pageTitle: String? = null,
    val segmentId: String? = null,
    val audience: CypienDynamicListingAudience? = null,
    val conditions: CypienDynamicConditions? = null,
    val isMobileEnabled: Boolean = true
)

data class CypienDynamicListingAudience(
    val segmentIds: List<String> = emptyList(),
    val mode: String = "include",
    val allSegments: Boolean = false
)

// ── Dynamic Image Rules (Phase 3) ───────────────────────────────────────────

/** Dynamic image replacement rule — uses slot tags instead of XPath selectors. */
data class CypienDynamicImageRule(
    val id: Int,
    val name: String,
    val slotTag: String,
    val screenPattern: String = "",
    val abTestIds: List<String> = emptyList()
)

// ── UTM Override Rules (Phase 4) ────────────────────────────────────────────

/** UTM override rule — applies segment/interest override when deep link params match. */
data class CypienUTMOverrideRule(
    val uid: String,
    val segment: String? = null,
    val interest: String? = null,
    val type: String,
    val keys: Map<String, String>
)

// ── Trigger Config (Phase 4) ────────────────────────────────────────────────

/** Trigger definition — popup, banner, toast, ghost div, bottom sheet. */
data class CypienTriggerConfig(
    val uid: String,
    val type: String,
    val conditions: List<CypienTriggerCondition> = emptyList(),
    val content: CypienTriggerContent,
    val maxShowCount: Int = 1,
    val cooldownHours: Int = 24
)

data class CypienTriggerCondition(
    val type: String,
    val gte: Double? = null,
    val lte: Double? = null,
    val pattern: String? = null
)

data class CypienTriggerContent(
    val title: String? = null,
    val body: String? = null,
    val imageUrl: String? = null,
    val ctaText: String? = null,
    val ctaLink: String? = null
)
