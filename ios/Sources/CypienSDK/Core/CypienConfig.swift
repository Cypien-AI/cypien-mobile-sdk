import Foundation

/// Root configuration passed to `CypienSDK.initialize(config:)`.
/// Mobile equivalent of `SCRIPT_CONSTANTS` in the web script.
public struct CypienConfig {

    // MARK: - Required

    /// Workspace identifier — same as workspaceId on server
    public let workspaceId: String

    /// API key for authenticating emit requests
    public let apiKey: String

    /// Endpoint that receives emitted payloads (e.g. "https://api.cypien.io/v1/track")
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

    // MARK: - Init

    public init(
        workspaceId: String,
        apiKey: String,
        endpointURL: URL,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.endpointURL = endpointURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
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
            autoInterceptNetwork: autoInterceptNetwork
        )
    }
}
