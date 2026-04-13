import Foundation

/// Parses UTM parameters and deep link paths, then applies workspace override rules.
/// Mobile equivalent of the UTM override logic in `pageManager.ts` (createPageData → utmOverride block).
///
/// Call `DeepLinkManager.shared.handle(url:)` from:
///   - `application(_:open:options:)` — Custom URL Scheme
///   - `scene(_:continue:)` or `application(_:continue:restorationHandler:)` — Universal Link
///
/// Override rules in `CypienWorkspaceSettings` are matched client-side against
/// query parameters or path segments — identical logic to web's UTM override check.
internal final class DeepLinkManager {

    static let shared = DeepLinkManager()
    private init() {}

    // MARK: - UTM parameters
    // Mirror of `UtmReferrerTrack` in interfaces.ts

    struct UTMParams {
        let source:   String?
        let medium:   String?
        let campaign: String?
        let content:  String?
        let term:     String?
        let gclid:    String?
        let fbclid:   String?
    }

    // MARK: - Handle incoming URL

    /// Parse URL, extract UTM params, apply session source hint, check override rules.
    func handle(url: URL) {
        log("Deep link received: \(url.absoluteString)")

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = extractUTMParams(from: components)

        // Set session source hint before session starts or resets
        applySessionSourceHint(params: params)

        // Store UTM params for payload enrichment
        storeUTMParams(params)

        // Check workspace override rules (mirror of utmOverride block in pageManager.ts)
        checkOverrideRules(url: url, components: components)
    }

    // MARK: - Extract UTM parameters

    private func extractUTMParams(from components: URLComponents?) -> UTMParams {
        func q(_ name: String) -> String? {
            components?.queryItems?.first { $0.name == name }?.value
        }
        return UTMParams(
            source:   q("utm_source"),
            medium:   q("utm_medium"),
            campaign: q("utm_campaign"),
            content:  q("utm_content"),
            term:     q("utm_term"),
            gclid:    q("gclid"),
            fbclid:   q("fbclid")
        )
    }

    // MARK: - Session source hint

    private func applySessionSourceHint(params: UTMParams) {
        let source: CypienSessionSource
        if params.gclid != nil || params.medium?.lowercased() == "cpc" {
            source = .paid
        } else if params.source != nil {
            source = .organic
        } else {
            source = .deepLink
        }
        CypienSDK.shared.setNextSessionSource(source)
    }

    // MARK: - Store UTM params for payload enrichment

    private let utmKey = "cypien_utm_params"

    private func storeUTMParams(_ params: UTMParams) {
        var dict: [String: String] = [:]
        if let v = params.source   { dict["utm_source"]   = v }
        if let v = params.medium   { dict["utm_medium"]   = v }
        if let v = params.campaign { dict["utm_campaign"] = v }
        if let v = params.content  { dict["utm_content"]  = v }
        if let v = params.term     { dict["utm_term"]     = v }
        if let v = params.gclid    { dict["gclid"]        = v }
        if let v = params.fbclid   { dict["fbclid"]       = v }
        CypienSDK.shared.storage?.defaults.setDict(key: utmKey, value: dict)
    }

    func getStoredUTMParams() -> [String: String]? {
        CypienSDK.shared.storage?.defaults.getDict(key: utmKey) as? [String: String]
    }

    // MARK: - UTM Override rule matching
    // Mirror of `utmOverride.settings` iteration in pageManager.ts createPageData()
    // Rule types: QUERY (match query params) | PATH (match path segments) | STORAGE (UserDefaults)

    private func checkOverrideRules(url: URL, components: URLComponents?) {
        let sdk = CypienSDK.shared

        // ── 1. Page rule matching (existing) ──
        if let pages = sdk.config?.workspaceSettings?.pageSettings.pages {
            let path = url.path
            let matchedRule = pages.first { rule in
                DeepLinkManager.matchPath(path, pattern: rule.path, matchType: rule.matchType)
            }
            if let rule = matchedRule {
                log("Matched page rule: \(rule.path) → type=\(rule.type.rawValue)")
                sdk.trackScreen(path, title: nil, params: components?.queryItems?
                    .reduce(into: [String: Any]()) { $0[$1.name] = $1.value ?? "" })
            }
        }

        // ── 2. UTM Override rules (Phase 4) ──
        // Mirror of web's pageManager.ts utmOverride block
        let overrides = sdk.workspaceSettings.overrides
        guard !overrides.isEmpty else { return }

        for override in overrides {
            let isHit: Bool

            switch override.type.uppercased() {
            case "QUERY":
                // Match ALL key-value pairs against URL query params
                isHit = matchQueryOverride(override.keys, components: components)

            case "PATH":
                // Match path segments by index (keys are "0", "1", etc.)
                isHit = matchPathOverride(override.keys, path: url.path)

            case "STORAGE":
                // Match against stored UserDefaults values
                isHit = matchStorageOverride(override.keys)

            default:
                isHit = false
            }

            guard isHit else { continue }

            // Interest child validation (same as web)
            if let overrideInterest = override.interest, !overrideInterest.isEmpty {
                let currentInterest = sdk.interestManager?.effectiveInterest
                if let current = currentInterest {
                    let interests = sdk.workspaceSettings.interestHierarchy?.interests ?? []
                    let isChild = interests.contains { $0.id == overrideInterest && $0.parentId == current }
                    if !isChild { continue }
                } else {
                    continue
                }
            }

            log("UTM override hit: uid=\(override.uid) type=\(override.type)")

            // Apply overrides locally (offline — no server call needed in mobile)
            if let interest = override.interest, !interest.isEmpty {
                sdk.interestManager?.setOverride(interest: interest, durationDays: 30)
            }

            if let segment = override.segment, !segment.isEmpty {
                ProcessorManager.shared.setSegmentOverride(segment)
            }

            // Also call server for server-side state sync (fire-and-forget)
            Task.detached(priority: .utility) { [weak self] in
                await self?.syncOverrideToBackend(overrideUid: override.uid)
            }
        }
    }

