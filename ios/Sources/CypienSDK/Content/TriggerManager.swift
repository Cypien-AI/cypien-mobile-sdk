import Foundation

/// Trigger event delivered to developer — popup, banner, toast, bottomSheet, ghostDiv.
/// Developer receives this callback and decides how to render it natively.
public struct CypienTriggerEvent {
    /// Trigger uid (for analytics)
    public let uid: String
    /// Trigger type: "popup", "banner", "toast", "bottomSheet", "ghostDiv"
    public let type: String
    /// Content to display
    public let content: CypienTriggerContent
}

/// Manages condition-based trigger evaluation and delivery.
/// Mobile equivalent of web's popup/banner/ghost div system.
///
/// Flow:
///   1. On screen view → evaluate all trigger configs from workspace settings
///   2. Check conditions (sessionTime, screenView, scrollDepth, inactivity, rageTap, segment, interest)
///   3. Check display limits (maxShowCount, cooldownHours)
///   4. If all pass → deliver CypienTriggerEvent via callback
///
/// Display control persisted in UserDefaults:
///   - Show count per trigger uid
///   - Last shown timestamp per trigger uid
internal final class TriggerManager {

    // MARK: - Constants

    private static let showCountPrefix = "cypien_trigger_count_"
    private static let lastShownPrefix = "cypien_trigger_shown_"

    // MARK: - State

    private var triggerCallbacks: [(CypienTriggerEvent) -> Void] = []

    /// Triggers that already fired this session (prevent duplicate fires)
    private var firedThisSession: Set<String> = []

    // MARK: - Callback Registration

    /// Register a callback for trigger events.
    ///
    /// Usage:
    /// ```swift
    /// CypienSDK.shared.triggers.onTrigger { trigger in
    ///     switch trigger.type {
    ///     case "popup":
    ///         showPopup(title: trigger.content.title, body: trigger.content.body)
    ///     case "banner":
    ///         showBanner(imageUrl: trigger.content.imageUrl, ctaText: trigger.content.ctaText)
    ///     case "bottomSheet":
    ///         showBottomSheet(content: trigger.content)
    ///     default:
    ///         break
    ///     }
    /// }
    /// ```
    func onTrigger(_ callback: @escaping (CypienTriggerEvent) -> Void) {
        triggerCallbacks.append(callback)
    }

    // MARK: - Evaluation

    /// Evaluate all trigger configs for the current screen.
    /// Called internally when `trackScreen()` is invoked.
    func evaluate(forScreen screenName: String) {
        let sdk = CypienSDK.shared
        let triggers = sdk.workspaceSettings.triggers
        guard !triggers.isEmpty else { return }

        let sessionDuration = sdk.sessionManager?.sessionDurationSeconds ?? 0

        for trigger in triggers {
            // Skip if already fired this session
            guard !firedThisSession.contains(trigger.uid) else { continue }

            // Check display limits
            guard canShow(trigger) else { continue }

            // Evaluate all conditions (AND logic — all must pass)
            guard evaluateConditions(trigger.conditions, screenName: screenName, sessionDuration: sessionDuration) else {
                continue
            }

            // Fire trigger
            firedThisSession.insert(trigger.uid)
            recordShow(trigger)

            let event = CypienTriggerEvent(
                uid: trigger.uid,
                type: trigger.type,
                content: trigger.content
            )
            deliverTrigger(event)

            sdk.log("[TriggerManager] Trigger fired: uid=\(trigger.uid) type=\(trigger.type)")
        }
    }

