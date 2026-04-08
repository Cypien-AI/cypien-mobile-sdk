import Foundation

/// Fetches and caches `CypienWorkspaceSettings` from the Cypien backend.
///
/// Mobile fetches settings at runtime — mirrors the build-time injection used
/// by the web SDK (`SCRIPT_CONSTANTS` in `prebuild/constants.ts`).
///
/// Primary endpoint: `GET {baseURL}/script/workspace/mobile-settings?workspace_id=...`
///   Returns ALL settings in one response (content, interest hierarchy, A/B tests, etc.)
///
/// Fallback endpoint: `GET {baseURL}/script/workspace/conversion-settings?workspace_id=...`
///   Returns only page + conversion settings (Phase 1 compatibility)
///
/// Cache: UserDefaults, TTL 1 hour. Cached value is used immediately on next launch
/// while a fresh fetch runs in background (stale-while-revalidate).
public final class WorkspaceSettingsFetcher {

    // Cache version bumped to v2 for expanded settings format
    private static let cacheDataKey = "cypien_ws_settings_v2"
    private static let cacheTTLKey  = "cypien_ws_settings_ttl_v2"
    private static let cacheTTL: TimeInterval = 3600 // 1 hour

    private let workspaceId: String
    private let baseURL: URL                    // e.g. https://client-watch.cypien.ai
    private let defaults: UserDefaults?

