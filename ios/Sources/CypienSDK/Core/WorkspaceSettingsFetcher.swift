import Foundation

/// Fetches and caches `CypienWorkspaceSettings` from the Cypien backend.
///
/// Mobile fetches settings at runtime — mirrors the build-time injection used
/// by the web SDK (`SCRIPT_CONSTANTS` in `prebuild/constants.ts`).
///
/// Endpoint: `GET {baseURL}/script/workspace/conversion-settings?workspace_id=...`
/// Cache: UserDefaults, TTL 1 hour. Cached value is used immediately on next launch
/// while a fresh fetch runs in background.
internal final class WorkspaceSettingsFetcher {

    private static let cacheDataKey = "cypien_ws_settings_v1"
    private static let cacheTTLKey  = "cypien_ws_settings_ttl_v1"
    private static let cacheTTL: TimeInterval = 3600 // 1 hour

    private let workspaceId: String
    private let baseURL: URL                    // e.g. https://client-watch.cypien.ai
    private let defaults: UserDefaults?

    init(workspaceId: String, endpointURL: URL) {
        self.workspaceId = workspaceId
        // Strip path/query from endpointURL to get base host
        var comps = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false)
        comps?.path  = ""
        comps?.query = nil
        self.baseURL  = comps?.url ?? endpointURL
        self.defaults = UserDefaults(suiteName: "io.cypien.sdk")
    }

    // MARK: - Cached (synchronous, instant)

    /// Returns the last successfully fetched settings, or nil if never fetched.
    func cachedSettings() -> CypienWorkspaceSettings? {
        guard let data = defaults?.data(forKey: Self.cacheDataKey) else { return nil }
        return try? JSONDecoder().decode(WorkspaceSettingsDTO.self, from: data).toSettings()
    }

    // MARK: - Remote fetch

    /// Fetches fresh settings from the backend.
    /// Persists the result to cache on success.
    /// Returns nil on network error or non-200 response.
    func fetch() async -> CypienWorkspaceSettings? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path         = "/script/workspace/conversion-settings"
        comps?.queryItems   = [URLQueryItem(name: "workspace_id", value: workspaceId)]

        guard let url = comps?.url else { return nil }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

            let dto = try JSONDecoder().decode(WorkspaceSettingsDTO.self, from: data)
            defaults?.set(data, forKey: Self.cacheDataKey)
            defaults?.set(Date().timeIntervalSince1970, forKey: Self.cacheTTLKey)
            return dto.toSettings()
        } catch {
            return nil
        }
    }

    /// Whether the cached value is still within TTL.
    var isCacheFresh: Bool {
        guard let ts = defaults?.double(forKey: Self.cacheTTLKey), ts > 0 else { return false }
        return Date().timeIntervalSince1970 - ts < Self.cacheTTL
    }
}

// MARK: - DTO — mirrors `IScriptConstants` subset (prebuild/interface.ts)

private struct WorkspaceSettingsDTO: Decodable {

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

    let pageSettings:       PageSettings?
    let conversionSettings: ConversionSettings?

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
            guard let evt = CypienGA4EventType(rawValue: r.type.lowercased()) else { return nil }
            return CypienScreenConversionRule(type: evt, path: r.url)
        }

        let elements: [CypienElementConversionRule] = (conversionSettings?.buttons ?? []).compactMap { r in
            guard let evt = CypienGA4EventType(rawValue: r.type.lowercased()),
                  let id  = r.xPath else { return nil }
            return CypienElementConversionRule(type: evt, elementId: id)
        }

        let forms: [CypienFormConversionRule] = (conversionSettings?.forms ?? []).compactMap { r in
            guard let evt = CypienGA4EventType(rawValue: r.type.lowercased()),
                  let fid = r.xPath else { return nil }
            return CypienFormConversionRule(
                type: evt,
                formId: fid,
                name: r.name,
                trackFieldDetails: r.extraData?.trackFieldDetails ?? false
            )
        }

        let networkPatterns: [CypienNetworkConversionRule] = (conversionSettings?.fetchs ?? []).map { r in
            let evt = r.type.flatMap { CypienGA4EventType(rawValue: $0.lowercased()) }
            return CypienNetworkConversionRule(type: evt, urlPattern: r.query)
        }

        return CypienWorkspaceSettings(
            pageSettings: CypienWorkspacePageSettings(excludePaths: excludeList, pages: pages),
            conversionSettings: CypienWorkspaceConversionSettings(
                screens: screens,
                elements: elements,
                forms: forms,
                networkPatterns: networkPatterns
            )
        )
    }
}
