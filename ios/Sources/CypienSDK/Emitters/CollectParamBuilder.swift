import Foundation
import UIKit

/// Builds the flat `params` dictionary for a `CollectEvent`.
///
/// Mirrors the param keys produced by `cypien-cro-client-script/src/trackers/collectTracker.ts`:
/// device/browser context, session identity, page (→ screen) context, sticky cypien_* dims.
internal final class CollectParamBuilder {

    // MARK: - Static device/app context (computed once)

    private static let deviceContext: [String: Any] = {
        var ctx: [String: Any] = [:]
        let device = UIDevice.current
        let screen = UIScreen.main

        // device_category: tablet for iPad, mobile otherwise
        let category: String
        switch device.userInterfaceIdiom {
        case .pad:   category = "tablet"
        case .phone: category = "mobile"
        default:     category = "mobile"
        }
        ctx["device_category"] = category

        let osName = device.systemName            // "iOS"
        let osVersion = device.systemVersion
        let model = hardwareModelIdentifier()
        let bundleId = Bundle.main.bundleIdentifier ?? ""
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let appBuild = Bundle.main.infoDictionary?[kCFBundleVersionKey as String] as? String ?? ""

        ctx["os_name"]      = osName
        ctx["os_version"]   = osVersion
        ctx["device_model"] = model
        ctx["device_brand"] = "Apple"
        ctx["bundle_id"]    = bundleId
        ctx["app_version"]  = appVersion
        ctx["app_build"]    = appBuild

        ctx["user_agent"] = "CypienSDK-iOS/\(appVersion) (\(osName) \(osVersion); \(model))"

        // Locale / language
        ctx["language"] = Locale.preferredLanguages.first ?? Locale.current.identifier

        // Screen resolution — native pixels for parity with web's screen.width/height
        let bounds = screen.nativeBounds
        ctx["screen_resolution"] = "\(Int(bounds.width))x\(Int(bounds.height))"

        // Timezone
        let tz = TimeZone.current
        ctx["timezone"] = tz.identifier
        ctx["timezone_offset"] = tz.secondsFromGMT()

        return ctx
    }()

    private static func hardwareModelIdentifier() -> String {
        var sysinfo = utsname()
        uname(&sysinfo)
        let raw = Mirror(reflecting: sysinfo.machine).children
            .compactMap { $0.value as? Int8 }
            .filter { $0 != 0 }
            .map { UInt8(bitPattern: $0) }
        return String(bytes: raw, encoding: .utf8) ?? UIDevice.current.model
    }

    // MARK: - Build params for a single event

