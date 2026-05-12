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

/// SDK environment — determines which backend endpoints are used.
/// Similar to web's build-time vs runtime: mobile always fetches config at runtime.
public enum CypienEnvironment {
    /// Production — https://client-watch.cypien.ai
    case production
    /// Custom endpoint — for local development or self-hosted backends
    case custom(URL)

    /// Base URL for the environment.
    public var baseURL: URL {
        switch self {
        case .production:
            return URL(string: "https://client-watch.cypien.ai")!
        case .custom(let url):
            return url
        }
    }

    /// Collect base URL — GA4-style event ingest (calculation-engine).
    /// For .custom environments the gateway URL is NOT the collect endpoint —
    /// caller must pass collectBaseURL explicitly to CypienConfig.
    /// Defaults to production calc-engine so local test configs don't accidentally
    /// route collect traffic to the gateway.
    internal var collectBaseURL: URL {
        switch self {
        case .production:
            return URL(string: "https://calculation-engine.cypien.ai/api/v1")!
        case .custom:
            return URL(string: "https://calculation-engine.cypien.ai/api/v1")!
        }
    }

    /// Track/emit endpoint URL — mirrors web's defaultAddress.emit = "/user-watch/register"
    internal var trackURL: URL {
        baseURL.appendingPathComponent("/user-watch/register")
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

    /// API key for authenticating requests. Optional — not enforced yet.
    /// Will be used in a future security phase.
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

    /// Event emission mode. Default: .dual (both GA4 + backend).
    public var emitMode: EmitMode

    /// Optional separate base URL for workspace settings (mobile-settings endpoint).
    /// When set, the SDK fetches WorkspaceSettings from this URL instead of deriving
    /// it from endpointURL. Useful when the settings API is on a different host
    /// than the event tracking endpoint.
    ///
    /// Example: `URL(string: "https://api.cypien.ai")` → fetches from
    /// `https://api.cypien.ai/api/v1/workspace/mobile-settings`
    public var workspaceBaseURL: URL?

    /// Enable the parallel GA4-style `/script/collect` emission path (in addition to
    /// the legacy `/user-watch/register` emitter). Default: true.
    public var collectEnabled: Bool

    /// Base URL for the `/script/collect` ingest endpoint. Default: same host as
    /// `environment.baseURL` (`https://client-watch.cypien.ai` for `.production`).
    /// The SDK appends `/script/collect`.
    public var collectBaseURL: URL

    // MARK: - Init (minimal — just workspaceId)

    /// Initialize with minimal config. Endpoint is determined by environment.
    public init(
        workspaceId: String,
        apiKey: String = "",
        environment: CypienEnvironment = .production,
        workspaceSettings: CypienWorkspaceSettings? = nil,
        debugMode: Bool = false,
        emitInterval: TimeInterval = 15.0,
        autoInterceptNetwork: Bool = false,
        emitMode: EmitMode = .dual,
        workspaceBaseURL: URL? = nil,
        collectEnabled: Bool = true,
        collectBaseURL: URL? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.environment = environment
        self.endpointURL = environment.trackURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
        self.emitMode = emitMode
        self.workspaceBaseURL = workspaceBaseURL
        self.collectEnabled = collectEnabled
        self.collectBaseURL = collectBaseURL ?? environment.collectBaseURL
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
        emitMode: EmitMode = .dual,
        workspaceBaseURL: URL? = nil,
        collectEnabled: Bool = true,
        collectBaseURL: URL? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.environment = .custom(endpointURL)
        self.endpointURL = endpointURL
        self.workspaceSettings = workspaceSettings
        self.debugMode = debugMode
        self.emitInterval = emitInterval
        self.autoInterceptNetwork = autoInterceptNetwork
        self.emitMode = emitMode
        self.workspaceBaseURL = workspaceBaseURL
        self.collectEnabled = collectEnabled
        // Derive from endpoint host when custom — drop the path component
        let derived = collectBaseURL ?? {
            var comps = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false)
            comps?.path = ""
            return comps?.url ?? endpointURL
        }()
        self.collectBaseURL = derived
    }

    /// Returns a copy with the given settings applied (used internally after remote fetch).
    internal func resolved(with settings: CypienWorkspaceSettings) -> CypienConfig {
        var config = CypienConfig(
            workspaceId: workspaceId,
            apiKey: apiKey,
            environment: environment,
            workspaceSettings: settings,
            debugMode: debugMode,
            emitInterval: emitInterval,
            autoInterceptNetwork: autoInterceptNetwork,
            emitMode: emitMode,
            workspaceBaseURL: workspaceBaseURL,
            collectEnabled: collectEnabled,
            collectBaseURL: collectBaseURL
        )
        return config
    }
}
