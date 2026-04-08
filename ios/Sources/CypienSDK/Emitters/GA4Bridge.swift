import Foundation

/// GA4Bridge — Firebase Analytics integration for Cypien iOS SDK.
///
/// Forwards all tracked events to Firebase GA4 with standard e-commerce parameters
/// plus Cypien custom dimensions (cypien_workspace, cypien_segment, etc.).
///
/// Firebase is NOT imported at compile time — uses runtime reflection (NSClassFromString).
/// If the host app doesn't include Firebase, this bridge gracefully does nothing.
internal final class GA4Bridge {

    static let shared = GA4Bridge()

    private var firebaseAvailable: Bool?
    private var userPropertiesSet = false
    private var sessionInitFired = false
    private var analyticsClass: AnyClass?

    private init() {}

    // MARK: - Firebase Detection

    func isAvailable() -> Bool {
        if let available = firebaseAvailable { return available }
        analyticsClass = NSClassFromString("FIRAnalytics")
        firebaseAvailable = analyticsClass != nil
        if firebaseAvailable == true {
            log("✅ Firebase Analytics found (FIRAnalytics) — GA4 bridge active")
        } else {
            log("⚠️ Firebase Analytics not found — GA4 bridge disabled (add FirebaseAnalytics via SPM)")
        }
        return firebaseAvailable!
    }

    func onNewSession() {
        sessionInitFired = false
    }

    // MARK: - Log Events
    // Called by Emitter on every flush with raw event list.
    // Each event: {"event": String, "user_id": String, "items": [...], "currency": String, ...}

    func logEvents(_ events: [[String: Any]]) {
        guard isAvailable(), !events.isEmpty else { return }

        let userId = events.compactMap { $0["user_id"] as? String }.first(where: { !$0.isEmpty }) ?? ""

        // Set GA4 user properties once per session
        if !userPropertiesSet, !userId.isEmpty {
            setUserProperties(userId: userId)
        }

        // Fire cypien_session_init once per session
        if !sessionInitFired {
            fireCypienSessionInit(userId: userId)
        }

        // Fire each event as a standard GA4 event with cypien_* dimensions
        for event in events {
            guard let name = event["event"] as? String else { continue }
            fireEvent(name: name, from: event)
        }
    }

    // MARK: - Fire single event

