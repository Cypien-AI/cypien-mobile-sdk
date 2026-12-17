import Foundation
import CryptoKit

/// Fetches and caches `CypienWorkspaceSettings` from the Cypien backend.
///
/// Mobile fetches settings at runtime — mirrors the build-time injection used
/// by the web SDK (`SCRIPT_CONSTANTS` in `prebuild/constants.ts`).
///
/// Endpoint: `GET {baseURL}/script/workspace/mobile-settings?workspaceId=...`
///   Returns ALL settings in one response (content, interest hierarchy, A/B tests, etc.)
///
/// Cache: UserDefaults, TTL 1 hour. Cached value is used immediately on next launch
/// while a fresh fetch runs in background (stale-while-revalidate).
public final class WorkspaceSettingsFetcher {

    private static let cacheTTL: TimeInterval = 3600 // 1 hour

    static func cacheDataKey(for workspaceId: String) -> String { "cypien_ws_settings_v4_\(workspaceId)" }
    static func cacheTTLKey(for workspaceId: String) -> String { "cypien_ws_settings_ttl_v4_\(workspaceId)" }
    static func cacheETagKey(for workspaceId: String) -> String { "cypien_ws_settings_etag_v4_\(workspaceId)" }

    struct Load {
        let initial: CypienWorkspaceSettings
        let telemetryResolved: Bool
        private let refreshOperation: (() async -> CypienWorkspaceSettings?)?
        private let installFreshSettings: (CypienWorkspaceSettings) async -> Void

        fileprivate init(
            initial: CypienWorkspaceSettings,
            telemetryResolved: Bool,
            refreshOperation: (() async -> CypienWorkspaceSettings?)?,
            installFreshSettings: @escaping (CypienWorkspaceSettings) async -> Void
        ) {
            self.initial = initial
            self.telemetryResolved = telemetryResolved
            self.refreshOperation = refreshOperation
            self.installFreshSettings = installFreshSettings
        }

        func refresh() async -> CypienWorkspaceSettings? {
            guard let fresh = await refreshOperation?() else { return nil }
            await installFreshSettings(fresh)
            return fresh
        }
    }

    enum EndpointResult {
        case success(CypienWorkspaceSettings, Data, String? = nil)
        case notModified
        case unauthorized
        case unavailable
    }

    private let workspaceId: String
    private let apiKey: String
    private let baseURL: URL                    // e.g. https://client-watch.cypien.ai
    private let defaults: UserDefaults?
    private let debugMode: Bool
    private let sdkVersion: String
    private let appVersion: String
    private let deviceId: String
    private let diagnostics: CypienDiagnostics?
    private let now: () -> TimeInterval
    private let endpointLoader: ((String) async -> EndpointResult)?

    public init(
        workspaceId: String,
        endpointURL: URL,
        workspaceBaseURL: URL? = nil,
        apiKey: String = "",
        debugMode: Bool = false,
        sdkVersion: String = CypienWebViewBridge.sdkVersion,
        appVersion: String = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "unknown",
        deviceId: String = "",
        diagnostics: CypienDiagnostics? = nil
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        let sourceURL = workspaceBaseURL ?? endpointURL
        var comps = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        comps?.path  = ""
        comps?.query = nil
        self.baseURL = comps?.url ?? sourceURL
        self.defaults = UserDefaults(suiteName: "io.cypien.sdk")
        self.debugMode = debugMode
        self.sdkVersion = sdkVersion
        self.appVersion = appVersion
        self.deviceId = deviceId
        self.diagnostics = diagnostics
        self.now = { Date().timeIntervalSince1970 }
        self.endpointLoader = nil
    }

    init(
        workspaceId: String,
        baseURL: URL,
        apiKey: String = "",
        defaults: UserDefaults,
        debugMode: Bool = false,
        sdkVersion: String = CypienWebViewBridge.sdkVersion,
        appVersion: String = "unknown",
        deviceId: String = "",
        diagnostics: CypienDiagnostics? = nil,
        now: @escaping () -> TimeInterval,
        endpointLoader: @escaping (String) async -> EndpointResult
    ) {
        self.workspaceId = workspaceId
        self.apiKey = apiKey
        self.baseURL = baseURL
        self.defaults = defaults
        self.debugMode = debugMode
        self.sdkVersion = sdkVersion
        self.appVersion = appVersion
        self.deviceId = deviceId
        self.diagnostics = diagnostics
        self.now = now
        self.endpointLoader = endpointLoader
    }

