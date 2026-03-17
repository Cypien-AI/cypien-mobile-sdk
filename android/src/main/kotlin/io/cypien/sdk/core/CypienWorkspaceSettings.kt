package io.cypien.sdk.core

/** Root workspace settings — Android mirror of iOS `CypienWorkspaceSettings` */
data class CypienWorkspaceSettings(
    val pageSettings: CypienWorkspacePageSettings,
    val conversionSettings: CypienWorkspaceConversionSettings,
    val sdkSettings: CypienSDKSettings = CypienSDKSettings()
) {
    companion object {
        /** Empty settings — used as initial value while remote fetch is in flight. */
        val empty = CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
            conversionSettings = CypienWorkspaceConversionSettings()
        )
    }
}

// ── SDK Remote Settings (overridable from dashboard) ─────────────────────────

/**
 * Remote-controlled SDK behavior settings.
 * All values have sensible defaults. Dashboard overrides are applied on next fetch.
 * This eliminates the need for app updates when changing SDK behavior.
 */
data class CypienSDKSettings(
    /** Event emission mode: "dual", "ga4_only", "backend_only". Overrides CypienConfig.emitMode */
    val emitMode: String? = null,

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

    /** GA4 custom parameters to send. Add new params without SDK update */
    val ga4CustomParams: List<String> = listOf(
        "cypien_active", "cypien_segment", "cypien_intent", "cypien_pattern",
        "cypien_bounce_risk", "cypien_user_id", "cypien_interest", "cypien_variant"
    ),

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
    val type:      CypienGA4EventType,
    val path:      String,
    val matchType: CypienPathMatchType = CypienPathMatchType.CONTAINS
)

data class CypienElementConversionRule(
    val type:      CypienGA4EventType,
    val elementId: String   // View tag / contentDescription
)

data class CypienFormConversionRule(
    val type:             CypienGA4EventType,
    val formId:           String,
    val name:             String?  = null,
    val trackFieldDetails: Boolean = false
)

data class CypienNetworkConversionRule(
    val type:       CypienGA4EventType? = null,
    val urlPattern: String
)

// ── GA4 event types ───────────────────────────────────────────────────────────

enum class CypienGA4EventType(val value: String) {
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
    PURCHASE("purchase"),
    SIGN_UP("sign_up"),
    LOGIN("login"),
    SEARCH("search"),
    SHARE("share"),
    GENERATE_LEAD("generate_lead"),
    FORM_START("form_start"),
    FORM_INPUT_FILL("form_input_fill"),
    FORM_SUBMIT("form_submit"),
    SESSION_START("session_start"),
    FIRST_VISIT("first_visit")
}