    /// Builds the final params dict.
    ///
    /// - `eventName`: event name (e.g. "screen_view", "purchase")
    /// - `rawParams`: caller-supplied params (e.g. from `ConversionManager.buildPayload`)
    /// - `clientId`: user_pseudo_id (Keychain UUID)
    /// - `workspaceId`: stringified workspace id (used for `cypien_workspace`)
    /// - `engagementTimeMsec`: max-30s-clamped delta since last event
    /// - `eventCount`: monotonic counter within session
    /// - `landingScreen`: session's first screen, may be nil
    static func build(
        eventName: String,
        rawParams: [String: Any],
        clientId: String,
        workspaceId: String,
        engagementTimeMsec: Int,
        eventCount: Int,
        landingScreen: String?
    ) -> [String: Any] {

        var p: [String: Any] = [:]

        // Static device context first
        for (k, v) in deviceContext { p[k] = v }

        // Cypien fixed dims
        p["cypien_active"] = "true"
        p["cypien_platform"] = "ios"
        if !workspaceId.isEmpty { p["cypien_workspace"] = workspaceId }

        // Identity
        p["client_id"]    = clientId
        p["ga_client_id"] = clientId

        // Session metrics (web: engagement_time_msec, event_count)
        p["engagement_time_msec"] = engagementTimeMsec
        p["event_count"] = eventCount

        // Pull screen / session / user fields from rawParams into hot-column names
        if let screenName = rawParams["screen_name"] as? String, !screenName.isEmpty {
            p["page_path"] = screenName
            let bundleId = Bundle.main.bundleIdentifier ?? "app"
            p["page_location"] = "app://\(bundleId)/\(screenName)"
        }
        if let title = rawParams["screen_title"] as? String, !title.isEmpty {
            p["page_title"] = title
        }
        if let prev = rawParams["previous_screen"] as? String, !prev.isEmpty {
            p["page_referrer"] = prev
        }
        if let landing = landingScreen, !landing.isEmpty {
            p["landing_page"] = landing
        }

        // Session identifiers
        if let sid = rawParams["session_id"] as? String, !sid.isEmpty {
            p["session_id"] = sid
            p["ga_session_id"] = sid
        }
        if let sNum = rawParams["session_number"] as? Int {
            p["new_or_returning"] = sNum == 1 ? "new" : "returning"
        }

        // Sticky cypien_* — pulled from live managers if not already set
        let sdk = Cypien.shared
        if let interest = sdk.interestManager?.effectiveInterest, !interest.isEmpty, interest != "-1" {
            p["cypien_interest"] = interest
        }
        if let seg = ProcessorManager.shared.latestSegment?.dominantSegment.rawValue, !seg.isEmpty {
            p["cypien_segment"] = seg
        }
        if let assignments = sdk.abTestManager?.variantAssignments,
           let first = assignments.first {
            if let exp = first["experiment_id"], !exp.isEmpty {
                p["cypien_experiment_id"] = exp
            }
            if let vid = first["variant_id"], !vid.isEmpty {
                p["cypien_variant_id"] = vid
                p["cypien_variant"] = vid
            }
        }

        // Commerce passthrough
        if let items = rawParams["items"] {
            p["items"] = items
            if let arr = items as? [[String: Any]],
               let first = arr.first,
               let itemId = first["item_id"] as? String {
                p["cypien_product_id"] = itemId
            }
        }
        if let currency = rawParams["currency"] as? String, !currency.isEmpty {
            p["currency"] = currency
        }
        if let value = rawParams["value"] {
            p["cypien_value"] = value
        }

        // Conversion type marker for known events
        if let conversionType = conversionTypeFor(eventName: eventName) {
            p["cypien_conversion_type"] = conversionType
        }

        // Forward all remaining raw params (event-specific keys) — never override hot columns
        for (k, v) in rawParams {
            if reservedKeys.contains(k) { continue }
            if p[k] == nil { p[k] = v }
        }

        // UTM aliasing: cypien_utm_* → hot column names (parity with web collectTracker)
        if p["session_source"] == nil, let v = p["cypien_utm_source"] {
            p["session_source"] = v
        }
        if p["session_medium"] == nil, let v = p["cypien_utm_medium"] {
            p["session_medium"] = v
        }
        if p["session_campaign"] == nil, let v = p["cypien_utm_campaign"] {
            p["session_campaign"] = v
        }
        if p["utm_content"] == nil, let v = p["cypien_utm_content"] {
            p["utm_content"] = v
        }
        if p["utm_term"] == nil, let v = p["cypien_utm_term"] {
            p["utm_term"] = v
        }

        return p
    }

    /// Keys consumed above and not forwarded as-is (avoid duplicates / clobbering).
    private static let reservedKeys: Set<String> = [
        "screen_name", "screen_title", "previous_screen",
        "session_id", "session_number", "engagement_time_msec",
        "items", "currency", "value",
        "workspace_id", "user_id", "event", "timestamp"
    ]

    private static func conversionTypeFor(eventName: String) -> String? {
        switch eventName {
        case "purchase":           return "purchase"
        case "begin_checkout":     return "begin_checkout"
        case "add_to_cart":        return "add_to_cart"
        case "view_item":          return "view_item"
        case "view_item_list":     return "view_item_list"
        case "add_payment_info":   return "add_payment_info"
        case "add_shipping_info":  return "add_shipping_info"
        case "sign_up":            return "sign_up"
        case "generate_lead":      return "generate_lead"
        case "form_submit":        return "form_submit"
        default:                   return nil
        }
    }
}