    /// Evaluate triggers for scroll/inactivity changes (called from ScrollTracker/TouchTracker hooks).
    func reevaluate(scrollDepth: Double? = nil, inactivityMs: Double? = nil) {
        let sdk = CypienSDK.shared
        let triggers = sdk.workspaceSettings.triggers
        guard !triggers.isEmpty else { return }

        let sessionDuration = sdk.sessionManager?.sessionDurationSeconds ?? 0
        let currentScreen = sdk.screenManager?.currentScreen?.screen ?? ""

        for trigger in triggers {
            guard !firedThisSession.contains(trigger.uid) else { continue }
            guard canShow(trigger) else { continue }

            // Only reevaluate triggers that have scroll/inactivity conditions
            let hasRelevantCondition = trigger.conditions.contains {
                $0.type == "scrollDepth" || $0.type == "inactivity"
            }
            guard hasRelevantCondition else { continue }

            guard evaluateConditions(trigger.conditions, screenName: currentScreen, sessionDuration: sessionDuration) else {
                continue
            }

            firedThisSession.insert(trigger.uid)
            recordShow(trigger)

            let event = CypienTriggerEvent(uid: trigger.uid, type: trigger.type, content: trigger.content)
            deliverTrigger(event)

            sdk.log("[TriggerManager] Trigger fired (reevaluate): uid=\(trigger.uid) type=\(trigger.type)")
        }
    }

    // MARK: - Condition Evaluation

    private func evaluateConditions(
        _ conditions: [CypienTriggerCondition],
        screenName: String,
        sessionDuration: TimeInterval
    ) -> Bool {
        // Empty conditions = always true
        guard !conditions.isEmpty else { return true }

        for condition in conditions {
            switch condition.type {
            case "screenView":
                // Pattern must match current screen name
                guard let pattern = condition.pattern, !pattern.isEmpty else { continue }
                if !screenName.lowercased().contains(pattern.lowercased()) { return false }

            case "sessionTime":
                if let gte = condition.gte, sessionDuration < gte { return false }
                if let lte = condition.lte, sessionDuration > lte { return false }

            case "scrollDepth":
                let currentScroll = ScrollTracker.shared.currentScrollDepth
                if let gte = condition.gte, currentScroll < gte { return false }
                if let lte = condition.lte, currentScroll > lte { return false }

            case "inactivity":
                let idleMs = TouchTracker.shared.timeSinceLastInteraction * 1000
                if let gte = condition.gte, idleMs < gte { return false }

            case "rageTap":
                let rageTaps = TouchTracker.shared.rageTapCount
                if let gte = condition.gte, Double(rageTaps) < gte { return false }

            case "segmentMatch":
                guard let pattern = condition.pattern, !pattern.isEmpty else { continue }
                let currentSegment = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue ?? ""
                if currentSegment != pattern { return false }

            case "interestMatch":
                guard let pattern = condition.pattern, !pattern.isEmpty else { continue }
                let currentInterest = CypienSDK.shared.interestManager?.effectiveInterest ?? ""
                let subInterests = CypienSDK.shared.interestManager?.subInterests ?? []
                if currentInterest != pattern && !subInterests.contains(pattern) { return false }

            default:
                break // Unknown condition type — skip (don't block)
            }
        }

        return true
    }

    // MARK: - Display Limits

    private func canShow(_ trigger: CypienTriggerConfig) -> Bool {
        let defaults = UserDefaults.standard

        // Check max show count (0 = unlimited)
        if trigger.maxShowCount > 0 {
            let count = defaults.integer(forKey: Self.showCountPrefix + trigger.uid)
            if count >= trigger.maxShowCount { return false }
        }

        // Check cooldown
        if trigger.cooldownHours > 0 {
            let lastShown = defaults.double(forKey: Self.lastShownPrefix + trigger.uid)
            if lastShown > 0 {
                let cooldownSeconds = Double(trigger.cooldownHours) * 3600
                if Date().timeIntervalSince1970 - lastShown < cooldownSeconds { return false }
            }
        }

        return true
    }

    private func recordShow(_ trigger: CypienTriggerConfig) {
        let defaults = UserDefaults.standard
        let countKey = Self.showCountPrefix + trigger.uid
        let shownKey = Self.lastShownPrefix + trigger.uid

        defaults.set(defaults.integer(forKey: countKey) + 1, forKey: countKey)
        defaults.set(Date().timeIntervalSince1970, forKey: shownKey)
    }

    // MARK: - Delivery

    private func deliverTrigger(_ event: CypienTriggerEvent) {
        for cb in triggerCallbacks {
            cb(event)
        }
    }

    // MARK: - Reset

    func resetForNewSession() {
        firedThisSession.removeAll()
    }

    func reset() {
        triggerCallbacks.removeAll()
        firedThisSession.removeAll()
    }
}