    private func fireEvent(name: String, from event: [String: Any]) {
        guard let cls = analyticsClass else { return }

        var params = cypienParams(from: event)

        // Standard GA4 e-commerce parameters
        if let value    = event["value"]          as? Double  { params["value"]          = value }
        if let currency = event["currency"]        as? String  { params["currency"]       = currency }
        if let txId     = event["transaction_id"]  as? String  { params["transaction_id"] = txId }
        if let shipping = event["shipping"]        as? Double  { params["shipping"]       = shipping }
        if let tax      = event["tax"]             as? Double  { params["tax"]            = tax }
        if let items    = event["items"]                       { params["items"]          = items }
        if let screen   = event["screen_name"]     as? String  { params["screen_name"]    = screen }
        if let title    = event["screen_title"]    as? String  { params["screen_class"]   = title }
        if let search   = event["search_term"]     as? String  { params["search_term"]    = search }
        if let listName = event["item_list_name"]  as? String  { params["item_list_name"] = listName }
        if let listId   = event["item_list_id"]    as? String  { params["item_list_id"]   = listId }
        if let coupon   = event["coupon"]          as? String  { params["coupon"]         = coupon }
        if let method   = event["payment_type"]    as? String  { params["payment_type"]   = method }
        if let formId   = event["form_id"]         as? String  { params["form_id"]        = formId }

        let sel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: sel) {
            _ = (cls as AnyObject).perform(sel, with: name, with: params)
            log("🔥 \(name) workspace=\(params["cypien_workspace"] ?? "—") segment=\(params["cypien_segment"] ?? "—")")
        }
    }

    // MARK: - cypien_session_init

    private func fireCypienSessionInit(userId: String) {
        guard let cls = analyticsClass else { return }

        var params: [String: Any] = cypienParams(from: [:])
        params["non_interaction"] = "true"
        if !userId.isEmpty { params["cypien_user_id"] = userId }

        let sel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: sel) {
            _ = (cls as AnyObject).perform(sel, with: "cypien_session_init", with: params)
            log("🔥 cypien_session_init userId=\(userId.isEmpty ? "—" : userId)")
        }
        sessionInitFired = true
    }

    // MARK: - User Properties

    private func setUserProperties(userId: String) {
        guard let cls = analyticsClass else { return }

        let setID  = NSSelectorFromString("setUserID:")
        let setProp = NSSelectorFromString("setUserPropertyString:forName:")

        if cls.responds(to: setID) {
            _ = (cls as AnyObject).perform(setID, with: userId)
        }

        if cls.responds(to: setProp) {
            _ = (cls as AnyObject).perform(setProp, with: "true",   with: "cypien_active")
            _ = (cls as AnyObject).perform(setProp, with: userId,   with: "cypien_user_id")

            let workspace = CypienSDK.shared.workspaceSettings.workspaceSpace
                         ?? CypienSDK.shared.config?.workspaceId ?? ""
            if !workspace.isEmpty {
                _ = (cls as AnyObject).perform(setProp, with: workspace, with: "cypien_workspace")
            }

            if let interest = CypienSDK.shared.interestManager?.effectiveInterest, !interest.isEmpty {
                _ = (cls as AnyObject).perform(setProp, with: interest, with: "cypien_interest")
            }
        }
        userPropertiesSet = true
    }

    // MARK: - Cypien Custom Dimensions

    private func cypienParams(from event: [String: Any]) -> [String: Any] {
        var p: [String: Any] = ["cypien_active": "true"]

        // Platform
        p["cypien_platform"] = "ios"

        // Workspace identifier
        let workspace = CypienSDK.shared.workspaceSettings.workspaceSpace
                     ?? CypienSDK.shared.config?.workspaceId ?? ""
        if !workspace.isEmpty { p["cypien_workspace"] = workspace }

        // User ID
        if let uid = event["user_id"] as? String, !uid.isEmpty {
            p["cypien_user_id"] = uid
        }

        // Segment (from live ProcessorManager)
        if let seg = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue, !seg.isEmpty {
            p["cypien_segment"] = seg
        }

        // Pattern
        if let pat = ProcessorManager.shared.latestPattern?.dominantPattern.rawValue, !pat.isEmpty {
            p["cypien_pattern"] = pat
        }

        // Bounce risk & intent (from event payload set by ProcessorManager.analyticsPayload)
        if let scores = event["segmentScores"] as? [String: Any],
           let intent = scores["conversion_intent"] as? Double {
            p["cypien_intent"] = mapIntent(intent)
        } else if let intent = event["conversionIntent"] as? Double {
            p["cypien_intent"] = mapIntent(intent)
        }

        if let bounceRisk = event["bounceRisk"] as? Double {
            p["cypien_bounce_risk"] = mapBounceRisk(bounceRisk)
        }

        // Interest
        let interest = CypienSDK.shared.interestManager?.effectiveInterest ?? ""
        if !interest.isEmpty && interest != "-1" {
            p["cypien_interest"] = interest

            let hierarchy = CypienSDK.shared.workspaceSettings.interestHierarchy?.interests ?? []
            if let entry = hierarchy.first(where: {
                (($0.secondId != nil) && String($0.secondId!) == interest) || $0.id == interest
            }), !entry.name.isEmpty {
                p["cypien_interest_name"] = entry.name
            }
        }

        // A/B variant
        if let variants = event["cyVariant"] as? [[String: String]],
           let first = variants.first {
            let uid = first["experiment_id"] ?? ""
            let vid = first["variant_id"] ?? ""
            if !uid.isEmpty { p["cypien_variant"] = "\(uid):\(vid)" }
        }

        return p
    }

    // MARK: - Helpers

    private func mapIntent(_ value: Any?) -> String {
        guard let score = value as? Double else { return "low" }
        if score >= 0.6 { return "high" }
        if score >= 0.3 { return "medium" }
        return "low"
    }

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
