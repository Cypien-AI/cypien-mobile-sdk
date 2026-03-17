import Foundation

/// Event emission mode — controls where Cypien SDK sends events.
///
/// - `dual`: Send to both Firebase GA4 and Cypien backend (default, safest)
/// - `ga4Only`: Send only to Firebase GA4, skip backend HTTP calls.
///   Falls back to `backendOnly` if Firebase is not available at runtime.
/// - `backendOnly`: Send only to Cypien backend, skip Firebase GA4.
public enum EmitMode {
    case dual
    case ga4Only
    case backendOnly
}

/// Root configuration passed to `CypienSDK.initialize(config:)`.
/// Mobile equivalent of `SCRIPT_CONSTANTS` in the web script.
public struct CypienConfig {

    // MARK: - Required

    /// Workspace identifier — same as workspaceId on server
    public let workspaceId: String

    /// API key for authenticating emit requests
    public let apiKey: String

    /// Endpoint that receives emitted payloads (e.g. "https://api.cypien.io/v1/track").
    /// Also used to fetch workspace settings (screen rules, conversion rules).
    /// Required even in ga4Only mode for settings fetch.
    public let endpointURL: URL

    /// Screen/conversion rules — client-side processed.
    /// Pass `nil` to have the SDK fetch settings from the backend automatically.
    /// Cached settings from the previous launch are used immediately while a fresh
    /// fetch runs in the background (stale-while-revalidate).
    public let workspaceSettings: CypienWorkspaceSettings?

    // MARK: - Optional

    /// Print SDK logs to console. Default: false
    public var debugMode: Bool

    /// Interval in seconds for the Tier-3 periodic emit timer. Default: 15
    public var emitInterval: TimeInterval

    /// Enable automatic network request interception. Default: false
    public var autoInterceptNetwork: Bool

    /// Event emission mode. Default: .dual (both GA4 + backend).
    /// - .dual: Send to both Firebase GA4 and Cypien backend
    /// - .ga4Only: Send only to Firebase GA4 (falls back to .backendOnly if Firebase unavailable)
    /// - .backendOnly: Send only to Cypien backend
    public var emitMode: EmitMode

    // MARK: - Init

    public init(
        workspaceId: String,
        apiKey: String,
        endpointURL: URL,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false,
        emitMode: EmitMode = .dual
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.endpointURL = endpointURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
        self.emitMode = emitMode
    }

    /// Returns a copy with the given settings applied (used internally after remote fetch).
    internal func resolved(with settings: CypienWorkspaceSettings) -> CypienConfig {
        CypienConfig(
            workspaceId: workspaceId,
            apiKey: apiKey,
            endpointURL: endpointURL,
            workspaceSettings: settings,
            debugMode: debugMode,
            emitInterval: emitInterval,
            autoInterceptNetwork: autoInterceptNetwork,
            emitMode: emitMode
        )
    }
}