    // MARK: - Lifecycle

    /// Resolves the immediate settings and hides whether a remote refresh is required.
    func load(
        manualSettings: CypienWorkspaceSettings?,
        installFreshSettings: @escaping (CypienWorkspaceSettings) async -> Void = { _ in }
    ) -> Load {
        if let manualSettings {
            sdkLog("📦 Using manually supplied workspace settings")
            return Load(
                initial: manualSettings,
                telemetryResolved: true,
                refreshOperation: nil,
                installFreshSettings: installFreshSettings
            )
        }

        let cached = cachedSettings()
        let initial = cached ?? .empty
        guard cached == nil || !isCacheFresh || isExpired(cached!) else {
            sdkLog("📦 Using fresh cached workspace settings")
            return Load(
                initial: initial,
                telemetryResolved: true,
                refreshOperation: nil,
                installFreshSettings: installFreshSettings
            )
        }

        sdkLog("📡 Cache stale/empty — scheduling workspace settings refresh")
        return Load(
            initial: initial,
            telemetryResolved: cached != nil,
            refreshOperation: { await self.fetch() },
            installFreshSettings: installFreshSettings
        )
    }

    // MARK: - Cached (synchronous, instant)

    /// Returns the last successfully fetched settings, or nil if never fetched.
    func cachedSettings() -> CypienWorkspaceSettings? {
        guard let data = defaults?.data(forKey: Self.cacheDataKey(for: workspaceId)) else {
            sdkLog("📦 Cache: no cached settings found for WS-\(workspaceId)")
            return nil
        }
        guard let settings = try? Self.decode(data) else {
            sdkLog("📦 Cache: parse failed for WS-\(workspaceId)")
            return nil
        }
        let age = now() - (defaults?.double(forKey: Self.cacheTTLKey(for: workspaceId)) ?? 0)
        sdkLog("📦 Cache HIT for WS-\(workspaceId) — age=\(Int(age))s pages=\(settings.pageSettings.pages.count) conversions=\(settings.conversionSettings.screens.count)")
        return settings
    }

    // MARK: - Remote fetch

    /// Fetches fresh settings from the backend.
    /// Persists the result to cache on success.
    /// Returns nil on network error or non-200 response.
    public func fetch() async -> CypienWorkspaceSettings? {
        sdkLog("📡 Fetching WS-\(workspaceId) settings")
        let primary = await loadEndpoint("/sdk/v1/config")
        switch primary {
        case .success(let settings, let data, let etag):
            guard accepts(settings) else {
                sdkLog("❌ /sdk/v1/config rejected — expired or stale revision")
                return nil
            }
            persist(settingsData: data, etag: etag)
            return settings
        case .notModified:
            defaults?.set(now(), forKey: Self.cacheTTLKey(for: workspaceId))
            sdkLog("✅ /sdk/v1/config → HTTP 304 Not Modified — reusing cached settings")
            return cachedSettings()
        case .unauthorized:
            return nil
        case .unavailable:
            break
        }

        let mobile = await loadEndpoint("/script/workspace/mobile-settings")
        switch mobile {
        case .success(let settings, let data, let etag):
            guard accepts(settings) else {
                sdkLog("❌ mobile-settings rejected — expired or stale revision")
                return nil
            }
            persist(settingsData: data, etag: etag)
            return settings
        case .notModified:
            defaults?.set(now(), forKey: Self.cacheTTLKey(for: workspaceId))
            return cachedSettings()
        case .unauthorized:
            return nil
        case .unavailable:
            break
        }

        let fallback = await loadEndpoint("/script/workspace/conversion-settings")
        guard case .success(let settings, let data, let etag) = fallback else { return nil }
        guard accepts(settings) else {
            sdkLog("❌ conversion-settings rejected — expired or stale revision")
            return nil
        }
        persist(settingsData: data, etag: etag)
        return settings
    }

