import Foundation

/// A location captured for foreground context. It is retained in memory only
/// and is not emitted or logged automatically.
public struct CypienLocationSnapshot: Equatable {
    public let latitude: Double
    public let longitude: Double
    public let accuracyMeters: Double
    public let capturedAt: Date
    public let precision: CypienLocationPrecision

    internal func isValid(
        at now: Date,
        maxAge: TimeInterval,
        maxAccuracyMeters: Double = Double.greatestFiniteMagnitude
    ) -> Bool {
        guard latitude.isFinite, (-90...90).contains(latitude),
              longitude.isFinite, (-180...180).contains(longitude),
              accuracyMeters.isFinite, accuracyMeters >= 0,
              precision != .unavailable,
              maxAge >= 0,
              maxAccuracyMeters.isFinite, maxAccuracyMeters >= 0,
              accuracyMeters <= maxAccuracyMeters else { return false }
        let age = now.timeIntervalSince(capturedAt)
        return age >= 0 && age <= maxAge
    }
}

// MARK: - Screen Track
// Mirror of `PageTrack` in interfaces.ts — adapted for mobile screens

public struct CypienScreenTrack: Codable {
    /// Screen name or route path (e.g. "/product/123", "ProductDetail")
    public let screen: String

    /// Resolved screen type — set by ScreenManager using workspace rules
    public let screenType: CypienScreenType

    /// Optional human-readable screen title
    public let title: String?

    /// Path segments split by "/" — mirrors path_1…path_10 on web
    public let pathSegments: [String]

    /// Query parameters if screen was opened with deep link
    public let queryParams: [String: String]

    public let startTime: TimeInterval    // Unix timestamp ms
    public var endTime: TimeInterval?
    public var sessionTimeMS: TimeInterval?

    /// Screen that was visible before this one (referrer equivalent)
    public let previousScreen: String?

    /// Whether this screen contains a Cypien-personalized product.
    /// Mirror of `isCypienProduct` in web's pageManager.ts.
    /// True if screen path matches any URL in workspace's cypienProductUrls list.
    public internal(set) var isCypienProduct: Bool = false

    internal init(
        screen: String,
        screenType: CypienScreenType,
        title: String?,
        pathSegments: [String],
        queryParams: [String: String],
        startTime: TimeInterval,
        previousScreen: String?,
        isCypienProduct: Bool = false
    ) {
        self.screen = screen
        self.screenType = screenType
        self.title = title
        self.pathSegments = pathSegments
        self.queryParams = queryParams
        self.startTime = startTime
        self.previousScreen = previousScreen
        self.isCypienProduct = isCypienProduct
    }
}

// MARK: - User Session
// Mirror of `UserSession` in interfaces.ts

public struct CypienUserSession: Codable {
    public let sessionId: String
    public let sessionStart: TimeInterval
    public var sessionEnd: TimeInterval?
    public var isNewSession: Bool
    public var sessionSource: CypienSessionSource
    public let timeZone: String?
    public var lastActivityTime: TimeInterval

    // Engagement tracking
    public var engagementTimeMs: Double
    public var lastEngagementEventTime: TimeInterval
    public var engagementEventCount: Int

    // Session metadata
    public var sessionNumber: Int
    public var sessionStartDate: String   // "YYYY-MM-DD" for midnight rollover
}

public enum CypienSessionSource: String, Codable {
    case direct
    case organic
    case paid
    case referral
    case push         // Mobile: opened via push notification
    case deepLink     // Mobile: opened via deep link
}

// MARK: - User Identifier
// Mirror of `UserIndentifier` in interfaces.ts

public struct CypienUserIdentifier: Codable {
    public let userId: String
    public let sessionId: String
    public let brandServiceId: String?
}

// MARK: - Scroll / Swipe Track
// Mobile equivalent of `ScrollTrack` in interfaces.ts

public struct CypienScrollTrack: Codable {
    public let screenName: String
    public var scrollDepthPercent: Double   // max reached in session
    public var totalScrollEvents: Int
    public var scrollMilestones: CypienScrollMilestones
    public var scrollDirection: CypienScrollDirection
}

public struct CypienScrollMilestones: Codable {
    public var percent25: TimeInterval?
    public var percent50: TimeInterval?
    public var percent75: TimeInterval?
    public var percent100: TimeInterval?
}

public enum CypienScrollDirection: String, Codable {
    case up
    case down
}

// MARK: - Touch Event Track
// Mobile equivalent of `MouseEventTrack` — replaces mouse with touch

public struct CypienTouchTrack: Codable {
    public let type: CypienTouchType
    public let x: Float
    public let y: Float
    public let elementId: String?          // accessibilityIdentifier
    public let viewClass: String?          // UIView subclass name
    public let timestamp: TimeInterval

    /// Normalized coordinates (0.0–1.0) relative to screen bounds
    public let normalizedX: Float
    public let normalizedY: Float
}

public enum CypienTouchType: String, Codable {
    case touchMove = "TOUCH_MOVE"
    case touchTap  = "TOUCH_TAP"
}

// MARK: - Device Track
// Mirror of `DeviceTrack` in interfaces.ts — adapted for mobile

