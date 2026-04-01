import Foundation

/// Dynamic content action — delivered to developer via callback.
/// Mobile equivalent of web's ELEMENT_SWAP/ADD/REMOVE/REPLACE actions.
///
/// Since mobile doesn't have DOM, SDK evaluates conditions and produces
/// decisions (show/hide/replace). Developer applies them to native views.
public enum CypienDynamicAction {
    /// Show content in the specified slot tag
    case show(tag: String, content: CypienDynamicContentPayload?)

    /// Hide the specified slot tag
    case hide(tag: String)

    /// Replace content in the specified slot tag
    case replace(tag: String, content: CypienDynamicContentPayload?)
}

/// Manages dynamic content evaluation and action delivery.
/// Mobile equivalent of web's `dynamicContent/` modules.
///
/// Web uses DOM manipulation (swap/add/remove/replace elements).
/// Mobile produces action decisions and delivers them via callbacks.
///
/// Condition evaluation (mirrors web):
///   - screenContains / screenEquals: current screen name matching
///   - sessionTimeGte / sessionTimeLte: session duration in seconds
///   - scrollDepthGte: scroll percentage (from ScrollTracker)
///   - inactivityMs: user idle time
///   - rageTapCount: rage tap detection (from TouchTracker)
///   - interestId / segmentId: user targeting
///   - abTestId: A/B test variant filtering
internal final class DynamicContentManager {

    /// Registered action callbacks
    private var actionCallbacks: [(CypienDynamicAction) -> Void] = []

    /// Tracks which rules have already fired (prevent duplicates)
    private var firedRules: Set<String> = []

    // MARK: - Callback Registration

    /// Register a callback for dynamic content actions.
    ///
    /// Usage:
    /// ```swift
    /// CypienSDK.shared.dynamicContent.onAction { action in
    ///     switch action {
    ///     case .show(let tag, let content):
    ///         bannerView.isHidden = false
    ///         bannerView.loadImage(content?.url)
    ///     case .hide(let tag):
    ///         bannerView.isHidden = true
    ///     case .replace(let tag, let content):
    ///         bannerView.loadImage(content?.url)
    ///     }
    /// }
    /// ```
    func onAction(_ callback: @escaping (CypienDynamicAction) -> Void) {
        actionCallbacks.append(callback)
    }

    // MARK: - Evaluation (called on screen view)

    /// Evaluate all dynamic content rules for the current screen.
    /// Called internally when `trackScreen()` is invoked.
    ///
    /// Web equivalent: `dynamicElementAdd/Remove/Replace/Swap` in dynamicContent/ modules.
    func evaluate(forScreen screenName: String) {
        let sdk = CypienSDK.shared
        let rules = sdk.workspaceSettings.dynamicContents
        guard !rules.isEmpty else { return }

        let currentInterest = sdk.interestManager?.effectiveInterest
        let subInterests = sdk.interestManager?.subInterests ?? []
        let sessionDuration = sdk.sessionManager?.sessionDurationSeconds ?? 0

        for rule in rules {
            // Skip if already fired
            guard !firedRules.contains(rule.uid) else { continue }

            // A/B test filtering: skip if user is in variant for this test
            if let abTestId = rule.abTestId, !abTestId.isEmpty {
                if sdk.abTestManager?.isInVariant(abTestId) == true {
                    continue // Variant assigned — skip this dynamic content
                }
            }

            // Interest filtering
            if let interestId = rule.interestId, !interestId.isEmpty {
                let isMatch = currentInterest == interestId ||
                    subInterests.contains(interestId)
                if currentInterest == nil || !isMatch { continue }
            }

            // Evaluate conditions
            if let conditions = rule.conditions {
                if !evaluateConditions(conditions, screenName: screenName, sessionDuration: sessionDuration) {
                    continue
                }
            }

            // Fire action
            firedRules.insert(rule.uid)
            let action = mapAction(rule: rule)
            deliverAction(action)

            sdk.log("[DynamicContentManager] Rule \(rule.uid) fired: \(rule.action) on tag=\(rule.slotTag)")
        }
    }

    // MARK: - Condition Evaluation

    private func evaluateConditions(
        _ conditions: CypienDynamicConditions,
        screenName: String,
        sessionDuration: TimeInterval
    ) -> Bool {
        // screenContains
        if let pattern = conditions.screenContains, !pattern.isEmpty {
            guard screenName.lowercased().contains(pattern.lowercased()) else { return false }
        }

        // screenEquals
        if let exact = conditions.screenEquals, !exact.isEmpty {
            guard screenName.lowercased() == exact.lowercased() else { return false }
        }

        // sessionTimeGte (seconds)
        if let gte = conditions.sessionTimeGte {
            guard sessionDuration >= gte else { return false }
        }

        // sessionTimeLte (seconds)
        if let lte = conditions.sessionTimeLte {
            guard sessionDuration <= lte else { return false }
        }

        // scrollDepthGte (percentage 0-1)
        if let scrollGte = conditions.scrollDepthGte {
            let currentScroll = ScrollTracker.shared.currentScrollDepth
            guard currentScroll >= scrollGte else { return false }
        }

        // inactivityMs
        if let inactivityMs = conditions.inactivityMs {
            let idleMs = TouchTracker.shared.timeSinceLastInteraction * 1000
            guard idleMs >= inactivityMs else { return false }
        }

        // rageTapCount
        if let rageTapCount = conditions.rageTapCount {
            let currentRageTaps = TouchTracker.shared.rageTapCount
            guard currentRageTaps >= rageTapCount else { return false }
        }

        return true
    }

    // MARK: - Action Mapping

    private func mapAction(rule: CypienDynamicContentRule) -> CypienDynamicAction {
        switch rule.action.lowercased() {
        case "show", "element_add":
            return .show(tag: rule.slotTag, content: rule.content)
        case "hide", "element_remove":
            return .hide(tag: rule.slotTag)
        case "replace", "element_replace", "element_swap":
            return .replace(tag: rule.slotTag, content: rule.content)
        default:
            return .show(tag: rule.slotTag, content: rule.content)
        }
    }

    private func deliverAction(_ action: CypienDynamicAction) {
        for cb in actionCallbacks {
            cb(action)
        }
    }

    // MARK: - Reset

    /// Reset fired rules (e.g. on new session)
    func resetForNewSession() {
        firedRules.removeAll()
    }

    func reset() {
        actionCallbacks.removeAll()
        firedRules.removeAll()
    }
}
