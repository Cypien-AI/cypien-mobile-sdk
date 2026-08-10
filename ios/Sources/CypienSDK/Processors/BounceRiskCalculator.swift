import Foundation

/// Calculates bounce risk and conversion intent scores from session data.
/// Ports of `bounceRisk.ts` and `conversionIntent.ts` — identical logic.
///
/// Both return a Double in [0.0, 1.0].
/// These scores are attached to every emit payload for server-side use.

// MARK: - Bounce Risk
// Mirror of `calculateBounceRisk(pageData)` in bounceRisk.ts

internal enum BounceRiskCalculator {

    /// Returns bounce risk score: 0.0 (no risk) → 1.0 (certain bounce)
    static func calculate(
        screens: [CypienScreenTrack],
        nowMs: TimeInterval = Date().timeIntervalSince1970 * 1000
    ) -> Double {
        if screens.count == 1 {
            let screen = screens[0]
            let time = screen.sessionTimeMS ?? max(0, nowMs - screen.startTime)
            if time < 15_000 { return 0.9 }                    // < 15s → very high
            if time < 30_000 { return 0.6 }                    // < 30s → high
        }
        return 0.2   // multiple screens → low risk
    }
}

// MARK: - Cart Abandonment Risk
// Mirror of `calculateCartAbandonmentRisk(cartData, conversionData, pageData)` in cartAbdomen.ts

internal enum CartAbandonmentCalculator {

    /// Returns cart abandonment risk: 0.0 (low) → 1.0 (certain abandon)
    /// - cartSkus: list of SKUs currently in cart (from add_to_cart events)
    /// - hasPurchase: whether a purchase event fired
    /// - cartScreenTimeMs: total time spent on cart screen
    static func calculate(
        cartSkus: [String],
        hasPurchase: Bool,
        cartScreenTimeMs: Double
    ) -> Double {
        // Sepet boş → düşük risk
        guard !cartSkus.isEmpty else { return 0.1 }

        // Satın alma gerçekleşmiş → düşük risk
        if hasPurchase { return 0.1 }

        // Sepette ürün var ama satın alma yok → 10 dk+ beklemiş mi?
        if cartScreenTimeMs > 10 * 60 * 1000 { return 0.7 }

        // Sepette ürün var, satın alma yok
        return 0.8
    }
}

// MARK: - Conversion Intent
// Mirror of `calculateConversionIntent(pageData, conversionData)` in conversionIntent.ts

internal enum ConversionIntentCalculator {

    /// Returns conversion intent score: 0.0 (no intent) → 1.0 (purchase complete)
    static func calculate(
        screens: [CypienScreenTrack],
        events: [String]   // list of GA4 event names fired this session
    ) -> Double {
        var intentScore = 0.0

        let types = screens.map { $0.screenType }

        // Screen type signals (mirror of page_type checks)
        if types.contains(.detail)   { intentScore += 0.3 }  // PRODUCT → detail
        if types.contains(.cart)     { intentScore += 0.5 }  // CART
        if types.contains(.checkout) { intentScore += 0.8 }  // CHECKOUT

        // Event signals (mirror of conversionData forEach)
        for event in events {
            switch event {
            case "add_to_cart":   intentScore += 0.6
            case "purchase":      intentScore += 0.9
            case "view_item":     intentScore += 0.1
            case "begin_checkout": intentScore += 0.7
            case "generate_lead": intentScore += 0.5
            case "form_submit":   intentScore += 0.4
            default: break
            }
        }

        return min(1.0, intentScore)
    }
}
