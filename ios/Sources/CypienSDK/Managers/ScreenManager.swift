import Foundation

/// Resolves screen names to `CypienScreenType` and tracks screen view lifecycle.
/// Direct mobile equivalent of `pageManager.ts` — specifically `matchPath()`,
/// `createPageData()`, and `autoTrackGA4PageEvents()`.
internal final class ScreenManager {

    // MARK: - State

    private var storedCurrentScreen: CypienScreenTrack?
    private var storedScreenHistory: [CypienScreenTrack] = []
    private let lock = NSLock()

    var currentScreen: CypienScreenTrack? {
        lock.lock(); defer { lock.unlock() }
        return storedCurrentScreen
    }

    var screenHistory: [CypienScreenTrack] {
        lock.lock(); defer { lock.unlock() }
        return storedScreenHistory
    }

    private let settingsProvider: () -> CypienWorkspaceSettings
    private weak var conversionManager: ConversionManager?
    var onScreenTracked: ((String, CypienScreenType) -> Void)?

    // MARK: - Init

    init(settingsProvider: @escaping () -> CypienWorkspaceSettings) {
        self.settingsProvider = settingsProvider
    }

    func setConversionManager(_ mgr: ConversionManager) {
        self.conversionManager = mgr
    }

    // MARK: - Track Screen

    func trackScreen(_ screenName: String, title: String?, params: [String: Any]?) {
        let workspace = settingsProvider()
        let settings = workspace.pageSettings

        // Excluded screen check — mirror of excludePaths in pageManager.ts
        let isExcluded = settings.excludePaths.contains { pattern in
            matchPath(screenName, pattern: pattern, matchType: .regex)
        }
        guard !isExcluded else {
            log("Screen excluded: \(screenName)")
            return
        }

        // Resolve screen type using workspace rules (mirror: pageType in pageManager.ts)
        let resolvedType = resolveScreenType(screenName, rules: settings.pages)

        // Build path segments (mirror: path_1…path_10 split by "/")
        let segments = screenName
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            .split(separator: "/")
            .map(String.init)

        // Build query params from params dict
        let queryParams = params?.compactMapValues { "\($0)" } ?? [:]

        // isCypienProduct — mirror of web's cypienProductUrls check in pageManager.ts
        let cypienUrls = workspace.cypienProductUrls
        let isCypienProduct = cypienUrls.contains { url in
            screenName.contains(url) || url.contains(screenName)
        }

        lock.lock()
        finalizeCurrentScreenLocked()
        let track = CypienScreenTrack(
            screen: screenName,
            screenType: resolvedType,
            title: title,
            pathSegments: segments,
            queryParams: queryParams,
            startTime: Date().timeIntervalSince1970 * 1000,
            previousScreen: storedCurrentScreen?.screen,
            isCypienProduct: isCypienProduct
        )
        storedCurrentScreen = track
        storedScreenHistory.append(track)
        lock.unlock()

        log("trackScreen: \(screenName) type=\(resolvedType.rawValue)")

        // Auto-track GA4 screen_view event (mirror: trackPageView in pageManager.ts)
        conversionManager?.autoTrackScreenView(screenTrack: track, extraParams: params)

        // Auto-track GA4 events based on screen type (mirror: autoTrackGA4PageEvents)
        conversionManager?.autoTrackGA4ScreenEvents(screenTrack: track)

        // Auto-trigger conversion rules for this screen
        checkScreenConversionRules(screenName: screenName)

        // ── Auto-evaluate content, triggers, dynamic content ──────────────────
        // Called here so developer only needs trackScreen() — no manual evaluate() needed.
        // All managers use dedup sets (firedThisSession, firedRules) → double-call safe.
        onScreenTracked?(screenName, resolvedType)
    }

    // MARK: - Screen Finalization

    private func finalizeCurrentScreenLocked() {
        guard var screen = storedCurrentScreen else { return }
        let now = Date().timeIntervalSince1970 * 1000
        screen.endTime = now
        screen.sessionTimeMS = now - screen.startTime

        // Replace last entry in history with finalized version
        if !storedScreenHistory.isEmpty {
            storedScreenHistory[storedScreenHistory.count - 1] = screen
        }
        storedCurrentScreen = screen
    }

