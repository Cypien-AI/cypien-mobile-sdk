import Foundation

/// GA4Bridge — Firebase Analytics integration for Cypien iOS SDK.
///
/// Automatically forwards Cypien events to GA4 via Firebase Analytics SDK.
/// Maps Cypien analytics fields (segment, pattern, bounce_risk, intent) to
/// GA4 custom event parameters (cypien_*) — identical to the web client script.
///
/// Firebase dependency is NOT linked at compile time — uses runtime reflection.
/// If the host app doesn't include Firebase, this bridge gracefully does nothing.
///
/// GA4 Custom Parameters sent:
///   cypien_active, cypien_segment, cypien_intent, cypien_pattern,
///   cypien_bounce_risk, cypien_user_id, cypien_interest, cypien_variant
///
/// GA4 User Properties set (once):
///   cypien_active = "true", cypien_user_id = <UUID>
///
/// GA4 Native user_id set (once):
///   Analytics.setUserID(cypienUserId)
internal final class GA4Bridge {

    static let shared = GA4Bridge()

    private var firebaseAvailable: Bool?
    private var userPropertiesSet = false
    private var sessionInitFired = false

    /// Firebase Analytics class reference (loaded via runtime reflection)
    private var analyticsClass: AnyClass?

    private init() {}

    // MARK: - Firebase Detection

    /// Check if Firebase Analytics is available at runtime. Cached after first check.
    func isAvailable() -> Bool {
        if let available = firebaseAvailable { return available }

        analyticsClass = NSClassFromString("FIRAnalytics")
        firebaseAvailable = analyticsClass != nil

        if firebaseAvailable == false {
            log("Firebase Analytics not found — GA4 bridge disabled")
        }
        return firebaseAvailable!
    }

    private func isFirebaseAvailable() -> Bool { isAvailable() }

    // MARK: - User Properties

    /// Set GA4 native user_id and user-scoped properties.
    /// Called once when user ID becomes available.
    func setUserProperties(userId: String) {
        guard isFirebaseAvailable(), !userPropertiesSet else { return }

        guard let cls = analyticsClass else { return }

        // Analytics.setUserID(userId)
        let setUserID = NSSelectorFromString("setUserID:")
        if cls.responds(to: setUserID) {
            _ = (cls as AnyObject).perform(setUserID, with: userId)
        }

        // Analytics.setUserProperty("true", forName: "cypien_active")
        let setUserProperty = NSSelectorFromString("setUserPropertyString:forName:")
        if cls.responds(to: setUserProperty) {
            _ = (cls as AnyObject).perform(setUserProperty, with: "true", with: "cypien_active")
            _ = (cls as AnyObject).perform(setUserProperty, with: userId, with: "cypien_user_id")

            // User-scoped interest dimensions
            if let interest = CypienSDK.shared.interestManager?.effectiveInterest, !interest.isEmpty {
                _ = (cls as AnyObject).perform(setUserProperty, with: interest, with: "cypien_interest")
                // Resolve interest name from hierarchy
                let hierarchy = CypienSDK.shared.workspaceSettings.interestHierarchy?.interests ?? []
                let entry = hierarchy.first { node in
                    (node.secondId != nil && String(node.secondId!) == interest) || node.id == interest
                }
                if let name = entry?.name, !name.isEmpty {
                    _ = (cls as AnyObject).perform(setUserProperty, with: name, with: "cypien_interest_name")
                }
            }
        }

        userPropertiesSet = true
        log("GA4 user properties set: \(userId)")
    }

    // MARK: - Log Events

    /// Forward a batch of Cypien events to GA4 Firebase Analytics.
    func logEvents(_ events: [[String: Any]]) {
        guard isFirebaseAvailable(), !events.isEmpty else { return }

        // Set user properties from first event
        if !userPropertiesSet, let userId = events.first?["user_id"] as? String, !userId.isEmpty {
            setUserProperties(userId: userId)
        }

        // Fire session init
        if !sessionInitFired, let first = events.first {
            fireCypienSessionInit(sampleEvent: first)
        }

        for event in events {
            logEvent(event)
        }
    }