    public init(workspaceId: String, endpointURL: URL, workspaceBaseURL: URL? = nil) {
        self.workspaceId = workspaceId
        if let explicit = workspaceBaseURL {
            // Use explicitly provided base URL (e.g. calculation-engine host)
            var comps = URLComponents(url: explicit, resolvingAgainstBaseURL: false)
            comps?.path  = ""
            comps?.query = nil
            self.baseURL = comps?.url ?? explicit
        } else {
            // Derive base from endpointURL by stripping path/query
            var comps = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false)
            comps?.path  = ""
            comps?.query = nil
            self.baseURL = comps?.url ?? endpointURL
        }
        self.defaults = UserDefaults(suiteName: "io.cypien.sdk")
    }

    // MARK: - Cached (synchronous, instant)

    /// Returns the last successfully fetched settings, or nil if never fetched.
    func cachedSettings() -> CypienWorkspaceSettings? {
        guard let data = defaults?.data(forKey: Self.cacheDataKey) else {
            sdkLog("📦 Cache: no cached settings found for WS-\(workspaceId)")
            return nil
        }
        guard let settings = try? JSONDecoder().decode(WorkspaceSettingsDTO.self, from: data).toSettings() else {
            sdkLog("📦 Cache: parse failed for WS-\(workspaceId)")
            return nil
        }
        let age = Date().timeIntervalSince1970 - (defaults?.double(forKey: Self.cacheTTLKey) ?? 0)
        sdkLog("📦 Cache HIT for WS-\(workspaceId) — age=\(Int(age))s pages=\(settings.pageSettings.pages.count) conversions=\(settings.conversionSettings.screens.count)")
        return settings
    }

    // MARK: - Remote fetch

    /// Fetches fresh settings from the backend.
    /// First tries the unified mobile-settings endpoint, then falls back to conversion-settings.
    /// Persists the result to cache on success.
    /// Returns nil on network error or non-200 response.
    public func fetch() async -> CypienWorkspaceSettings? {
        sdkLog("📡 Fetching WS-\(workspaceId) settings")
        await registerGA4DimensionsIfNeeded()
        if let result = await fetchFromEndpoint("/api/v1/workspace/mobile-settings") {
            return result
        }
        sdkLog("⚠️ mobile-settings failed — falling back to conversion-settings")
        return await fetchFromEndpoint("/api/v1/workspace/conversion-settings")
    }

    // MARK: - One-time GA4 dimension registration

    /// Called once per workspace per device installation.
    /// Asks the backend to register Cypien custom dimensions on the connected GA4 property.
    /// Uses a UserDefaults flag — skips on subsequent launches.
    private func registerGA4DimensionsIfNeeded() async {
        let flagKey = "cypien_ga4_dims_v1_\(workspaceId)"
        guard defaults?.bool(forKey: flagKey) != true else { return }

        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/api/v1/workspace/register-mobile-ga4-dimensions"
        comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]
        guard let url = comps?.url else { return }

        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 || status == 201 {
                defaults?.set(true, forKey: flagKey)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let result = json["data"] as? [String: Any] {
                    let created = (result["created"] as? [String])?.count ?? 0
                    let skipped = (result["skipped"] as? [String])?.count ?? 0
                    sdkLog("✅ GA4 custom dimensions ready — created=\(created) skipped=\(skipped)")
                } else {
                    sdkLog("✅ GA4 custom dimensions registered")
                }
            } else {
                sdkLog("⚠️ GA4 dimension registration HTTP \(status) — will retry next launch")
            }
        } catch {
            // Silently fail — non-blocking, will retry next launch
        }
    }

    private func fetchFromEndpoint(_ path: String) async -> CypienWorkspaceSettings? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path       = path
        comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]

        guard let url = comps?.url else { return nil }

        sdkLog("📡 GET \(url.absoluteString)")

        var req = URLRequest(url: url, timeoutInterval: 5)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard statusCode == 200 else {
                sdkLog("❌ \(path) → HTTP \(statusCode)")
                return nil
            }

            let dto = try JSONDecoder().decode(WorkspaceSettingsDTO.self, from: data)
            let settings = dto.toSettings()
            defaults?.set(data, forKey: Self.cacheDataKey)
            defaults?.set(Date().timeIntervalSince1970, forKey: Self.cacheTTLKey)
            sdkLog("✅ \(path) → HTTP 200 — pages=\(settings.pageSettings.pages.count) conversions=\(settings.conversionSettings.screens.count) abTests=\(settings.abTests.count) triggers=\(settings.triggers.count) interests=\(settings.interestHierarchy?.interests.count ?? 0) modules=\(settings.moduleSettings.count) bytes=\(data.count)")
            return settings
        } catch {
            sdkLog("❌ \(path) → error: \(error.localizedDescription)")
            return nil
        }
    }

    private func sdkLog(_ msg: String) {
        CypienSDK.shared.log("[WorkspaceSettings] \(msg)")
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
    let pageSettings:       PageSettings?
    let conversionSettings: ConversionSettings?

    // Phase 2+ fields (optional — absent from legacy endpoint)
    let contentSettings:      MobileContentSettingsDTO?
    let interestHierarchy:    InterestHierarchyDTO?
    let interestDetectRules:  [InterestDetectRuleDTO]?
    let abTests:              [ABTestDTO]?
    let dynamicContents:      [DynamicContentDTO]?
    let dynamicImages:        [DynamicImageDTO]?
    let overrides:            [OverrideDTO]?
    let triggers:             [TriggerDTO]?
    let moduleSettings:       [String: Bool]?
    let cypienProductUrls:    [String]?
    let productUrls:          [String]?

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
                defaults: h.defaults ?? [:]
            )
        }

        // ── interestDetectRules (Phase 2) ────────────────────────────────────
        let detectRules = (interestDetectRules ?? []).map { r in
            CypienInterestDetectRule(source: r.source, userType: r.userType, trigger: r.trigger, interestId: r.interestId, interestName: r.interestName)
        }

        // ── abTests (Phase 3) ────────────────────────────────────────────────
        let tests = (abTests ?? []).map { t in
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
            dynamicImages: dynImages,
            overrides: overrideRules,
            triggers: triggerConfigs,
            moduleSettings: moduleSettings ?? [:],
            cypienProductUrls: cypienProductUrls ?? productUrls ?? [],
            workspaceSpace: space
        )
    }
}