    private func loadEndpoint(_ path: String) async -> EndpointResult {
        if let endpointLoader {
            return await endpointLoader(path)
        }
        return await fetchFromEndpoint(path)
    }

    internal func buildEndpointURL(for path: String) -> URL? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = path
        if path == "/sdk/v1/config" {
            var items: [URLQueryItem] = []
            if !sdkVersion.isEmpty {
                items.append(URLQueryItem(name: "sdkVersion", value: sdkVersion))
            }
            if !appVersion.isEmpty {
                items.append(URLQueryItem(name: "appVersion", value: appVersion))
            }
            if !deviceId.isEmpty {
                items.append(URLQueryItem(name: "deviceId", value: deviceId))
            }
            comps?.queryItems = items.isEmpty ? nil : items
        } else {
            comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]
        }
        return comps?.url
    }

    private func fetchFromEndpoint(_ path: String) async -> EndpointResult {
        guard let url = buildEndpointURL(for: path) else { return .unavailable }

        sdkLog("📡 GET \(url.absoluteString)")

        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            req.setValue(bundleId, forHTTPHeaderField: "X-Cypien-App-Id")
        }
        if path == "/sdk/v1/config",
           let cachedETag = defaults?.string(forKey: Self.cacheETagKey(for: workspaceId)),
           !cachedETag.isEmpty {
            req.setValue(cachedETag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let http = response as? HTTPURLResponse
            let statusCode = http?.statusCode ?? 0
            if statusCode == 304 {
                return .notModified
            }
            if statusCode == 401 {
                sdkLog("🔑 \(path) → HTTP 401 — invalid API key, stopping retries")
                return .unauthorized
            }
            guard statusCode == 200 else {
                sdkLog("❌ \(path) → HTTP \(statusCode)")
                diagnostics?.report(
                    module: "config",
                    severity: .warn,
                    errorCode: "CONFIG_HTTP_\(statusCode)",
                    message: "Config fetch failed for \(path) with HTTP \(statusCode)"
                )
                return .unavailable
            }

            let settings = try Self.decode(data)
            let etag = http?.value(forHTTPHeaderField: "ETag")
            sdkLog("✅ \(path) → HTTP 200 — pages=\(settings.pageSettings.pages.count) conversions=\(settings.conversionSettings.screens.count) abTests=\(settings.abTests.count) triggers=\(settings.triggers.count) interests=\(settings.interestHierarchy?.interests.count ?? 0) slots=\(settings.contentSettings.slots.count) descEnabled=\(settings.contentSettings.descriptionEnabled) modules=\(settings.moduleSettings.count) bytes=\(data.count)")
            return .success(settings, data, etag)
        } catch {
            sdkLog("❌ \(path) → error: \(error.localizedDescription)")
            diagnostics?.report(
                module: "config",
                severity: .error,
                errorCode: "CONFIG_FETCH_ERROR",
                message: "Config fetch/decode failed for \(path): \(error.localizedDescription)"
            )
            return .unavailable
        }
    }

    private func persist(settingsData: Data, etag: String? = nil) {
        defaults?.set(settingsData, forKey: Self.cacheDataKey(for: workspaceId))
        defaults?.set(now(), forKey: Self.cacheTTLKey(for: workspaceId))
        if let etag, !etag.isEmpty {
            defaults?.set(etag, forKey: Self.cacheETagKey(for: workspaceId))
        }
        if let settings = try? Self.decode(settingsData) {
            defaults?.set(settings.mobileSettings.telemetryEnabled, forKey: "cypien_mobile_telemetry_enabled")
        }
    }

    private func isExpired(_ settings: CypienWorkspaceSettings) -> Bool {
        guard let expiresAt = settings.mobileSettings.expiresAt else { return false }
        return expiresAt.timeIntervalSince1970 <= now()
    }

    private func accepts(_ settings: CypienWorkspaceSettings) -> Bool {
        let incoming = settings.mobileSettings
        guard incoming.revision == 0 else {
            guard incoming.expiresAt != nil, !isExpired(settings) else { return false }
            guard let current = cachedSettings() else { return true }
            let active = current.mobileSettings
            if active.revision == 0 { return true }
            if incoming.revision < active.revision { return false }
            return incoming.revision != active.revision || incoming.checksum == active.checksum
        }
        return (cachedSettings()?.mobileSettings.revision ?? 0) == 0
    }

    private func sdkLog(_ msg: String) {
        Cypien.shared.log("[WorkspaceSettings] \(msg)")
    }

    static func decode(_ data: Data) throws -> CypienWorkspaceSettings {
        let decoder = JSONDecoder()
        if let wrapper = try? decoder.decode(WrappedResponseDTO.self, from: data),
           let status = wrapper.status {
            guard status == "success", let inner = wrapper.data else {
                throw DecodingError.dataCorrupted(.init(
                    codingPath: [],
                    debugDescription: "Workspace settings response was not successful"
                ))
            }
            try validate(inner)
            return inner.toSettings()
        }
        let dto = try decoder.decode(WorkspaceSettingsDTO.self, from: data)
        try validate(dto)
        return dto.toSettings()
    }

    private static let automaticEventKeys = [
        "app_first_open", "session_start", "app_foreground",
        "app_background", "screen_view", "sdk_initialized",
    ]

    private static func checksum(for settings: WorkspaceSettingsDTO.MobileTelemetrySettingsDTO) -> String {
        let events = automaticEventKeys.map {
            "\"\($0)\":\(settings.automaticEvents[$0] == true ? "true" : "false")"
        }.joined(separator: ",")
        let canonical = "{\"telemetryEnabled\":\(settings.telemetryEnabled == true ? "true" : "false"),\"locationEnabled\":\(settings.locationEnabled == true ? "true" : "false"),\"automaticEvents\":{\(events)}}"
        return SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func validate(_ dto: WorkspaceSettingsDTO) throws {
        guard let mobile = dto.mobileSettings else { return } // legacy endpoint
        guard
            let revision = mobile.revision, revision > 0,
            let checksumValue = mobile.checksum, !checksumValue.isEmpty,
            let expiresAt = mobile.expiresAt,
            Self.parseISO8601(expiresAt) != nil,
            let telemetryEnabled = mobile.telemetryEnabled,
            let locationEnabled = mobile.locationEnabled,
            automaticEventKeys.allSatisfy({ mobile.automaticEvents[$0] != nil }),
            checksumValue == checksum(for: mobile)
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Incomplete mobile telemetry settings"))
        }
        _ = (revision, telemetryEnabled, locationEnabled)
    }

    fileprivate static func parseISO8601(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    /// Whether the cached value is still within TTL.
    var isCacheFresh: Bool {
        guard !debugMode else { return false }
        guard let ts = defaults?.double(forKey: Self.cacheTTLKey(for: workspaceId)), ts > 0 else { return false }
        return now() - ts < Self.cacheTTL
    }
}

