# iOS Entegrasyon Rehberi (SwiftUI & UIKit)

> **English version:** [iOS Integration Guide (EN)](../en/ios.md)

**Minimum gereksinimler:** iOS 13.0+, Swift 5.9+, Xcode 15+.

---

## 1. Kurulum

### Seçenek A — Swift Package Manager (Önerilen, Token/PAT Gerektirmez)

Xcode'da **File → Add Package Dependencies** menüsünü açıp şu adresi girin:

```text
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Sürüm olarak **`2.0.2`** (Up to Next Major) seçin. Alternatif olarak `Package.swift`:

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

### Seçenek B — CocoaPods (`Podfile`)

```ruby
pod 'CypienSDK', :git => 'https://github.com/Cypien-AI/cypien-mobile-sdk.git', :tag => 'v2.0.2'
```

---

## 2. Deep Link Tanımı (Mobile Studio QR & QA Önizleme İçin Zorunlu)

**Dashboard → Ayarlar → Platformlar → Deep Link Şeması** alanına yazdığınız şemayı `Info.plist` dosyasına ekleyin:

```xml
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key>
    <string>ai.cypien.studio</string>
    <key>CFBundleURLSchemes</key>
    <array>
      <string>magazam</string>
    </array>
  </dict>
</array>
```

---

## 3. SDK Başlatma

> **İsimlendirme kuralı:** Modül adı `CypienSDK` olarak import edilir, çağrılar `Cypien.shared...` üzerinden yapılır.

### SwiftUI (`@main` App)

```swift
import SwiftUI
import CypienSDK

@main
struct MagazamApp: App {
    init() {
        Cypien.shared.initialize(config: CypienConfig(
            workspaceId: "WORKSPACE_ID",
            apiKey: "SDK_API_KEY",
            debugMode: false
        ))
        // ATT / KVKK / GDPR izni onaylandıktan sonra çağırın:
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
            workspaceId: "WORKSPACE_ID",
            apiKey: "SDK_API_KEY"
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

// SceneDelegate içinde:
func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
    if let url = URLContexts.first?.url {
        Cypien.shared.handleDeepLink(url)
    }
}
```

---

## 4. Ekran, Kullanıcı & E-Ticaret Takibi

```swift
// Ekran görüntüleme
Cypien.shared.trackScreen("ProductDetail", title: "Koşu Ayakkabısı", params: [
    "category": "Ayakkabi"
])

// Giriş yapmış kullanıcıyı tanımla
Cypien.shared.setUserId("user_48291")
Cypien.shared.setUserProperties([
    "tier": "gold",
    "loyalty_points": 1450
])

// E-Ticaret (GA4 uyumlu)
let item = CypienItem(
    itemId: "SKU-1042",
    itemName: "Air Runner Pro",
    price: 2499.90,
    quantity: 1,
    itemCategory: "Ayakkabi",
    itemBrand: "Magazam"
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

## 5. Experiment V2 (A/B Testleri)

Web ile %100 aynı deterministik `MURMUR3_32_BPS_V1` dağılımını kullanır:

```swift
Task {
    if let arm = await Cypien.shared.experiments.getArm("checkout_cta_test") {
        await Cypien.shared.experiments.trackExposure("checkout_cta_test")
        if arm.armKey == "variant_a" {
            // Varyant arayüzünü göster
        }
    }
}
```

---

## 6. JSON Ürün Önerileri (Recommendations)

Dashboard'da tanımlanan `slotKey` için sıralı ürün kartlarını çeker:

```swift
Task {
    let result = await Cypien.shared.recommendations.fetch(
        slotKey: "home_carousel",
        sku: nil,
        category: "Ayakkabi",
        limit: 10
    )
    for card in result.cards {
        print(card.itemId, card.name, card.price)
    }
    if let first = result.cards.first {
        Cypien.shared.recommendations.trackImpression(slotKey: "home_carousel", card: first, attributionId: result.attributionId)
        Cypien.shared.recommendations.trackClick(slotKey: "home_carousel", card: first, attributionId: result.attributionId)
    }
}
```

---

## 7. Generative UI (Uygulama İçi Mesajlaşma & Sayfa İçi Inline Slot)

Katmanlar (`popup`, `bottom_sheet`, `banner`, `toast`) `.cypienTriggers()` eklendiğinde (UIKit'te otomatik olarak) gösterilir.

### Sayfa İçi / Akış İçi Yerleşim (`inline_slot`)

`ScrollView` / `LazyVStack` içinde herhangi bir bölümü dinamik olarak değiştirmek veya iki bölüm arasına Smart Reco yerleştirmek için `CypienGenUiInlineView` kullanın. Aktif kampanya yoksa `placeholder` gösterilir (`EmptyView()` verirseniz 0px yer kaplar):

```swift
CypienGenUiInlineView(slotKey: "home_mid_reco", fallbackHeight: 220) {
    // Varsayılan native içerik (veya boş bırakmak için EmptyView())
    VarsayilanKampanyalarBolumu()
}
```

---

## 8. Mobile Studio (QR Eşleştirme & Ekran Yakalama)

1. **Dashboard → Mobile Studio** ekranında **Cihaz Eşleştir (QR)** butonuna tıklayın.
2. iPhone kamerasıyla QR kodu okutun (iOS Simulator'da: `xcrun simctl openurl booted "magazam://cypien-studio?session=<token>"`).
3. `handleDeepLink(url)` cihazı eşleştirir ve ilk ekran görüntüsünü otomatik yakalar (`auto-snap`).
4. İstediğiniz anda koddan manuel ekran görüntüsü göndermek için:

```swift
Cypien.shared.studio.snapCurrentScreen(screenName: "CheckoutScreen")
```

---

## 9. Gizlilik, Onay & KVKK / GDPR

```swift
Cypien.shared.setTrackingConsent(true)
Cypien.shared.setLocationConsent(false)
Cypien.shared.optOut()
Cypien.shared.deleteUserData()
```