    /// Forward a single Cypien event to GA4.
    private func logEvent(_ event: [String: Any]) {
        guard let cls = analyticsClass,
              let eventName = event["event"] as? String else { return }

        let params = buildGA4Params(event)

        // Analytics.logEvent(eventName, parameters: params)
        let logEventSel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: logEventSel) {
            _ = (cls as AnyObject).perform(logEventSel, with: eventName, with: params)
        }
    }

    // MARK: - Session Init

    /// Fire cypien_session_init event — mirrors web client's fireCypienSessionInit().
    private func fireCypienSessionInit(sampleEvent: [String: Any]) {
        guard let cls = analyticsClass else { return }

        let params: [String: Any] = [
            "cypien_active": "true",
            "cypien_segment": sampleEvent["segment_dominant"] as? String ?? "",
            "cypien_intent": mapIntent(sampleEvent["conversion_intent"]),
            "cypien_workspace": CypienSDK.shared.config?.workspaceId ?? "",
            "non_interaction": "true"
        ]

        let logEventSel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: logEventSel) {
            _ = (cls as AnyObject).perform(logEventSel, with: "cypien_session_init", with: params)
        }

        sessionInitFired = true
        log("cypien_session_init fired")
    }

    /// Reset session state (call on new session start)
    func onNewSession() {
        sessionInitFired = false
    }

    // MARK: - Parameter Mapping

    /// Build GA4 parameters from Cypien event payload.
    private func buildGA4Params(_ event: [String: Any]) -> [String: Any] {
        var params: [String: Any] = [
            "cypien_active": "true"
        ]

        // Workspace — required for GA4 sync filtering in calculation engine
        if let workspaceId = CypienSDK.shared.config?.workspaceId, !workspaceId.isEmpty {
            params["cypien_workspace"] = workspaceId
        }

        // Segment
        if let segment = event["segment_dominant"] as? String, !segment.isEmpty {
            params["cypien_segment"] = segment
        }

        // Intent
        params["cypien_intent"] = mapIntent(event["conversion_intent"])

        // Pattern
        if let pattern = event["pattern_dominant"] as? String, !pattern.isEmpty {
            params["cypien_pattern"] = pattern
        }

        // Bounce risk
        params["cypien_bounce_risk"] = mapBounceRisk(event["bounce_risk"])

        // User ID
        if let userId = event["user_id"] as? String, !userId.isEmpty {
            params["cypien_user_id"] = userId
        }

        // Interest
        if let interest = event["cypien_interest"] as? String, !interest.isEmpty {
            params["cypien_interest"] = interest
        } else if let props = event["user_properties"] as? [String: Any],
                  let interest = props["cypien_interest"] as? String, !interest.isEmpty {
            params["cypien_interest"] = interest
        }

        // Interest name — resolve from interest hierarchy
        if let interest = params["cypien_interest"] as? String, !interest.isEmpty {
            let hierarchy = CypienSDK.shared.workspaceSettings.interestHierarchy?.interests ?? []
            let entry = hierarchy.first { node in
                (node.secondId != nil && String(node.secondId!) == String(interest)) ||
                String(node.id) == String(interest)
            }
            if let name = entry?.name, !name.isEmpty {
                params["cypien_interest_name"] = name
            }
        }

        // Sub-interests — comma-separated child interest IDs
        let subInterests = CypienSDK.shared.interestManager?.subInterests ?? []
        if !subInterests.isEmpty {
            params["cypien_sub_interests"] = subInterests.joined(separator: ",")
        }

        // Content module — set when description/image content is active
        if let contentModule = event["content_module"] as? String, !contentModule.isEmpty {
            params["content_module"] = contentModule
        }

        // Product description interest — set during personalized content delivery
        if let pdInterestId = event["product_description_interest_id"] as? String, !pdInterestId.isEmpty {
            params["product_description_interest_id"] = pdInterestId
        }
        if let pdInterest = event["product_description_interest"] as? String, !pdInterest.isEmpty {
            params["product_description_interest"] = pdInterest
        }

        // Variant
        if let variant = event["cypien_variant"] as? String, !variant.isEmpty {
            params["cypien_variant"] = variant
        } else if let props = event["user_properties"] as? [String: Any],
                  let variant = props["cypien_variant"] as? String, !variant.isEmpty {
            params["cypien_variant"] = variant
        }

        // Standard GA4 e-commerce params
        if let value = event["value"] as? Double { params["value"] = value }
        if let currency = event["currency"] as? String { params["currency"] = currency }
        if let txId = event["transaction_id"] as? String { params["transaction_id"] = txId }

        // Items
        if let items = event["items"] as? [[String: Any]], !items.isEmpty {
            params["items"] = items.map { item -> [String: Any] in
                var ga4Item: [String: Any] = [:]
                if let v = item["item_id"] as? String { ga4Item["item_id"] = v }
                if let v = item["item_name"] as? String { ga4Item["item_name"] = v }
                if let v = item["item_category"] as? String { ga4Item["item_category"] = v }
                if let v = item["item_brand"] as? String { ga4Item["item_brand"] = v }
                if let v = item["price"] as? Double { ga4Item["price"] = v }
                if let v = item["quantity"] as? Int { ga4Item["quantity"] = v }
                return ga4Item
            }
        }

        return params
    }

    /// Convert numeric conversion_intent (0.0-1.0) to low/medium/high
    private func mapIntent(_ value: Any?) -> String {
        guard let score = value as? Double else { return "low" }
        if score >= 0.6 { return "high" }
        if score >= 0.3 { return "medium" }
        return "low"
    }

    /// Convert numeric bounce_risk (0.0-1.0) to low/medium/high
    private func mapBounceRisk(_ value: Any?) -> String {
        guard let score = value as? Double else { return "medium" }
        if score >= 0.7 { return "high" }
        if score >= 0.4 { return "medium" }
        return "low"
    }

    private func log(_ msg: String) {
        CypienSDK.shared.log("[GA4Bridge] \(msg)")
    }
}