// MARK: - DTO — mirrors `IScriptConstants` subset (prebuild/interface.ts)

private struct WrappedResponseDTO: Decodable {
    let status: String?
    let data: WorkspaceSettingsDTO?
}

private struct WorkspaceSettingsDTO: Decodable {

    struct MobileTelemetrySettingsDTO: Decodable {
        let revision: Int?
        let checksum: String?
        let expiresAt: String?
        let telemetryEnabled: Bool?
        let locationEnabled: Bool?
        let automaticEvents: [String: Bool]
    }

    struct GeoZoneDTO: Decodable {
        let zoneId: String
        let name: String
        let type: String
        let latitude: Double?
        let longitude: Double?
        let radiusMeters: Double?
        let priority: Int?
        let triggers: [String]?
        let enabled: Bool?

        enum CodingKeys: String, CodingKey {
            case zoneId = "zone_id"
            case name
            case type
            case latitude
            case longitude
            case radiusMeters = "radius_m"
            case priority
            case triggers
            case enabled
        }
    }

    struct PageSettings: Decodable {
        let excludePaths: String?
        let pages: [PageRule]?
        struct PageRule: Decodable {
            let path:  String
            let match: String?
            let type:  String
        }
    }

    struct ConversionSettings: Decodable {
        let pages:   [ScreenRule]?
        let buttons: [ButtonRule]?
        let forms:   [FormRule]?
        let fetchs:  [FetchRule]?