public struct CypienDeviceTrack: Codable {
    public let deviceType: CypienDeviceType
    public let model: String              // e.g. "iPhone15,3"
    public let osVersion: String          // e.g. "17.4"
    public let appVersion: String
    public let buildNumber: String
    public let screenWidth: Int
    public let screenHeight: Int
    public let screenScale: Double
    public let language: String
    public let locale: String
    public let timeZone: String
    public let isLowPowerMode: Bool
    public let networkType: CypienNetworkType
}

public enum CypienDeviceType: String, Codable {
    case phone   = "PHONE"
    case tablet  = "TABLET"
    case tv      = "TV"
}

public enum CypienNetworkType: String, Codable {
    case wifi
    case cellular
    case none
    case unknown
}

// MARK: - Segment Data
// Mirror of `SegmentData` in interfaces.ts — identical logic, different input (touches vs mouse)

public struct CypienSegmentData: Codable {
    public var detailOriented: Double     // DETAIL_ORIENTED score
    public var quickScanner: Double       // QUICK_SCANNER score
    public var simpleVisitor: Double      // SIMPLE_VISITOR score
    public var count: Int
    public var confidence: Double
    public var dominantSegment: CypienSegment
    public var overrideSegment: CypienSegment?
    public var overrideEnd: TimeInterval?
}

public enum CypienSegment: String, Codable {
    case detailOriented = "DETAIL_ORIENTED"
    case quickScanner   = "QUICK_SCANNER"
    case simpleVisitor  = "SIMPLE_VISITOR"
}

// MARK: - Pattern Data
// Mirror of `PatternData` in interfaces.ts

public struct CypienPatternData: Codable {
    public var fPattern: Double           // F_PATTERN
    public var zPattern: Double           // Z_PATTERN
    public var layerCakePattern: Double   // LAYER_CAKE_PATTERN
    public var spottedPattern: Double     // SPOTTED_PATTERN
    public var markingPattern: Double     // MARKING_PATTERN
    public var bypassingPattern: Double   // BYPASSING_PATTERN
    public var count: Int
    public var dominantPattern: CypienPattern
    public var confidence: Double
    public var lastUpdated: TimeInterval
}

public enum CypienPattern: String, Codable {
    case fPattern           = "F_PATTERN"
    case zPattern           = "Z_PATTERN"
    case layerCakePattern   = "LAYER_CAKE_PATTERN"
    case spottedPattern     = "SPOTTED_PATTERN"
    case markingPattern     = "MARKING_PATTERN"
    case bypassingPattern   = "BYPASSING_PATTERN"
}

// MARK: - Conversion Track
// Mirror of `ConversionTrack` in interfaces.ts

public struct CypienConversionTrack: Codable {
    public let conversionType: CypienEventType
    public let conversionName: String
    public let productId: String?
    public let quantity: Int?
    public let conversionTimestamp: TimeInterval
    public let extraData: [String: AnyCodable]?
}

// MARK: - E-Commerce Items
// Standard commerce item structure used in conversionManager.ts

public struct CypienItem: Codable {
    public let itemId: String
    public let itemName: String?
    public let itemCategory: String?
    public let itemBrand: String?
    public let price: Double?
    public let quantity: Int?
    public let currency: String?
    public let discount: Double?
    public let index: Int?
    public let itemListName: String?

    public init(
        itemId: String,
        itemName: String? = nil,
        itemCategory: String? = nil,
        itemBrand: String? = nil,
        price: Double? = nil,
        quantity: Int? = nil,
        currency: String? = nil,
        discount: Double? = nil,
        index: Int? = nil,
        itemListName: String? = nil
    ) {
        self.itemId = itemId
        self.itemName = itemName
        self.itemCategory = itemCategory
        self.itemBrand = itemBrand
        self.price = price
        self.quantity = quantity
        self.currency = currency
        self.discount = discount
        self.index = index
        self.itemListName = itemListName
    }
}

// MARK: - AnyCodable helper

/// Wrapper for encoding/decoding `[String: Any]` — used for extraData fields
public struct AnyCodable: Codable {
    public let value: Any

    public init(_ value: Any) {
        self.value = value
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let v = try? container.decode(Bool.self)   { value = v; return }
        if let v = try? container.decode(Int.self)    { value = v; return }
        if let v = try? container.decode(Double.self) { value = v; return }
        if let v = try? container.decode(String.self) { value = v; return }
        if let v = try? container.decode([String: AnyCodable].self) {
            value = v.mapValues { $0.value }; return
        }
        if let v = try? container.decode([AnyCodable].self) {
            value = v.map { $0.value }; return
        }
        value = NSNull()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch value {
        case let v as Bool:   try container.encode(v)
        case let v as Int:    try container.encode(v)
        case let v as Double: try container.encode(v)
        case let v as String: try container.encode(v)
        case let v as [String: Any]:
            try container.encode(v.mapValues { AnyCodable($0) })
        case let v as [Any]:
            try container.encode(v.map { AnyCodable($0) })
        default:
            try container.encodeNil()
        }
    }
}
