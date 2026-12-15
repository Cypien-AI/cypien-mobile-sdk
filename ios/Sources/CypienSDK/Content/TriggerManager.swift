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
    private static let suiteName = "io.cypien.sdk"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = UserDefaults(suiteName: TriggerManager.suiteName) ?? .standard) {
        self.defaults = defaults
    }

    // MARK: - State

    private var triggerCallbacks: [(CypienTriggerEvent) -> Void] = []
    private var reevaluationTimer: Timer?
    private var isRunning = true

    /// Triggers that already fired this session (prevent duplicate fires)
    private var firedThisSession: Set<String> = []

    // MARK: - Callback Registration

    /// Register a callback for trigger events.
    ///
    /// Usage:
    /// ```swift
    /// Cypien.shared.triggers.onTrigger { trigger in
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
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.onTrigger(callback) }
            return
        }
        triggerCallbacks.append(callback)
        guard !Cypien.shared.isOptedOut else { return }
        start()

        // A screen may have been tracked before the UI installed its handler.
        if let screenName = Cypien.shared.screenManager?.currentScreen?.screen {
            evaluate(forScreen: screenName)
        }
    }

    // MARK: - Evaluation

    /// Evaluate all trigger configs for the current screen.
    /// Called internally when `trackScreen()` is invoked.
    func evaluate(forScreen screenName: String) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.evaluate(forScreen: screenName) }
            return
        }
        evaluateCurrentState(screenName: screenName)
    }

    /// Re-evaluate after state changes that do not produce a screen view.
    func reevaluate() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.reevaluate() }
            return
        }
        evaluateCurrentState(screenName: Cypien.shared.screenManager?.currentScreen?.screen ?? "")
    }

    private func evaluateCurrentState(screenName: String) {
        let sdk = Cypien.shared
        guard !sdk.isOptedOut else { return }
        let triggers = sdk.workspaceSettings.triggers
        guard !triggers.isEmpty else { return }

        let eligibility = EligibilityEvaluator.current(forScreen: screenName)

        for trigger in triggers {
            // Skip if already fired this session
            guard !firedThisSession.contains(trigger.uid) else { continue }

            // Check display limits
            guard canShow(trigger) else { continue }

            guard eligibility.isEligible(trigger) else { continue }

            let event = CypienTriggerEvent(
                uid: trigger.uid,
                type: trigger.type,
                content: trigger.content
            )
            guard deliverTrigger(event) else { continue }

            firedThisSession.insert(trigger.uid)
            recordShow(trigger)

            sdk.log("[TriggerManager] Trigger fired: uid=\(trigger.uid) type=\(trigger.type)")
        }
    }

    // MARK: - Display Limits

    private func canShow(_ trigger: CypienTriggerConfig) -> Bool {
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
        let countKey = Self.showCountPrefix + trigger.uid
        let shownKey = Self.lastShownPrefix + trigger.uid

        defaults.set(defaults.integer(forKey: countKey) + 1, forKey: countKey)
        defaults.set(Date().timeIntervalSince1970, forKey: shownKey)
    }

    // MARK: - Delivery

    @discardableResult
    private func deliverTrigger(_ event: CypienTriggerEvent) -> Bool {
        guard !triggerCallbacks.isEmpty else { return false }
        for cb in triggerCallbacks {
            cb(event)
        }
        return true
    }

    func showDebugTrigger(type: String, content: CypienTriggerContent) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.showDebugTrigger(type: type, content: content) }
            return
        }
        _ = deliverTrigger(CypienTriggerEvent(uid: "debug-\(type)", type: type, content: content))
    }

    private func startReevaluationTimer() {
        guard isRunning, requiresClockReevaluation, reevaluationTimer == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning, self.reevaluationTimer == nil else { return }
            self.reevaluationTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                self?.reevaluate()
            }
        }
    }

    private var requiresClockReevaluation: Bool {
        Cypien.shared.workspaceSettings.triggers.contains { trigger in
            trigger.conditions.contains { $0.type == "sessionTime" || $0.type == "inactivity" }
        }
    }

    // MARK: - Reset

    func resetForNewSession() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.resetForNewSession() }
            return
        }
        firedThisSession.removeAll()
    }

    func reset() {
        stop()
        firedThisSession.removeAll()
        for key in defaults.dictionaryRepresentation().keys
            where key.hasPrefix(Self.showCountPrefix) || key.hasPrefix(Self.lastShownPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    func start() {
        guard !triggerCallbacks.isEmpty, !Cypien.shared.isOptedOut else { return }
        isRunning = true
        if requiresClockReevaluation {
            startReevaluationTimer()
        } else {
            reevaluationTimer?.invalidate()
            reevaluationTimer = nil
        }
    }

    func stop() {
        isRunning = false
        reevaluationTimer?.invalidate()
        reevaluationTimer = nil
    }
}