        struct ScreenRule:  Decodable { let type: String; let url:   String  }
        struct ButtonRule:  Decodable { let type: String; let xPath: String? }
        struct FormRule: Decodable {
            let type: String; let xPath: String?; let name: String?
            let extraData: ExtraData?
            struct ExtraData: Decodable { let trackFieldDetails: Bool? }
        }
        struct FetchRule:   Decodable { let type: String?; let query: String }
    }

    // Phase 2+: expanded settings from mobile-settings endpoint
    struct MobileContentSettingsDTO: Decodable {
        let descriptionEnabled: Bool?
        let slots: [String: SlotDTO]?
        struct SlotDTO: Decodable {
            let type: String
            let screenTypes: [String]?
            let autoFetch: Bool?
        }
    }

    struct InterestHierarchyDTO: Decodable {
        let interests: [InterestNodeDTO]?
        let tracking: [String: Bool]?
        let defaults: [String: String?]?
        let `default`: [String: String?]?
        struct InterestNodeDTO: Decodable {
            let id: String
            let secondId: String?
            let name: String
            let parentId: String?
            let priority: Int?
        }
    }

    struct InterestDetectRuleDTO: Decodable {
        let source: String
        let userType: String
        let trigger: String
        let interestId: String
        let interestName: String
    }

    struct ABTestDTO: Decodable {
        let uid: String
        let name: String
        let type: String
        let days: Int?
        let fromInterest: String?
        let toInterest: String?
        let fromSegment: String?
        let toSegment: String?
        let productSku: [String]?
        let percent: Double?
    }

    struct DynamicContentDTO: Decodable {
        let uid: String
        let action: String?
        let slotTag: String?
        let conditions: ConditionsDTO?
        let content: ContentPayloadDTO?
        let interestId: String?
        let segmentId: String?
        let abTestId: String?

        struct ConditionsDTO: Decodable {
            let screenContains: String?
            let screenEquals: String?
            let sessionTimeGte: Double?
            let sessionTimeLte: Double?
            let scrollDepthGte: Double?
            let inactivityMs: Double?
            let rageTapCount: Int?
        }

        struct ContentPayloadDTO: Decodable {
            let type: String
            let url: String?
            let text: String?
            let link: String?
        }
    }

    struct DynamicListingDTO: Decodable {
        let uid: String
        let segmentId: String?
        let pageTitle: String?
        let templateType: String?
        let conditions: ConditionsDTO?
        let code: String?

        struct ConditionsDTO: Decodable {
            let page: PageDTO?
            let device: DeviceDTO?
            let audience: AudienceDTO?
        }

        struct PageDTO: Decodable {
            let contains: String?
            let equals: String?
        }

        struct DeviceDTO: Decodable {
            let mobile: Bool?
        }

        struct AudienceDTO: Decodable {
            let segmentIds: [StringValueDTO]?
            let mode: String?
            let allSegments: Bool?
        }
    }

