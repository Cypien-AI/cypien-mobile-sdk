package io.cypien.sdk.core

/** A foreground location snapshot retained in memory and never emitted automatically. */
data class CypienLocationSnapshot(
    val latitude: Double,
    val longitude: Double,
    val accuracyMeters: Double,
    val capturedAt: Long,
    val precision: CypienLocationPrecision
) {
    internal fun isValid(
        now: Long,
        maxAgeMillis: Long,
        maxAccuracyMeters: Double = Double.MAX_VALUE
    ): Boolean {
        val age = now - capturedAt
        return latitude.isFinite() && latitude in -90.0..90.0 &&
            longitude.isFinite() && longitude in -180.0..180.0 &&
            accuracyMeters.isFinite() && accuracyMeters >= 0.0 &&
            precision != CypienLocationPrecision.UNAVAILABLE &&
            maxAgeMillis >= 0 && age in 0..maxAgeMillis &&
            maxAccuracyMeters.isFinite() && maxAccuracyMeters >= 0.0 &&
            accuracyMeters <= maxAccuracyMeters
    }
}

// ── Screen Track ──────────────────────────────────────────────────────────────

data class CypienScreenTrack(
    val screen:        String,
    val screenType:    CypienScreenType,
    val title:         String?,
    val pathSegments:  List<String>,
    val queryParams:   Map<String, String>,
    val startTime:     Long,                 // unix ms
    var endTime:       Long?     = null,
    var sessionTimeMs: Long?     = null,
    val previousScreen: String?  = null
)

// ── User Session ──────────────────────────────────────────────────────────────

data class CypienUserSession(
    val sessionId:           String,
    val sessionStart:        Long,
    var sessionEnd:          Long?   = null,
    var isNewSession:        Boolean = true,
    var sessionSource:       CypienSessionSource = CypienSessionSource.DIRECT,
    val timeZone:            String?,
    var lastActivityTime:    Long,
    var engagementTimeMs:    Double  = 0.0,
    var lastEngagementTime:  Long,
    var engagementEventCount: Int    = 0,
    var sessionNumber:       Int     = 1,
    var sessionStartDate:    String  = ""    // "YYYY-MM-DD"
)

enum class CypienSessionSource {
    DIRECT, ORGANIC, PAID, REFERRAL, PUSH, DEEP_LINK
}

// ── Touch Track ───────────────────────────────────────────────────────────────

data class CypienTouchTrack(
    val type:        CypienTouchType,
    val x:           Float,
    val y:           Float,
    val elementId:   String?,
    val viewClass:   String?,
    val timestamp:   Long,          // unix ms
    val normalizedX: Float,
    val normalizedY: Float
)

enum class CypienTouchType { TOUCH_MOVE, TOUCH_TAP }

// ── Scroll Track ──────────────────────────────────────────────────────────────

data class CypienScrollTrack(
    val screenName:          String,
    var scrollDepthPercent:  Double = 0.0,
    var totalScrollEvents:   Int    = 0,
    var scrollMilestones:    CypienScrollMilestones = CypienScrollMilestones(),
    var scrollDirection:     CypienScrollDirection  = CypienScrollDirection.DOWN
)

data class CypienScrollMilestones(
    var percent25:  Long? = null,
    var percent50:  Long? = null,
    var percent75:  Long? = null,
    var percent100: Long? = null
)

enum class CypienScrollDirection { UP, DOWN }

// ── Device Track ──────────────────────────────────────────────────────────────

data class CypienDeviceTrack(
    val deviceType:     CypienDeviceType,
    val model:          String,
    val osVersion:      String,
    val appVersion:     String,
    val buildNumber:    String,
    val screenWidth:    Int,
    val screenHeight:   Int,
    val screenDensity:  Float,
    val language:       String,
    val locale:         String,
    val timeZone:       String,
    val networkType:    CypienNetworkType
)

enum class CypienDeviceType { PHONE, TABLET, TV }
enum class CypienNetworkType { WIFI, CELLULAR, NONE, UNKNOWN }

// ── Segment Data ──────────────────────────────────────────────────────────────

data class CypienSegmentData(
    var detailOriented:    Double = 0.0,
    var quickScanner:      Double = 0.0,
    var simpleVisitor:     Double = 0.0,
    var count:             Int    = 0,
    var confidence:        Double = 0.0,
    var dominantSegment:   CypienSegment = CypienSegment.SIMPLE_VISITOR,
    var overrideSegment:   CypienSegment? = null,
    var overrideEnd:       Long?          = null
)

enum class CypienSegment(val value: String) {
    DETAIL_ORIENTED("DETAIL_ORIENTED"),
    QUICK_SCANNER("QUICK_SCANNER"),
    SIMPLE_VISITOR("SIMPLE_VISITOR")
}

// ── Pattern Data ──────────────────────────────────────────────────────────────

data class CypienPatternData(
    var fPattern:          Double = 0.0,
    var zPattern:          Double = 0.0,
    var layerCakePattern:  Double = 0.0,
    var spottedPattern:    Double = 0.0,
    var markingPattern:    Double = 0.0,
    var bypassingPattern:  Double = 0.0,
    var count:             Int    = 0,
    var dominantPattern:   CypienPattern = CypienPattern.F_PATTERN,
    var confidence:        Double = 0.0,
    var lastUpdated:       Long   = 0L
)

enum class CypienPattern(val value: String) {
    F_PATTERN("F_PATTERN"),
    Z_PATTERN("Z_PATTERN"),
    LAYER_CAKE_PATTERN("LAYER_CAKE_PATTERN"),
    SPOTTED_PATTERN("SPOTTED_PATTERN"),
    MARKING_PATTERN("MARKING_PATTERN"),
    BYPASSING_PATTERN("BYPASSING_PATTERN")
}

// ── Commerce Item ─────────────────────────────────────────────────────────────

data class CypienItem(
    val itemId:       String,
    val itemName:     String?  = null,
    val itemCategory: String?  = null,
    val itemBrand:    String?  = null,
    val price:        Double?  = null,
    val quantity:     Int?     = null,
    val currency:     String?  = null,
    val discount:     Double?  = null,
    val index:        Int?     = null,
    val itemListName: String?  = null
) {
    fun toMap(): Map<String, Any> = buildMap {
        put("item_id", itemId)
        itemName?.let     { put("item_name", it) }
        itemCategory?.let { put("item_category", it) }
        itemBrand?.let    { put("item_brand", it) }
        price?.let        { put("price", it) }
        quantity?.let     { put("quantity", it) }
        currency?.let     { put("currency", it) }
        discount?.let     { put("discount", it) }
        index?.let        { put("index", it) }
        itemListName?.let { put("item_list_name", it) }
    }
}
