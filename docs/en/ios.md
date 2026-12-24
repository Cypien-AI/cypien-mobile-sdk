# iOS Integration Guide (SwiftUI & UIKit)

> **Türkçe versiyon:** [iOS Entegrasyon Rehberi (TR)](../tr/ios.md)

**Minimum requirements:** iOS 13.0+, Swift 5.9+, Xcode 15+.

---

## 1. Installation

### Option A — Swift Package Manager (Recommended, Zero-PAT)

In Xcode: **File → Add Package Dependencies** and enter:

```text
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Select version **`2.0.2`** (Up to Next Major). Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Cypien-AI/cypien-mobile-sdk.git", from: "2.0.2"),
],
targets: [
    .target(
        name: "MyApp",
        dependencies: [
            .product(name: "CypienSDK", package: "cypien-mobile-sdk")
        ]
    ),
]
```

### Option B — CocoaPods (`Podfile`)

```ruby
pod 'CypienSDK', :git => 'https://github.com/Cypien-AI/cypien-mobile-sdk.git', :tag => 'v2.0.2'
```

---

## 2. Deep Link Registration (Required for Mobile Studio QR & QA Preview)

Add your app's custom URL scheme (matching **Dashboard → Settings → Platforms → Deep Link Scheme**) to `Info.plist`:

```xml
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key>
    <string>ai.cypien.studio</string>
    <key>CFBundleURLSchemes</key>
    <array>
      <string>myshop</string>
    </array>
  </dict>
</array>
```

---

## 3. Initialization

> **Naming rule:** Import `CypienSDK`, call `Cypien.shared...`.

### SwiftUI (`@main` App)

```swift
import SwiftUI
import CypienSDK

@main
struct MyShopApp: App {
    init() {
        Cypien.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID",
            apiKey: "YOUR_SDK_API_KEY",
            debugMode: false
        ))
        // Call after your ATT / GDPR consent prompt accepts tracking:
        Cypien.shared.setTrackingConsent(true)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .cypienTriggers()
                .onOpenURL { url in
                    Cypien.shared.handleDeepLink(url)
                }
        }
    }
}
```

### UIKit (`AppDelegate` / `SceneDelegate`)

```swift
import UIKit
import CypienSDK

class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        Cypien.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID",
            apiKey: "YOUR_SDK_API_KEY"
        ))
        Cypien.shared.setTrackingConsent(true)
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        Cypien.shared.applicationDidBecomeActive()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        Cypien.shared.applicationDidEnterBackground()
    }
}

// In SceneDelegate:
func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    if let url = URLContexts.first?.url {
        Cypien.shared.handleDeepLink(url)
    }
}
```

---

## 4. Screen, User & E-Commerce Tracking

```swift
// Screen view
Cypien.shared.trackScreen("ProductDetail", title: "Running Shoe", params: [
    "category": "Shoes"
])

// Identify logged-in user (never pass raw PII as event names)
Cypien.shared.setUserId("user_48291")
Cypien.shared.setUserProperties([
    "tier": "gold",
    "loyalty_points": 1450
])

// E-Commerce (GA4-compatible)
let item = CypienItem(
    itemId: "SKU-1042",
    itemName: "Air Runner Pro",
    price: 2499.90,
    quantity: 1,
    itemCategory: "Shoes",
    itemBrand: "MyShop"
)

Cypien.shared.commerce.trackViewItem(item: item, currency: "TRY", value: 2499.90)
Cypien.shared.commerce.trackAddToCart(item: item, currency: "TRY", value: 2499.90)
Cypien.shared.commerce.trackBeginCheckout(items: [item], currency: "TRY", value: 2499.90)
Cypien.shared.commerce.trackPurchase(
    transactionId: "ORD-99102",
    items: [item],
    currency: "TRY",
    value: 2499.90
)
```

---

## 5. Experiment V2 (A/B Testing)

Deterministic `MURMUR3_32_BPS_V1` bucketing (100% parity with Cypien Web):

```swift
Task {
    if let arm = await Cypien.shared.experiments.getArm("checkout_cta_test") {
        await Cypien.shared.experiments.trackExposure("checkout_cta_test")
        if arm.armKey == "variant_a" {
            // Render variant UI
        }
    }
}
```

---

## 6. Structured JSON Recommendations

Fetch ranked products for a named `slotKey` configured in Dashboard:

```swift
Task {
    let result = await Cypien.shared.recommendations.fetch(
        slotKey: "home_carousel",
        sku: nil,
        category: "Shoes",
        limit: 10
    )
    for card in result.cards {
        print(card.itemId, card.name, card.price)
    }
    // Track impression / click for attribution:
    if let first = result.cards.first {
        Cypien.shared.recommendations.trackImpression(slotKey: "home_carousel", card: first, attributionId: result.attributionId)
        Cypien.shared.recommendations.trackClick(slotKey: "home_carousel", card: first, attributionId: result.attributionId)
    }
}
```

---

## 7. Generative UI (In-App Messaging & Inline Slots)

Overlays (`popup`, `bottom_sheet`, `banner`, `toast`) render automatically once `.cypienTriggers()` is attached (or automatically over the key window in UIKit).

### In-Feed / Inline Replacement (`inline_slot`)

Use `CypienGenUiInlineView` anywhere inside a `ScrollView` / `LazyVStack` to replace or inject a section dynamically (e.g., segment-based campaign ordering or between-sections Smart Reco). When no GenUI campaign is active for that `slotKey`, your `placeholder` renders with zero layout shift:

```swift
CypienGenUiInlineView(slotKey: "home_mid_reco", fallbackHeight: 220) {
    // Native fallback UI (or EmptyView() for 0px when inactive)
    MyDefaultCampaignsSection()
}
```

---

## 8. Mobile Studio (QR Pair & Snap)

1. Open **Dashboard → Mobile Studio** and click **Pair Device (QR)**.
2. Scan the QR code with the iPhone camera (or open `myshop://cypien-studio?session=<token>` on iOS Simulator via `xcrun simctl openurl booted "<url>"`).
3. `handleDeepLink(url)` pairs the device and automatically captures the initial screen snapshot (`auto-snap`).
4. To manually capture another screen at any time:

```swift
Cypien.shared.studio.snapCurrentScreen(screenName: "CheckoutScreen")
```

---

## 9. Privacy, Consent & GDPR

```swift
// Fail-closed until explicit consent is granted:
Cypien.shared.setTrackingConsent(true)
Cypien.shared.setLocationConsent(false)

// Opt-out / Right to Erasure (GDPR Art. 17):
Cypien.shared.optOut()
Cypien.shared.deleteUserData()
```