    // MARK: - Override matching helpers

    private func matchQueryOverride(_ keys: [String: String], components: URLComponents?) -> Bool {
        guard let queryItems = components?.queryItems, !keys.isEmpty else { return false }
        return keys.allSatisfy { key, pattern in
            let value = queryItems.first { $0.name == key }?.value
            return matchValue(pattern: pattern, value: value)
        }
    }

    private func matchPathOverride(_ keys: [String: String], path: String) -> Bool {
        guard !keys.isEmpty else { return false }
        let segments = path.split(separator: "/").map(String.init)
        return keys.allSatisfy { key, pattern in
            guard let index = Int(key), index < segments.count else { return false }
            return matchValue(pattern: pattern, value: segments[index])
        }
    }

    private func matchStorageOverride(_ keys: [String: String]) -> Bool {
        guard !keys.isEmpty else { return false }
        return keys.allSatisfy { key, pattern in
            let value = UserDefaults.standard.string(forKey: key)
            return matchValue(pattern: pattern, value: value)
        }
    }

    /// Supports exact match and regex patterns (e.g. "/^foo/i")
    private func matchValue(pattern: String, value: String?) -> Bool {
        guard let value = value else { return false }
        // Regex pattern: /pattern/flags
        if pattern.hasPrefix("/"), let lastSlash = pattern.lastIndex(of: "/"), lastSlash > pattern.startIndex {
            let regexStr = String(pattern[pattern.index(after: pattern.startIndex)..<lastSlash])
            let flags = String(pattern[pattern.index(after: lastSlash)...])
            var options: NSRegularExpression.Options = []
            if flags.contains("i") { options.insert(.caseInsensitive) }
            if let regex = try? NSRegularExpression(pattern: regexStr, options: options) {
                return regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
            }
        }
        return value == pattern
    }

    // MARK: - Server sync (fire-and-forget)

    private func syncOverrideToBackend(overrideUid: String) async {
        guard let config = CypienSDK.shared.config else { return }
        var comps = URLComponents(url: config.endpointURL, resolvingAgainstBaseURL: false)
        comps?.path = "/script/utm-overrides"
        comps?.query = nil
        guard let url = comps?.url else { return }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["overrideUid": overrideUid])

        do {
            let (_, response) = try await URLSession.shared.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            log("Override synced uid=\(overrideUid) (status=\(code))")
        } catch {
            log("Override sync error: \(error.localizedDescription)")
        }
    }

    // Reuse ScreenManager matchPath logic without a direct dependency
    private static func matchPath(_ path: String, pattern: String, matchType: CypienPathMatchType) -> Bool {
        let p = path.lowercased(); let pat = pattern.lowercased()
        switch matchType {
        case .contains:    return p.contains(pat)
        case .exact:       return p == pat
        case .startsWith:  return p.hasPrefix(pat)
        case .endsWith:    return p.hasSuffix(pat)
        case .regex:
            return (try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
                .firstMatch(in: path, range: NSRange(path.startIndex..., in: path))) != nil
        }
    }

    private func log(_ msg: String) {
        CypienSDK.shared.log("[DeepLinkManager] \(msg)")
    }

    // MARK: - Test Helpers (Internal use only)

    #if DEBUG
    /// Exposed for unit testing
    func matchQueryOverrideForTest(_ keys: [String: String], components: URLComponents?) -> Bool {
        matchQueryOverride(keys, components: components)
    }

    /// Exposed for unit testing
    func matchPathOverrideForTest(_ keys: [String: String], path: String) -> Bool {
        matchPathOverride(keys, path: path)
    }
    #endif
}

// MARK: - Public API on CypienSDK

extension CypienSDK {

    /// Returns UTM params extracted from the last deep link (for manual use if needed).
    public var deepLinkUTMParams: [String: String]? {
        DeepLinkManager.shared.getStoredUTMParams()
    }
}
