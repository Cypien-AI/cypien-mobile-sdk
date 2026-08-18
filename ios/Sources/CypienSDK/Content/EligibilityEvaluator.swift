import Foundation

/// Evaluates workspace targeting against one snapshot of runtime state.
internal struct EligibilityEvaluator {
    let screenName: String
    let sessionDuration: TimeInterval
    let scrollDepth: Double
    let inactivityMs: TimeInterval
    let rageTapCount: Int
    let currentInterest: String?
    let subInterests: Set<String>
    let currentSegment: String?
    let hasFiredEvent: (String) -> Bool
    let isInVariant: (String) -> Bool?

    static func current(forScreen screenName: String) -> Self {
        let sdk = Cypien.shared
        return Self(
            screenName: screenName,
            sessionDuration: sdk.sessionManager?.sessionDurationSeconds ?? 0,
            scrollDepth: ScrollTracker.shared.currentScrollDepth,
            inactivityMs: TouchTracker.shared.timeSinceLastInteraction * 1000,
            rageTapCount: TouchTracker.shared.rageTapCount,
            currentInterest: sdk.interestManager?.effectiveInterest,
            subInterests: Set(sdk.interestManager?.subInterests ?? []),
            currentSegment: ProcessorManager.shared.latestSegment?.dominantSegment.rawValue,
            hasFiredEvent: { ProcessorManager.shared.hasFiredEvent($0) },
            isInVariant: { sdk.abTestManager?.isInVariant($0) }
        )
    }

    func isEligible(_ rule: CypienDynamicContentRule) -> Bool {
        if let test = rule.abTestId, !test.isEmpty, isInVariant(test) == true { return false }
        if let interest = rule.interestId, !interest.isEmpty,
           currentInterest == nil || (currentInterest != interest && !subInterests.contains(interest)) { return false }
        return matches(rule.conditions)
    }

    func isEligible(_ listing: CypienDynamicListing) -> Bool {
        guard listing.isMobileEnabled else { return false }
        if listing.audience?.allSegments != true {
            let audience = listing.audience?.segmentIds ?? []
            let ids = audience.isEmpty ? [listing.segmentId].compactMap { $0 } : audience
            if !ids.isEmpty {
                let matches = currentInterest.map(ids.contains) == true || !Set(ids).isDisjoint(with: subInterests)
                let excludes = listing.audience?.mode.lowercased() == "exclude"
                if matches == excludes { return false }
            }
        }
        return matches(listing.conditions)
    }

    func isEligible(_ trigger: CypienTriggerConfig) -> Bool {
        trigger.conditions.allSatisfy { condition in
            switch condition.type {
            case "screenView":
                guard let pattern = condition.pattern, !pattern.isEmpty else { return true }
                return screenName.lowercased().contains(pattern.lowercased())
            case "sessionTime":
                return within(sessionDuration, condition)
            case "scrollDepth":
                return within(scrollDepth, condition)
            case "inactivity":
                return condition.gte.map { inactivityMs >= $0 } ?? true
            case "rageTap":
                return condition.gte.map { Double(rageTapCount) >= $0 } ?? true
            case "eventFired":
                return condition.pattern.map { $0.isEmpty || hasFiredEvent($0) } ?? true
            case "segmentMatch":
                return condition.pattern.map { $0.isEmpty || currentSegment == $0 } ?? true
            case "interestMatch":
                return condition.pattern.map {
                    $0.isEmpty || currentInterest == $0 || subInterests.contains($0)
                } ?? true
            default:
                return true
            }
        }
    }

    private func matches(_ conditions: CypienDynamicConditions?) -> Bool {
        guard let conditions else { return true }
        if let pattern = conditions.screenContains, !pattern.isEmpty,
           !screenName.lowercased().contains(pattern.lowercased()) { return false }
        if let exact = conditions.screenEquals, !exact.isEmpty,
           screenName.lowercased() != exact.lowercased() { return false }
        if let minimum = conditions.sessionTimeGte, sessionDuration < minimum { return false }
        if let maximum = conditions.sessionTimeLte, sessionDuration > maximum { return false }
        if let minimum = conditions.scrollDepthGte, scrollDepth < minimum { return false }
        if let minimum = conditions.inactivityMs, inactivityMs < minimum { return false }
        if let minimum = conditions.rageTapCount, rageTapCount < minimum { return false }
        return true
    }

    private func within(_ value: Double, _ condition: CypienTriggerCondition) -> Bool {
        (condition.gte.map { value >= $0 } ?? true) && (condition.lte.map { value <= $0 } ?? true)
    }
}