    struct StringValueDTO: Decodable {
        let value: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let string = try? container.decode(String.self) { value = string; return }
            if let integer = try? container.decode(Int.self) { value = String(integer); return }
            throw DecodingError.typeMismatch(String.self, .init(codingPath: decoder.codingPath, debugDescription: "Expected string or integer"))
        }
    }

    struct DynamicImageDTO: Decodable {
        let id: Int
        let name: String
        let slotTag: String?
        let screenPattern: String?
        let abTestIds: [String]?
    }

    struct OverrideDTO: Decodable {
        let uid: String
        let segment: String?
        let interest: String?
        let type: String
        let keys: [String: String]?
    }

    struct TriggerDTO: Decodable {
        let uid: String
        let type: String
        let conditions: [TriggerCondDTO]?
        let content: TriggerContentDTO?
        let maxShowCount: Int?
        let cooldownHours: Int?

        struct TriggerCondDTO: Decodable {
            let type: String
            let gte: Double?
            let lte: Double?
            let pattern: String?
        }

        struct TriggerContentDTO: Decodable {
            let title: String?
            let body: String?
            let imageUrl: String?
            let ctaText: String?
            let ctaLink: String?
        }
    }

    let space:              String?
    let workspaceSpace:     String?
    let pageSettings:       PageSettings?
    let conversionSettings: ConversionSettings?

    // Phase 2+ fields (optional — absent from legacy endpoint)
    let contentSettings:      MobileContentSettingsDTO?
    let interestHierarchy:    InterestHierarchyDTO?
    let interestDetectRules:  [InterestDetectRuleDTO]?
    let abTests:              [ABTestDTO]?
    let abTest:               [ABTestDTO]?
    let dynamicContents:      [DynamicContentDTO]?
    let dynamicListings:      [DynamicListingDTO]?
    let dynamicImages:        [DynamicImageDTO]?
    let overrides:            [OverrideDTO]?
    let triggers:             [TriggerDTO]?
    let moduleSettings:       [String: Bool]?
    let cypienProductUrls:    [String]?
    let productUrls:          [String]?
    struct RemoteConfigDTO: Decodable {
        struct ModulesDTO: Decodable {
            let tracking: Bool?
            let experiments: Bool?
            let recommendations: Bool?
            let inAppGenUi: Bool?
            let studioPairing: Bool?
        }

        let sdkEnabled: Bool?
        let effectiveEnabled: Bool?
        let modules: ModulesDTO?
        let disabledSdkVersions: [String]?
        let disabledAppVersions: [String]?
        let flushIntervalSec: Double?
        let maxBatchSize: Int?
        let sampleRate: Double?
        let inAppCooldownSec: Double?
        let debugDeviceIds: [String]?
        let webViewBridgeOverrideJs: String?
    }

    let mobileSettings:       MobileTelemetrySettingsDTO?
    let geoZones:             [GeoZoneDTO]?
    let zones:                [GeoZoneDTO]?
    let remoteConfig:         RemoteConfigDTO?
    let effectiveEnabled:     Bool?

    func toSettings() -> CypienWorkspaceSettings {
        // ── pageSettings ──────────────────────────────────────────────────────
        let excludeList: [String] = {
            guard let raw = pageSettings?.excludePaths, !raw.isEmpty else { return [] }
            return raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        }()

        let pages: [CypienPageRule] = (pageSettings?.pages ?? []).compactMap { p in
            guard let screenType = CypienScreenType(rawValue: p.type.lowercased()) else { return nil }
            let match = CypienPathMatchType(rawValue: p.match?.lowercased() ?? "contains") ?? .contains
            return CypienPageRule(path: p.path, matchType: match, type: screenType)
        }

        // ── conversionSettings ────────────────────────────────────────────────
        let screens: [CypienScreenConversionRule] = (conversionSettings?.pages ?? []).compactMap { r in
            guard let evt = CypienEventType(rawValue: r.type.lowercased()) else { return nil }
            return CypienScreenConversionRule(type: evt, path: r.url)
        }

        let elements: [CypienElementConversionRule] = (conversionSettings?.buttons ?? []).compactMap { r in
            guard let evt = CypienEventType(rawValue: r.type.lowercased()),
                  let id  = r.xPath else { return nil }
            return CypienElementConversionRule(type: evt, elementId: id)
        }

        let forms: [CypienFormConversionRule] = (conversionSettings?.forms ?? []).compactMap { r in
            guard let evt = CypienEventType(rawValue: r.type.lowercased()),
                  let fid = r.xPath else { return nil }
            return CypienFormConversionRule(
                type: evt,
                formId: fid,
                name: r.name,
                trackFieldDetails: r.extraData?.trackFieldDetails ?? false
            )
        }

        let networkPatterns: [CypienNetworkConversionRule] = (conversionSettings?.fetchs ?? []).map { r in
            let evt = r.type.flatMap { CypienEventType(rawValue: $0.lowercased()) }
            return CypienNetworkConversionRule(type: evt, urlPattern: r.query)
        }

        // ── contentSettings (Phase 2) ────────────────────────────────────────
        let mobileContent = CypienMobileContentSettings(
            descriptionEnabled: contentSettings?.descriptionEnabled ?? false,
            slots: (contentSettings?.slots ?? [:]).mapValues { slot in
                CypienContentSlotConfig(
                    type: slot.type,
                    screenTypes: slot.screenTypes ?? [],
                    autoFetch: slot.autoFetch ?? true
                )
            }
        )

        // ── interestHierarchy (Phase 2) ──────────────────────────────────────
        let hierarchy: CypienInterestHierarchy? = interestHierarchy.map { h in
            CypienInterestHierarchy(
                interests: (h.interests ?? []).map { n in
                    CypienInterestNode(id: n.id, secondId: n.secondId, name: n.name, parentId: n.parentId, priority: n.priority ?? 0)
                },
                tracking: h.tracking ?? [:],
                defaults: h.defaults ?? h.default ?? [:]
            )
        }

        // ── interestDetectRules (Phase 2) ────────────────────────────────────
        let detectRules = (interestDetectRules ?? []).map { r in
            CypienInterestDetectRule(source: r.source, userType: r.userType, trigger: r.trigger, interestId: r.interestId, interestName: r.interestName)
        }

        // ── abTests (Phase 3) ────────────────────────────────────────────────
        let tests = (abTests ?? abTest ?? []).map { t in
            CypienABTestConfig(uid: t.uid, name: t.name, type: t.type, days: t.days ?? 30,
                               fromInterest: t.fromInterest ?? "", toInterest: t.toInterest ?? "",
                               fromSegment: t.fromSegment ?? "", toSegment: t.toSegment ?? "",
                               productSku: t.productSku ?? [], percent: t.percent ?? 50)
        }

        // ── dynamicContents (Phase 3) ────────────────────────────────────────
        let dynContents = (dynamicContents ?? []).compactMap { d -> CypienDynamicContentRule? in
            guard let action = d.action, let tag = d.slotTag else { return nil }
            return CypienDynamicContentRule(
                uid: d.uid, action: action, slotTag: tag,
                conditions: d.conditions.map { c in
                    CypienDynamicConditions(screenContains: c.screenContains, screenEquals: c.screenEquals,
                                            sessionTimeGte: c.sessionTimeGte, sessionTimeLte: c.sessionTimeLte,
                                            scrollDepthGte: c.scrollDepthGte, inactivityMs: c.inactivityMs,
                                            rageTapCount: c.rageTapCount)
                },
                content: d.content.map { c in
                    CypienDynamicContentPayload(type: c.type, url: c.url, text: c.text, link: c.link)
                },
                interestId: d.interestId, segmentId: d.segmentId, abTestId: d.abTestId
            )
        }

        let dynListings = (dynamicListings ?? []).compactMap { listing -> CypienDynamicListing? in
            guard let html = listing.code, !html.isEmpty else { return nil }
            let conditions = listing.conditions
            return CypienDynamicListing(
                uid: listing.uid,
                html: html,
                templateType: listing.templateType,
                pageTitle: listing.pageTitle,
                segmentId: listing.segmentId,
                audience: conditions?.audience.map { audience in
                    CypienDynamicListingAudience(
                        segmentIds: (audience.segmentIds ?? []).map(\.value),
                        mode: audience.mode ?? "include",
                        allSegments: audience.allSegments ?? false
                    )
                },
                conditions: conditions?.page.map { page in
                    CypienDynamicConditions(screenContains: page.contains, screenEquals: page.equals)
                },
                isMobileEnabled: conditions?.device?.mobile ?? true
            )
        }

        // ── dynamicImages (Phase 3) ──────────────────────────────────────────
        let dynImages = (dynamicImages ?? []).compactMap { d -> CypienDynamicImageRule? in
            guard let tag = d.slotTag else { return nil }
            return CypienDynamicImageRule(id: d.id, name: d.name, slotTag: tag,
                                          screenPattern: d.screenPattern ?? "", abTestIds: d.abTestIds ?? [])
        }

        // ── overrides (Phase 4) ──────────────────────────────────────────────
        let overrideRules = (overrides ?? []).map { o in
            CypienUTMOverrideRule(uid: o.uid, segment: o.segment, interest: o.interest, type: o.type, keys: o.keys ?? [:])
        }

        // ── triggers (Phase 4) ──────────────────────────────────────────────
        let triggerConfigs = (triggers ?? []).compactMap { t -> CypienTriggerConfig? in
            guard let c = t.content else { return nil }
            return CypienTriggerConfig(
                uid: t.uid, type: t.type,
                conditions: (t.conditions ?? []).map { cond in
                    CypienTriggerCondition(type: cond.type, gte: cond.gte, lte: cond.lte, pattern: cond.pattern)
                },
                content: CypienTriggerContent(title: c.title, body: c.body, imageUrl: c.imageUrl, ctaText: c.ctaText, ctaLink: c.ctaLink),
                maxShowCount: t.maxShowCount ?? 1,
                cooldownHours: t.cooldownHours ?? 24
            )
        }

        let mobileTelemetry = mobileSettings.map { settings in
            CypienMobileTelemetrySettings(
                revision: settings.revision ?? 0,
                checksum: settings.checksum ?? "",
                expiresAt: settings.expiresAt.flatMap(WorkspaceSettingsFetcher.parseISO8601),
                telemetryEnabled: settings.telemetryEnabled ?? true,
                locationEnabled: settings.locationEnabled ?? true,
                automaticEvents: settings.automaticEvents
            )
        } ?? CypienMobileTelemetrySettings()

        let remoteGeoZones = (geoZones ?? zones ?? []).compactMap { zone -> CypienGeoZone? in
            guard zone.type.caseInsensitiveCompare("circle") == .orderedSame,
                  let latitude = zone.latitude,
                  let longitude = zone.longitude,
                  let radiusMeters = zone.radiusMeters else { return nil }
            let transitions = zone.triggers.map {
                Set($0.compactMap { CypienGeoTransition(rawValue: $0.lowercased()) })
            } ?? [.enter, .exit]
            return CypienGeoZone(
                zoneId: zone.zoneId,
                name: zone.name,
                latitude: latitude,
                longitude: longitude,
                radiusMeters: radiusMeters,
                priority: zone.priority ?? 0,
                transitions: transitions,
                enabled: zone.enabled ?? true
            )
        }

        let resolvedRemoteConfig: CypienRemoteConfig = {
            let rc = remoteConfig
            let mods = CypienRemoteModulesConfig(
                tracking: rc?.modules?.tracking ?? true,
                experiments: rc?.modules?.experiments ?? true,
                recommendations: rc?.modules?.recommendations ?? true,
                inAppGenUi: rc?.modules?.inAppGenUi ?? true,
                studioPairing: rc?.modules?.studioPairing ?? true
            )
            return CypienRemoteConfig(
                sdkEnabled: rc?.sdkEnabled ?? true,
                effectiveEnabled: effectiveEnabled ?? rc?.effectiveEnabled ?? true,
                modules: mods,
                disabledSdkVersions: rc?.disabledSdkVersions ?? [],
                disabledAppVersions: rc?.disabledAppVersions ?? [],
                flushIntervalSec: rc?.flushIntervalSec ?? 15.0,
                maxBatchSize: rc?.maxBatchSize ?? 50,
                sampleRate: rc?.sampleRate ?? 1.0,
                inAppCooldownSec: rc?.inAppCooldownSec ?? 0.0,
                debugDeviceIds: rc?.debugDeviceIds ?? [],
                webViewBridgeOverrideJs: rc?.webViewBridgeOverrideJs
            )
        }()

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(excludePaths: excludeList, pages: pages),
            conversionSettings: CypienWorkspaceConversionSettings(
                screens: screens, elements: elements, forms: forms, networkPatterns: networkPatterns
            ),
            contentSettings: mobileContent,
            interestHierarchy: hierarchy,
            interestDetectRules: detectRules,
            abTests: tests,
            dynamicContents: dynContents,
            dynamicListings: dynListings,
            dynamicImages: dynImages,
            overrides: overrideRules,
            triggers: triggerConfigs,
            moduleSettings: moduleSettings ?? [:],
            cypienProductUrls: cypienProductUrls ?? productUrls ?? [],
            workspaceSpace: space ?? workspaceSpace,
            mobileSettings: mobileTelemetry,
            geoZones: remoteGeoZones,
            remoteConfig: resolvedRemoteConfig
        )
    }
}
