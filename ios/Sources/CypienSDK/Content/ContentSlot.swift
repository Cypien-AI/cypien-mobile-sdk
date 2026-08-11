import Foundation

// MARK: - Content Result Types

/// Result of a content fetch operation.
/// Delivered via callback to the developer.
public enum CypienContentResult: Sendable {
    /// Text content (description — typically markdown-formatted)
    case description(text: String)

    /// Image content with optional click-through link
    case image(url: URL, link: URL?)

    /// No content available for this slot
    case empty

    /// Fetch failed
    case error(CypienContentError)
}

/// Errors specific to content fetching.
public enum CypienContentError: Error, LocalizedError, Sendable {
    case notInitialized
    case noInterestAvailable
    case noSegmentAvailable
    case networkError(String)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .notInitialized:        return "SDK not initialized"
        case .noInterestAvailable:   return "No interest data available"
        case .noSegmentAvailable:    return "No segment data available"
        case .networkError(let msg): return "Network error: \(msg)"
        case .invalidResponse:       return "Invalid server response"
        }
    }
}

/// Image fetch request — mobile equivalent of web's dynamic image POST body.
/// Uses `slotTag` instead of web's `xPath`.
public struct CypienImageRequest {
    public let tag: String
    public let interest: String
    public let platform: String    // "ios" or "android"

    public init(tag: String, interest: String, platform: String = "ios") {
        self.tag = tag
        self.interest = interest
        self.platform = platform
    }
}
