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

        if firebaseAvailable == true {
            log("✅ Firebase Analytics found (FIRAnalytics) — GA4 bridge active")
        } else {
            log("⚠️ Firebase Analytics not found — GA4 bridge disabled (add FirebaseAnalytics via SPM)")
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

            // cypien_workspace — workspace domain/space string (mirrors web SDK user property)
            // Falls back to numeric workspaceId if space string is not yet available
            let workspaceSpace = CypienSDK.shared.workspaceSettings.workspaceSpace
                                 ?? CypienSDK.shared.config?.workspaceId
                                 ?? ""
            if !workspaceSpace.isEmpty {
                _ = (cls as AnyObject).perform(setUserProperty, with: workspaceSpace, with: "cypien_workspace")
            }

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

    /// Called by Emitter on every flush — processes a batch of Cypien payloads.
    /// Mirrors web's GA4Tracker: fires cypien_session_init + all conversion events with cypien_* params.
    func logEvents(_ payloads: [[String: Any]]) {
        guard isFirebaseAvailable(), !payloads.isEmpty else {
            if !isFirebaseAvailable() { log("⚠️ logEvents skipped — Firebase not available") }
            return
        }

        guard let payload = payloads.last else { return }

        let userId = payload["userId"] as? String ?? "—"
        log("📊 logEvents — \(payloads.count) payload(s), userId=\(userId)")

        // Set user properties once (user_id, cypien_active, cypien_interest, cypien_interest_name)
        if !userPropertiesSet, let uid = payload["userId"] as? String, !uid.isEmpty {
            setUserProperties(userId: uid)
        }

        // Fire cypien_session_init once per session (mirrors web)
        if !sessionInitFired {
            fireCypienSessionInit(payload: payload)
        }

        // Fire each conversion event with cypien_* params injected
        if let conversionData = payload["conversionData"] as? [[String: Any]] {
            log("📊 Firing \(conversionData.count) conversion event(s) to GA4")
            for conversion in conversionData {
                fireConversionEvent(conversion: conversion, payload: payload)
            }
        } else {
            log("📊 No conversionData in payload — only session_init fired")
        }
    }

    /// Fire a single conversion event to Firebase with all cypien_* dimensions injected.
    /// Web equivalent: every gtag("event") call gets cypien_* injected via getCypienParams().
    private func fireConversionEvent(conversion: [String: Any], payload: [String: Any]) {
        guard let cls = analyticsClass else { return }

        let eventType = conversion["conversion_type"] as? String ?? "page_view"

        // Build cypien_* params from payload
        var params = buildGA4Params(payload)

        // Merge in event-specific extraData (page_location, currency, items etc.)
        if let extra = conversion["extraData"] as? [String: Any] {
            for (key, value) in extra {
                if params[key] == nil { params[key] = value }
            }
        }
        if let items = (conversion["extraData"] as? [String: Any])?["items"] {
            params["items"] = items
        }

        let logEventSel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: logEventSel) {
            _ = (cls as AnyObject).perform(logEventSel, with: eventType, with: params)
            let segment  = params["cypien_segment"]  as? String ?? "—"
            let intent   = params["cypien_intent"]   as? String ?? "—"
            let interest = params["cypien_interest"] as? String ?? "—"
            let bounce   = params["cypien_bounce_risk"] as? String ?? "—"
            let variant  = params["cypien_variant"]  as? String ?? "—"
            log("🔥 GA4 event=\(eventType) segment=\(segment) intent=\(intent) interest=\(interest) bounce=\(bounce) variant=\(variant)")
        }
    }

    // MARK: - Session Init

    /// Fire cypien_session_init — mirrors web client's fireCypienSessionInit().
    private func fireCypienSessionInit(payload: [String: Any]) {
        guard let cls = analyticsClass else { return }

        var params = buildGA4Params(payload)
        params["non_interaction"] = "true"

        let logEventSel = NSSelectorFromString("logEventWithName:parameters:")
        if cls.responds(to: logEventSel) {
            _ = (cls as AnyObject).perform(logEventSel, with: "cypien_session_init", with: params)
        }

        sessionInitFired = true
        let userId = params["cypien_user_id"] as? String ?? "—"
        log("🔥 GA4 event=cypien_session_init userId=\(userId)")
    }

    /// Reset session state (call on new session start)
    func onNewSession() {
        sessionInitFired = false
    }

    // MARK: - Parameter Mapping

    /// Build GA4 parameters from Cypien backend payload.
    /// Payload format mirrors TrackEventDto (workspaceId, userId, segmentScores, interest, cyVariant, etc.)
    private func buildGA4Params(_ payload: [String: Any]) -> [String: Any] {
        var params: [String: Any] = [
            "cypien_active": "true"
        ]

        // Workspace
        if let workspaceId = CypienSDK.shared.config?.workspaceId, !workspaceId.isEmpty {
            params["cypien_workspace"] = workspaceId
        }

        // Segment — from segmentScores.dominant_segment
        let segmentScores = payload["segmentScores"] as? [String: Any]
        if let segment = segmentScores?["dominant_segment"] as? String, !segment.isEmpty {
            params["cypien_segment"] = segment
        }

        // Intent — from conversionIntent
        params["cypien_intent"] = mapIntent(payload["conversionIntent"])

        // Pattern — from patternScores.dominant_pattern
        let patternScores = payload["patternScores"] as? [String: Any]
        if let pattern = patternScores?["dominant_pattern"] as? String, !pattern.isEmpty {
            params["cypien_pattern"] = pattern
        }

        // Bounce risk — from bounceRisk
        params["cypien_bounce_risk"] = mapBounceRisk(payload["bounceRisk"])

        // User ID — from userId
        if let userId = payload["userId"] as? String, !userId.isEmpty {
            params["cypien_user_id"] = userId
        }

        // Interest — from InterestManager (live value, not payload)
        let interest = CypienSDK.shared.interestManager?.effectiveInterest ?? (payload["interest"] as? String ?? "")
        if !interest.isEmpty && interest != "-1" {
            params["cypien_interest"] = interest

            // Interest name — resolve from hierarchy
            let hierarchy = CypienSDK.shared.workspaceSettings.interestHierarchy?.interests ?? []
            let entry = hierarchy.first { node in
                (node.secondId != nil && String(node.secondId!) == interest) || node.id == interest
            }
            if let name = entry?.name, !name.isEmpty {
                params["cypien_interest_name"] = name
            }
        }

        // Sub-interests — from InterestManager
        let subInterests = CypienSDK.shared.interestManager?.subInterests ?? []
        if !subInterests.isEmpty {
            params["cypien_sub_interests"] = subInterests.joined(separator: ",")
        }

        // Variant — from cyVariant (first active variant)
        if let variants = payload["cyVariant"] as? [[String: String]],
           let firstVariant = variants.first {
            let uid = firstVariant["experiment_id"] ?? ""
            let variantId = firstVariant["variant_id"] ?? ""
            if !uid.isEmpty { params["cypien_variant"] = "\(uid):\(variantId)" }
        }

        // Platform — "web" | "ios" | "android" (optional, only if present in payload)
        if let platform = payload["platform"] as? String, !platform.isEmpty {
            params["cypien_platform"] = platform
        }

        // Content module (set during content delivery events)
        if let contentModule = payload["content_module"] as? String, !contentModule.isEmpty {
            params["content_module"] = contentModule
        }
        if let pdId = payload["product_description_interest_id"] as? String, !pdId.isEmpty {
            params["product_description_interest_id"] = pdId
        }
        if let pdName = payload["product_description_interest"] as? String, !pdName.isEmpty {
            params["product_description_interest"] = pdName
        }

        // Standard GA4 e-commerce params (from conversionData extraData, merged in fireConversionEvent)
        if let value = payload["value"] as? Double { params["value"] = value }
        if let currency = payload["currency"] as? String { params["currency"] = currency }
        if let txId = payload["transaction_id"] as? String { params["transaction_id"] = txId }

        // Items
        if let items = payload["items"] as? [[String: Any]], !items.isEmpty {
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
