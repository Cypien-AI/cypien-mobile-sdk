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

    /// All screen/conversion/content rules — client-side processed, no runtime server call
    public let workspaceSettings: CypienWorkspaceSettings

    // MARK: - Optional

    /// Print SDK logs to console. Default: false
    public var debugMode: Bool

    /// Interval in seconds for the Tier-3 periodic emit timer. Default: 15
    public var emitInterval: TimeInterval

    // MARK: - Init

    public init(
        workspaceId: String,
        apiKey: String,
        endpointURL: URL,
        workspaceSettings: CypienWorkspaceSettings,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.endpointURL = endpointURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
    }
}