    // MARK: - Screen Type Resolution
    // Mirror of `workspacePages.pages.find(x => matchPath(...))`  in pageManager.ts

    func resolveScreenType(_ screenName: String) -> CypienScreenType {
        resolveScreenType(screenName, rules: settingsProvider().pageSettings.pages)
    }

    private func resolveScreenType(_ screenName: String, rules: [CypienPageRule]) -> CypienScreenType {
        let matched = rules.first { rule in
            matchPath(screenName, pattern: rule.path, matchType: rule.matchType)
        }
        return matched?.type ?? .other
    }

    // MARK: - Path Matching
    // Mirror of `matchPath()` in pageManager.ts — identical logic, applied to screen names

    func matchPath(_ path: String, pattern: String, matchType: CypienPathMatchType) -> Bool {
        let p = path.lowercased()
        let pat = pattern.lowercased()

        switch matchType {
        case .contains:
            return p.contains(pat)

        case .exact:
            return p == pat

        case .startsWith:
            return p.hasPrefix(pat)

        case .endsWith:
            return p.hasSuffix(pat)

        case .regex:
            do {
                let regex = try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
                let range = NSRange(path.startIndex..., in: path)
                return regex.firstMatch(in: path, options: [], range: range) != nil
            } catch {
                // Invalid regex — fall back to contains (same as pageManager.ts)
                log("Invalid regex pattern '\(pattern)', falling back to contains")
                return p.contains(pat)
            }
        }
    }

    // MARK: - Conversion Rule Check
    // Mirror of page-based auto-conversion in workspaceConversionSettings.pages

    private func checkScreenConversionRules(screenName: String) {
        let rules = settingsProvider().conversionSettings.screens
        for rule in rules {
            if matchPath(screenName, pattern: rule.path, matchType: rule.matchType) {
                log("Auto-conversion triggered for screen '\(screenName)': \(rule.type.rawValue)")
                conversionManager?.track(
                    event: rule.type.rawValue,
                    parameters: ["screen_name": screenName]
                )
            }
        }
    }

    // MARK: - Element Tap Tracking
    // Mirror of button xPath matching — uses accessibilityIdentifier instead

    func trackElementTap(elementId: String, params: [String: Any]? = nil) {
        let rules = settingsProvider().conversionSettings.elements
        for rule in rules where rule.elementId == elementId {
            log("Element conversion triggered: elementId=\(elementId) event=\(rule.type.rawValue)")
            var merged: [String: Any] = ["element_id": elementId]
            params?.forEach { merged[$0.key] = $0.value }
            conversionManager?.track(event: rule.type.rawValue, parameters: merged)
        }
    }

    // MARK: - Network Pattern Check
    // Mirror of workspaceConversionSettings.fetchs

    func checkNetworkPattern(url: String) {
        let rules = settingsProvider().conversionSettings.networkPatterns
        for rule in rules {
            let matched = matchPath(url, pattern: rule.urlPattern, matchType: .contains)
            if matched, let type = rule.type {
                log("Network conversion triggered: url=\(url) event=\(type.rawValue)")
                conversionManager?.track(
                    event: type.rawValue,
                    parameters: ["network_url": url]
                )
            }
        }
    }

    // MARK: - Helpers

    func resetForNewSession() {
        lock.lock(); defer { lock.unlock() }
        guard let current = storedCurrentScreen else {
            storedScreenHistory.removeAll()
            return
        }
        let reset = CypienScreenTrack(
            screen: current.screen,
            screenType: current.screenType,
            title: current.title,
            pathSegments: current.pathSegments,
            queryParams: current.queryParams,
            startTime: Date().timeIntervalSince1970 * 1000,
            previousScreen: nil,
            isCypienProduct: current.isCypienProduct
        )
        storedCurrentScreen = reset
        storedScreenHistory = [reset]
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        storedCurrentScreen = nil
        storedScreenHistory.removeAll()
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[ScreenManager] \(msg)")
    }
}
