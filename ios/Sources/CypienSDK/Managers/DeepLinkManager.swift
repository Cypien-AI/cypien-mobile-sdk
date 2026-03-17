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

    // MARK: - Workspace override rule matching
    // Mirror of `utmOverride.settings` iteration in pageManager.ts createPageData()
    // Rule types: QUERY (match query params) | PATH (match path segments)

    private func checkOverrideRules(url: URL, components: URLComponents?) {
        guard let overrides = CypienSDK.shared.config?.workspaceSettings?.pageSettings.pages else { return }
        // UTM overrides are stored separately — for now apply segmentOverrides via UTM source match
        // Full override system: use deep link parameters to set segment override via server call
        // (same as web: fetch checkUtmOverrides, apply segmentData.segment / segmentData.interest)
        // In mobile, this is done offline — rules are baked into WorkspaceSettings at init time.

        // Path-based override check: compare path segments against page rules
        let path = url.path
        let matchedRule = overrides.first { rule in
            DeepLinkManager.matchPath(path, pattern: rule.path, matchType: rule.matchType)
        }

        if let rule = matchedRule {
            log("Deep link matched page rule: \(rule.path) → type=\(rule.type.rawValue)")
            // Fire screen_view for matched type immediately
            CypienSDK.shared.trackScreen(path, title: nil, params: components?.queryItems?
                .reduce(into: [String: Any]()) { $0[$1.name] = $1.value ?? "" })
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
}

// MARK: - Public API on CypienSDK

extension CypienSDK {

    /// Call from `application(_:open:options:)` and `scene(_:continue:)`.
    public func handleDeepLink(_ url: URL) {
        guard isInitialized else { return }
        DeepLinkManager.shared.handle(url: url)
    }

    /// Returns UTM params extracted from the last deep link (for manual use if needed).
    public var deepLinkUTMParams: [String: String]? {
        DeepLinkManager.shared.getStoredUTMParams()
    }
}
