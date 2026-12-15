import Foundation

/// SDK environment — determines which backend endpoints are used.
/// Similar to web's build-time vs runtime: mobile always fetches config at runtime.
public enum CypienEnvironment {
    /// Production — https://gateway.cypien.ai
    case production
    /// Custom endpoint — for local development or self-hosted backends
    case custom(URL)

    /// Base URL for the environment.
    public var baseURL: URL {
        switch self {
        case .production:
            return URL(string: "https://gateway.cypien.ai")!
        case .custom(let url):
            return url
        }
    }

    /// Track/emit endpoint URL — the public gateway SDK v1 collect route.
    internal var trackURL: URL {
        baseURL.appendingPathComponent("sdk/v1/collect")
    }

    /// Human-readable description.
    internal static var description: String {
        #if DEBUG
        return "debug"
        #else
        return "release"
        #endif
    }
}

/// Root configuration passed to `CypienSDK.initialize(config:)`.
///
/// Minimal setup — only `workspaceId` and `apiKey` are required.
/// All workspace rules (pages, conversion, content, A/B tests, overrides, triggers)
/// are fetched from the backend automatically at runtime — no app update needed.
///
/// This mirrors the web's `prebuild.script.service.ts` approach but at runtime:
/// - Web: Core builds `SCRIPT_CONSTANTS` and bakes it into a JS bundle per workspace
/// - Mobile: SDK fetches the same data via API on every app launch (stale-while-revalidate)
///
/// Usage:
/// ```swift
/// Cypien.shared.initialize(config: CypienConfig(
///     workspaceId: "5"
/// ))
/// ```
public struct CypienConfig {

    // MARK: - Required

    /// Workspace identifier — same as `id` in web's `SCRIPT_CONSTANTS`.
    /// Get this from the Cypien dashboard.
    public let workspaceId: String

    // MARK: - Optional (future use)

    /// API key for authenticating production SDK requests.
    /// The empty default remains only for local/offline compatibility.
    public let apiKey: String

    // MARK: - Optional

    /// Backend environment. Default: `.production`.
    /// Determines which endpoint the SDK talks to. Developer doesn't need to enter a URL.
    public var environment: CypienEnvironment

    /// Endpoint URL — derived from `environment`. Can be overridden for backwards compatibility.
    /// If not provided, uses `environment.trackURL`.
    public let endpointURL: URL

    /// Pre-loaded workspace settings. Pass `nil` (default) to have the SDK fetch from backend.
    /// Cached settings from the previous launch are used immediately while a fresh
    /// fetch runs in the background (stale-while-revalidate).
    public let workspaceSettings: CypienWorkspaceSettings?

    /// Print SDK logs to console. Default: false
    public var debugMode: Bool

    /// Interval in seconds for the periodic emit timer. Default: 15
    public var emitInterval: TimeInterval

    /// Enable automatic network request interception. Default: false
    public var autoInterceptNetwork: Bool

    /// Require OS location permission before any telemetry starts. Default: false
    public var requireLocationPermissionForTracking: Bool

    /// Optional separate base URL for workspace settings (mobile-settings endpoint).
    /// When set, the SDK fetches WorkspaceSettings from this URL instead of deriving
    /// it from endpointURL. Useful when the settings API is on a different host
    /// than the event tracking endpoint.
    ///
    /// Example: `URL(string: "https://api.cypien.ai")` → fetches from
    /// `https://api.cypien.ai/api/v1/workspace/mobile-settings`
    public var workspaceBaseURL: URL?

    // MARK: - Init (minimal — just workspaceId)

    /// Initialize with integer workspace ID.
    public init(
        workspaceId: Int,
        apiKey: String = "",
        environment: CypienEnvironment = .production,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false,
        workspaceBaseURL: URL? = nil,
        requireLocationPermissionForTracking: Bool = false
    ) {
        self.init(
            workspaceId: String(workspaceId),
            apiKey: apiKey,
            environment: environment,
            workspaceSettings: workspaceSettings,
            debugMode: debugMode,
            emitInterval: emitInterval,
            autoInterceptNetwork: autoInterceptNetwork,
            workspaceBaseURL: workspaceBaseURL,
            requireLocationPermissionForTracking: requireLocationPermissionForTracking
        )
    }

    /// Initialize with minimal config. Endpoint is determined by environment.
    public init(
        workspaceId: String,
        apiKey: String = "",
        environment: CypienEnvironment = .production,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false,
        workspaceBaseURL: URL? = nil,
        requireLocationPermissionForTracking: Bool = false
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.environment = environment
        self.endpointURL = environment.trackURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
        self.workspaceBaseURL = workspaceBaseURL
        self.requireLocationPermissionForTracking = requireLocationPermissionForTracking
    }

    /// Initialize with explicit endpoint URL (backwards compatible).
    public init(
        workspaceId: String,
        apiKey: String = "",
        endpointURL: URL,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false,
        workspaceBaseURL: URL? = nil,
        requireLocationPermissionForTracking: Bool = false
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.environment = .custom(endpointURL)
        self.endpointURL = endpointURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
        self.workspaceBaseURL = workspaceBaseURL
        self.requireLocationPermissionForTracking = requireLocationPermissionForTracking
    }

    /// Returns a copy with the given settings applied (used internally after remote fetch).
    internal func resolved(with settings: CypienWorkspaceSettings) -> CypienConfig {
        let config = CypienConfig(
            workspaceId: workspaceId,
            apiKey: apiKey,
            environment: environment,
            workspaceSettings: settings,
            debugMode: debugMode,
            emitInterval: emitInterval,
            autoInterceptNetwork: autoInterceptNetwork,
            workspaceBaseURL: workspaceBaseURL,
            requireLocationPermissionForTracking: requireLocationPermissionForTracking
        )
        return config
    }
}
