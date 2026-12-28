# Cypien Mobile SDK

[![iOS](https://img.shields.io/badge/iOS-13.0%2B-blue?logo=apple)](https://developer.apple.com)
[![Android](https://img.shields.io/badge/Android-API%2021%2B-green?logo=android)](https://central.sonatype.com/artifact/ai.cypien/cypien-sdk)
[![React Native](https://img.shields.io/badge/React%20Native-0.70%2B-61DAFB?logo=react)](https://www.npmjs.com/package/@cypienai/react-native-sdk)
[![Flutter](https://img.shields.io/badge/Flutter-3.10%2B-02569B?logo=flutter)](https://pub.dev/packages/cypien_sdk)
[![Version](https://img.shields.io/badge/version-2.0.2-orange)](https://github.com/Cypien-AI/cypien-mobile-sdk/releases/tag/v2.0.2)
[![License](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

Official multi-platform Mobile SDK for **Cypien CRO & Behavioral Analytics** across **iOS (Swift)**, **Android (Kotlin & Java)**, **React Native**, **Flutter**, and **WebView Mobile Apps**.

### What's Included in v2.0
- **Behavioral & Commerce Analytics:** Durable offline event queue, automatic lifecycle & screen tracking (`cypien_screen_view`), GA4-compatible e-commerce events, and GDPR consent gating.
- **Experiment V2 (A/B Testing):** Deterministic cross-platform MurmurHash3 (`MURMUR3_32_BPS_V1`) assignment with web-parity bucketing and deep-link preview overrides.
- **Structured JSON Recommendations:** Named `slotKey` product recommendations (`GET /sdk/v1/recommendations/:slotKey`) plus on-device `RECENTLY_VIEWED` support.
- **Generative UI (In-App Messaging):** 5 presentation modes (`popup`, `bottom_sheet`, `banner`, `toast`, `inline_slot`) via transparent embedded WebView with `window.cypienGenUi` JS bridge.
- **Zero-Upload Mobile Studio (Pair & Snap):** Pair any physical device or simulator via QR / deep link (`<scheme>://cypien-studio?session=<token>`) to mirror masked screens and push live GenUI previews without uploading `.apk`/`.ipa` builds.
- **WebView Mobile App Bridge:** Native-to-web `window.__cypienNativeBridge` forwarding for hybrid WebView apps (`attachWebView`).
- **Remote Control & Diagnostics:** Server-driven Kill-Switch, per-module toggles (`tracking`, `experiments`, `recommendations`, `inAppGenUi`, `studioPairing`), SDK/app version blocking, dynamic flush/sampling tuning, OTA WebView bridge override, and PII-scrubbed throttled diagnostics (`POST /sdk/v1/diagnostics`).

---

## Documentation / Dokümantasyon (English & Türkçe)

Step-by-step integration guides for every mobile architecture (Existing Web Workspace vs Mobile-Only Workspace, Dashboard setup, Deep Links, Inline Slots, Mobile Studio QR, Vision `DESIGN.md`, and Remote Control):

| Guide / Rehber | English | Türkçe |
|---|---|---|
| **Getting Started (Workspace, Platform & Go-Live)** | [docs/en/getting-started.md](docs/en/getting-started.md) | [docs/tr/getting-started.md](docs/tr/getting-started.md) |
| **Native iOS (SwiftUI & UIKit)** | [docs/en/ios.md](docs/en/ios.md) | [docs/tr/ios.md](docs/tr/ios.md) |
| **Native Android (Kotlin — Compose & XML)** | [docs/en/android-kotlin.md](docs/en/android-kotlin.md) | [docs/tr/android-kotlin.md](docs/tr/android-kotlin.md) |
| **Native Android (Java)** | [docs/en/android-java.md](docs/en/android-java.md) | [docs/tr/android-java.md](docs/tr/android-java.md) |
| **React Native** | [docs/en/react-native.md](docs/en/react-native.md) | [docs/tr/react-native.md](docs/tr/react-native.md) |
| **Flutter** | [docs/en/flutter.md](docs/en/flutter.md) | [docs/tr/flutter.md](docs/tr/flutter.md) |
| **WebView / Hybrid Mobile Apps** | [docs/en/webview-hybrid.md](docs/en/webview-hybrid.md) | [docs/tr/webview-hybrid.md](docs/tr/webview-hybrid.md) |
| **Modules, Mobile Studio & Remote Control** | [docs/en/modules-studio-remote-control.md](docs/en/modules-studio-remote-control.md) | [docs/tr/modules-studio-remote-control.md](docs/tr/modules-studio-remote-control.md) |

---

## Requirements

| Platform | Minimum |
|----------|---------|
| iOS | iOS 13.0+, Swift 5.9+, Xcode 15+ |
| Android | API 21+ (Android 5.0), Kotlin & 100% Java-compatible API (`Cypien.java`) |
| React Native | 0.70+ |
| Flutter | Dart 3.0+, Flutter 3.10+ |
| WebView Apps | WKWebView (iOS) / `android.webkit.WebView` (Android) |

---

## Installation

### iOS — Swift Package Manager (Zero-PAT)

In Xcode, open **File → Add Package Dependencies** and enter:

```text
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Or add to your `Package.swift`:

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

**CocoaPods (`Podfile`):**

```ruby
pod 'CypienSDK', :git => 'https://github.com/Cypien-AI/cypien-mobile-sdk.git', :tag => 'v2.0.2'
```

---

### React Native — npm

```bash
npm install @cypienai/react-native-sdk
# iOS
cd ios && pod install
```

---

### Flutter — pub.dev

```bash
flutter pub add cypien_sdk
```

Or add to your `pubspec.yaml`:

```yaml
dependencies:
  cypien_sdk: ^2.0.1
```

---

### Android — Gradle (Kotlin & Java)

Add to `app/build.gradle`:

```gradle
dependencies {
    implementation 'ai.cypien:cypien-sdk:2.0.1'
}
```

> **Note:** Full Java interoperability (`CypienConfig.Builder`, `@JvmStatic`, `CypienCallback<T>`) is included out of the box.

---

### WebView Mobile Apps (Hybrid Bridge)

Attach any native `WKWebView` (iOS) or `android.webkit.WebView` (Android) so embedded web pages running `cro.js` share the native visitor/session identity and forward events seamlessly:

```swift
// iOS (Swift)
Cypien.shared.attachWebView(webView)
```

```kotlin
// Android (Kotlin / Java)
Cypien.attachWebView(webView)
```

---

## Setup

Initialize the SDK once at app startup. You need two values from the Cypien Dashboard: **Workspace ID** and **API Key**.

### iOS

> **Canonical SDK name: `CypienSDK` (case-sensitive).**
>
> - Installation, package, module, Android API, and React Native bridge names use `CypienSDK`.
> - iOS imports `CypienSDK` but calls `Cypien.shared...`. Swift cannot safely export a `CypienSDK` type from the `CypienSDK` module when building an XCFramework.
>
> Lowercase `cypien` appears only in package names and URLs; never use it as a Swift or Kotlin type.

**SwiftUI (`@main` App):**

```swift
import CypienSDK

@main
struct MyApp: App {
    init() {
        Cypien.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID",
            apiKey: "YOUR_API_KEY"
        ))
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

**UIKit (AppDelegate):**

```swift
import CypienSDK

func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
) -> Bool {
    Cypien.shared.initialize(config: CypienConfig(
        workspaceId: "YOUR_WORKSPACE_ID",
        apiKey: "YOUR_API_KEY"
    ))
    return true
}

func applicationDidBecomeActive(_ application: UIApplication) {
    Cypien.shared.applicationDidBecomeActive()
}

func applicationDidEnterBackground(_ application: UIApplication) {
    Cypien.shared.applicationDidEnterBackground()
}
```

---

### Android

Create (or update) your `Application` class:

```kotlin
import android.app.Application
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK

class MyApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        CypienSDK.initialize(
            application = this,
            config = CypienConfig(
                workspaceId = "YOUR_WORKSPACE_ID",
                apiKey = "YOUR_API_KEY"
            )
        )
    }
}
```

Register it in `AndroidManifest.xml`:

```xml
<application android:name=".MyApplication" ...>
```

---

### React Native

At the top of `index.js` or `App.tsx`:

```ts
import { initialize } from '@cypienai/react-native-sdk'

initialize({ workspaceId: 'YOUR_WORKSPACE_ID' })
```

---

## Page Integration

Quick reference:

| Page | Required | Personalization |
|------|----------|-----------------|
| **Every page** | `trackScreen(path, title)` | — |
| **Home** | `trackScreen("/")` | `fetchImage(tag:)` — dynamic banner |
| **Category / List** | `trackScreen("/collections/slug")`, `viewItemList()` | — |
| **Product Detail** | `trackScreen("/products/sku")`, `viewItem()` | `fetchDescription()`, `fetchProductImage()` |
| **Cart** | `trackScreen("/cart")`, `viewCart()` | — |
| **Checkout** | `trackScreen("/checkout")`, `beginCheckout()` | — |
| **Purchase** | `purchase()` | — |
| **Search** | `trackScreen("/search")`, `trackSearch(query)` | — |

---

### Home

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
struct HomeView: View {
    @State private var bannerUrl: URL?

    var body: some View {
        ScrollView {
            if let url = bannerUrl {
                AsyncImage(url: url)
                    .frame(maxWidth: .infinity, height: 200)
                    .clipped()
            }
            // Product list...
        }
        .onAppear {
            Cypien.shared.trackScreen("/", title: "Home")
        }
        .cypienImage(tag: "home_banner") { url, _ in
            bannerUrl = url
        }
    }
}
```

</details>

<details>
<summary><strong>Android (Kotlin / Compose)</strong></summary>

```kotlin
@Composable
fun HomeScreen() {
    LaunchedEffect(Unit) {
        CypienSDK.trackScreen("/", "Home")
        CypienSDK.dynamicContent.evaluate("/")
        CypienSDK.triggers.evaluate("/")
    }

    Column {
        CypienImageSlot(tag = "home_banner")
        // Product list...
    }
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```tsx
import { useFocusEffect } from '@react-navigation/native'
import { trackScreen, content } from '@cypienai/react-native-sdk'

function HomeScreen() {
    const [bannerUrl, setBannerUrl] = useState<string | null>(null)

    useFocusEffect(useCallback(() => {
        trackScreen('/', 'Home')
        content.fetchImage({ tag: 'home_banner' }, (result) => {
            if (result.type === 'image') setBannerUrl(result.url)
        })
    }, []))

    return (
        <ScrollView>
            {bannerUrl && (
                <Image source={{ uri: bannerUrl }} style={{ height: 200 }} resizeMode="cover" />
            )}
        </ScrollView>
    )
}
```

</details>

---

### Category / List

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
struct CategoryView: View {
    let category: Category
    let products: [Product]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
            ForEach(products) { ProductCard(product: $0) }
        }
        .onAppear {
            Cypien.shared.trackScreen(
                "/collections/\(category.slug)",
                title: category.name
            )
            Cypien.shared.commerce.viewItemList(
                items: products.map { $0.toCypienItem() },
                listName: category.name,
                listId: category.slug
            )
        }
    }
}
```

</details>

<details>
<summary><strong>Android (Kotlin / Compose)</strong></summary>

```kotlin
@Composable
fun CategoryScreen(category: Category, products: List<Product>) {
    LaunchedEffect(category.slug) {
        CypienSDK.trackScreen("/collections/${category.slug}", category.name)
        CypienSDK.commerce.viewItemList(
            items = products.map { it.toCypienItem() },
            listName = category.name,
            listId = category.slug
        )
    }
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```tsx
useFocusEffect(useCallback(() => {
    trackScreen(`/collections/${category.slug}`, category.name)
    commerce.viewItemList({
        items: products.map(toCypienItem),
        listName: category.name,
        listId: category.slug,
    })
}, [category.slug]))
```

</details>

---

### Product Detail

The primary personalization touchpoint. Fetches interest-matched descriptions and images alongside commerce tracking.

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
struct ProductDetailView: View {
    let product: Product
    @State private var personalizedDesc: String?
    @State private var personalizedImageUrl: URL?

    var body: some View {
        ScrollView {
            AsyncImage(url: personalizedImageUrl ?? URL(string: product.imageUrl))
                .frame(maxWidth: .infinity, height: 380)
                .clipped()

            VStack(alignment: .leading, spacing: 12) {
                Text(product.name).font(.title2.bold())
                Text(personalizedDesc ?? product.description)
                    .foregroundColor(.secondary)

                Button("Add to Cart") {
                    Cypien.shared.commerce.addToCart(
                        item: product.toCypienItem(),
                        currency: "USD",
                        value: product.price
                    )
                }
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .onAppear {
            Cypien.shared.trackScreen("/products/\(product.sku)", title: product.name)
            Cypien.shared.commerce.viewItem(
                item: product.toCypienItem(),
                currency: "USD",
                value: product.price
            )
        }
        .cypienDescription(sku: product.sku, category: product.category) { text in
            personalizedDesc = text
        }
        .cypienProductImage(sku: product.sku, category: product.category) { url in
            personalizedImageUrl = url
        }
    }
}

extension Product {
    func toCypienItem(quantity: Int = 1) -> CypienItem {
        CypienItem(
            itemId: sku,
            itemName: name,
            itemCategory: category,
            itemBrand: brand,
            price: price,
            quantity: quantity
        )
    }
}
```

</details>

<details>
<summary><strong>Android (Kotlin / Compose)</strong></summary>

```kotlin
@Composable
fun ProductDetailScreen(product: Product) {
    var personalizedDesc by remember { mutableStateOf<String?>(null) }
    var personalizedImageUrl by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(product.sku) {
        val screenPath = "/products/${product.sku}"
        CypienSDK.trackScreen(screenPath, product.name)
        CypienSDK.commerce.viewItem(product.toCypienItem(), "USD", product.price)

        CypienSDK.content.fetchDescription(product.sku, "product_description", product.category)
        CypienSDK.content.onContentReady("product_description") { result ->
            if (result is CypienContentResult.Description) personalizedDesc = result.text
        }

        CypienSDK.content.fetchProductImage(product.sku, "product_image", product.category)
        CypienSDK.content.onContentReady("product_image") { result ->
            if (result is CypienContentResult.Image) personalizedImageUrl = result.url.toString()
        }
    }

    Column {
        AsyncImage(
            model = personalizedImageUrl ?: product.imageUrl,
            contentDescription = product.name,
            modifier = Modifier.fillMaxWidth().height(380.dp),
            contentScale = ContentScale.Crop
        )
        Column(modifier = Modifier.padding(16.dp)) {
            Text(product.name, style = MaterialTheme.typography.headlineSmall)
            Text(personalizedDesc ?: product.description)
            Spacer(Modifier.height(16.dp))
            Button(
                onClick = { CypienSDK.commerce.addToCart(product.toCypienItem(), "USD", product.price) },
                modifier = Modifier.fillMaxWidth()
            ) { Text("Add to Cart") }
        }
    }
}

fun Product.toCypienItem(quantity: Int = 1) = CypienItem(
    itemId = sku, itemName = name, itemCategory = category,
    itemBrand = brand, price = price, quantity = quantity
)
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```tsx
import { trackScreen, commerce, content } from '@cypienai/react-native-sdk'

function ProductDetailScreen({ route }) {
    const { product } = route.params
    const [personalizedDesc, setPersonalizedDesc] = useState<string | null>(null)
    const [personalizedImage, setPersonalizedImage] = useState<string | null>(null)

    useFocusEffect(useCallback(() => {
        trackScreen(`/products/${product.sku}`, product.name)
        commerce.viewItem({ item: toCypienItem(product), currency: 'USD', value: product.price })

        content.fetchDescription(
            { sku: product.sku, tag: 'product_description', category: product.category },
            (result) => { if (result.type === 'description') setPersonalizedDesc(result.text) }
        )
        content.fetchProductImage(
            { sku: product.sku, tag: 'product_image', category: product.category },
            (result) => { if (result.type === 'image') setPersonalizedImage(result.url) }
        )
    }, [product.sku]))

    return (
        <ScrollView>
            <Image
                source={{ uri: personalizedImage ?? product.imageUrl }}
                style={{ height: 380 }}
                resizeMode="cover"
            />
            <View style={{ padding: 16 }}>
                <Text>{product.name}</Text>
                <Text>{personalizedDesc ?? product.description}</Text>
                <Button
                    title="Add to Cart"
                    onPress={() => commerce.addToCart({
                        item: toCypienItem(product), currency: 'USD', value: product.price,
                    })}
                />
            </View>
        </ScrollView>
    )
}

function toCypienItem(product: Product, quantity = 1) {
    return { itemId: product.sku, itemName: product.name, itemCategory: product.category,
             itemBrand: product.brand, price: product.price, quantity }
}
```

</details>

---

### Cart

<details>
<summary><strong>iOS</strong></summary>

```swift
.onAppear {
    Cypien.shared.trackScreen("/cart", title: "Cart")
    Cypien.shared.commerce.viewCart(
        items: cartItems.map { $0.toCypienItem(quantity: $0.quantity) },
        currency: "USD",
        value: cartTotal
    )
}
```

</details>

<details>
<summary><strong>Android</strong></summary>

```kotlin
LaunchedEffect(Unit) {
    CypienSDK.trackScreen("/cart", "Cart")
    CypienSDK.commerce.viewCart(
        items = cartItems.map { it.toCypienItem(it.quantity) },
        currency = "USD",
        value = cartTotal
    )
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```ts
useFocusEffect(useCallback(() => {
    trackScreen('/cart', 'Cart')
    commerce.viewCart({ items: cartItems.map(toCypienItem), currency: 'USD', value: cartTotal })
}, [cartItems]))
```

</details>

---

### Checkout

<details>
<summary><strong>iOS</strong></summary>

```swift
.onAppear {
    Cypien.shared.trackScreen("/checkout", title: "Checkout")
    Cypien.shared.commerce.beginCheckout(
        items: cartItems.map { $0.toCypienItem() },
        currency: "USD",
        value: cartTotal
    )
}
```

</details>

<details>
<summary><strong>Android</strong></summary>

```kotlin
LaunchedEffect(Unit) {
    CypienSDK.trackScreen("/checkout", "Checkout")
    CypienSDK.commerce.beginCheckout(
        items = cartItems.map { it.toCypienItem() },
        currency = "USD",
        value = cartTotal
    )
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```ts
useFocusEffect(useCallback(() => {
    trackScreen('/checkout', 'Checkout')
    commerce.beginCheckout({ items: cartItems.map(toCypienItem), currency: 'USD', value: cartTotal })
}, []))
```

</details>

---

### Purchase

Call on the order confirmation screen or inside the payment success callback.

```swift
// iOS
Cypien.shared.commerce.purchase(
    transactionId: order.id,
    items: order.items.map { $0.toCypienItem(quantity: $0.quantity) },
    currency: "USD",
    value: order.total,
    tax: order.tax,
    shipping: order.shippingCost
)
```

```kotlin
// Android
CypienSDK.commerce.purchase(
    transactionId = order.id,
    items = order.items.map { it.toCypienItem(it.quantity) },
    currency = "USD",
    value = order.total,
    tax = order.tax,
    shipping = order.shippingCost
)
```

```ts
// React Native
commerce.purchase({
    transactionId: order.id,
    items: order.items.map((i) => toCypienItem(i.product, i.quantity)),
    currency: 'USD',
    value: order.total,
    tax: order.tax,
    shipping: order.shippingCost,
})
```

---

### Search

```swift
// iOS
Cypien.shared.trackScreen("/search", title: "Search")
Cypien.shared.trackSearch(query)
```

```kotlin
// Android
CypienSDK.trackScreen("/search", "Search")
CypienSDK.trackSearch(query)
```

```ts
// React Native
trackScreen('/search', 'Search')
trackSearch(query)
```

---

## User Management

Identify users on login and clear their identity on logout. This correctly merges anonymous and authenticated event streams.

```swift
// iOS
Cypien.shared.setUserId("user-123")
Cypien.shared.setUserProperties(["plan": "premium", "country": "US"])

// On logout
Cypien.shared.resetUser()
```

```kotlin
// Android
CypienSDK.setUserId("user-123")
CypienSDK.setUserProperties(mapOf("plan" to "premium", "country" to "US"))

// On logout
CypienSDK.resetUser()
```

```ts
// React Native
setUserId('user-123')
setUserProperties({ plan: 'premium', country: 'US' })
resetUser() // on logout
```

---

## Personalization

The SDK automatically assigns an interest segment based on browsing behavior. Calling `fetchDescription` or `fetchProductImage` returns content filtered by that segment.

### Interest Updates

```swift
// iOS — register once at app start
Cypien.shared.onInterestUpdated { interest in
    // "sport", "electronics", "home", etc.
}

let currentInterest = Cypien.shared.currentInterest
```

```kotlin
// Android
CypienSDK.onInterestUpdated { interest -> }
```

### Content Result Types

```swift
switch result {
case .description(let text):    // Text content
case .image(let url, let link): // Image URL + optional click-through link
case .empty:                    // No content defined — show default
case .error(let error):         // Network failure — show default
}
```

---

## Triggers & Dynamic Content

### Triggers (Popup / Banner / Toast / Bottom Sheet)

Triggers fire automatically based on user behavior and rules defined in the dashboard.

**iOS:** Add `.cypienTriggers()` to your root view — popups and banners display automatically.

```kotlin
// Android
CypienSDK.triggers.onTrigger { event ->
    when (event.type) {
        "popup"       -> showPopupDialog(event.content)
        "banner"      -> showTopBanner(event.content)
        "toast"       -> showToast(event.content.body)
        "bottomSheet" -> showBottomSheet(event.content)
    }
}

CypienSDK.triggers.evaluate(forScreen = "/products/sku-123")
```

### Dynamic Content (Show / Hide / Replace)

```swift
// iOS — register once at app start
Cypien.shared.dynamicContent.onAction { action in
    DispatchQueue.main.async {
        switch action {
        case .show(let tag, let content):   // show UI element for tag
        case .hide(let tag):                // hide UI element for tag
        case .replace(let tag, let content): // update content for tag
        }
    }
}

Cypien.shared.dynamicContent.evaluate(forScreen: "/")
```

### Dynamic Listings

Published listings are filtered by screen, mobile device, and audience. The SDK returns the generated HTML; render it in a WebView or map the listing UID to a native component.

```swift
Cypien.shared.dynamicListing.onListing { listing in
    listingWebView.loadHTMLString(listing.html, baseURL: nil)
}
```

```kotlin
CypienSDK.dynamicListing.onListing { listing ->
    listingWebView.loadDataWithBaseURL(null, listing.html, "text/html", "UTF-8", null)
}
```

React Native exposes the same payload through `onDynamicListing(callback)`.

---

## Debug & Testing

```swift
// iOS — development config
Cypien.shared.initialize(config: CypienConfig(
    workspaceId: "YOUR_WORKSPACE_ID",
    debugMode: true,      // Enable console logging
    emitInterval: 5.0     // Flush every 5s instead of 15s
))

// Force a specific interest segment
Cypien.shared.debug.setInterestOverride(interest: "sport", durationDays: 1)

// Flush the event buffer immediately
Cypien.shared.debug.forceEmit()

// Fetch the current assigned interest from the backend
let interest = await Cypien.shared.debug.fetchInterest()

// Preview the SDK's native trigger renderer (debugMode only)
Cypien.shared.debug.showTrigger(
    type: "bottomSheet",
    content: CypienTriggerContent(title: "Preview", body: "SDK renderer")
)
```

```kotlin
// Android
CypienSDK.debug.setInterestOverride("sport", durationDays = 1)
CypienSDK.debug.forceEmit()
```

> Use `debugMode: false` and the default `emitInterval: 15.0` in production.

---

## Privacy / GDPR

Tracking is fail-closed: after initialization, pass the host application's current consent before telemetry starts. Location additionally requires location consent and an OS-granted location permission; the SDK never requests that permission. Set `requireLocationPermissionForTracking: true` in `CypienConfig` when OS location permission must also gate all telemetry; revocation stops new collection and clears active location state.

```swift
// iOS
Cypien.shared.setTrackingConsent(true)
Cypien.shared.setLocationConsent(true) // only after host + OS location consent
Cypien.shared.optOut()          // Stop all tracking
Cypien.shared.optIn()           // Resume tracking
Cypien.shared.deleteUserData()  // Erase all user data (GDPR Art. 17)
```

```kotlin
// Android
CypienSDK.setTrackingConsent(true)
CypienSDK.setLocationConsent(true) // only after host + OS location consent
CypienSDK.optOut()
CypienSDK.optIn()
CypienSDK.deleteUserData()
```

```ts
// React Native
optOut()
optIn()
deleteUserData()
```

---

## How It Works

```
1. SDK Init
   └─ Fetches workspace settings: trigger rules, content slots, interest hierarchy, geo-zones

2. Behavioral Data Collection
   └─ trackScreen(), commerce.viewItem(), addToCart(), trackSearch() ...
      Events are buffered in memory

3. Batch Emission (every 15s)
   └─ POST /v1/events → Cypien backend

4. Interest Assignment (backend)
   └─ Browsing patterns are analyzed
   └─ User is assigned an interest segment

5. Personalization Request
   └─ fetchDescription() / fetchProductImage() on product detail page
   └─ Backend returns content filtered by the user's interest

6. Content Rendered
   └─ Product description and/or image replaced with personalized version
```

---

## Configuration

```swift
// iOS
CypienConfig(
    workspaceId: "YOUR_WORKSPACE_ID",  // Required
    apiKey: "YOUR_API_KEY",            // Required — obtain from Cypien Dashboard
    environment: .production,           // .production (default)
    debugMode: false,
    emitInterval: 15.0                  // Seconds between batch sends
)
```

```kotlin
// Android
CypienConfig(
    workspaceId = "YOUR_WORKSPACE_ID", // Required
    apiKey = "YOUR_API_KEY",           // Required — obtain from Cypien Dashboard
    environment = CypienEnvironment.PRODUCTION,
    debugMode = false,
    emitInterval = 15L,
    maxCypienGeofences = 20 // Slots explicitly allocated by the host app
)
```

| Parameter | Default | Description |
|-----------|---------|-------------|
| `workspaceId` | — | **Required.** Obtained from Cypien Dashboard |
| `apiKey` | — | **Required.** SDK API key — obtained from Cypien Dashboard |
| `debugMode` | `false` | Enables verbose console logging |
| `emitInterval` | `15.0` | Seconds between event batch sends |
| `environment` | `.production` | Target environment (`.production` only) |
| `maxCypienGeofences` | `0` | Android slots allocated to Cypien; `0` disables geofencing |

---

## API Reference

### Core

| Method | Description |
|--------|-------------|
| `initialize(config:)` | Initialize the SDK |
| `trackScreen(_ path:title:params:)` | Record a screen view |
| `trackSearch(_ query:params:)` | Record a search query |
| `track(event:parameters:)` | Send a custom analytics event |
| `setUserId(_)` | Identify the current user |
| `resetUser()` | Clear user identity (logout) |
| `setUserProperties(_)` | Set persistent user properties |
| `handleDeepLink(_)` | Process a deep link and capture UTM parameters |
| `setTrackingConsent(_)` | Apply host tracking consent and reconcile collection immediately |
| `setLocationConsent(_)` | Apply host location consent; revocation cancels and clears location |
| `optOut()` | Stop all tracking |
| `optIn()` | Resume tracking |
| `deleteUserData()` | Erase all user data |

Dashboard geo-zones are available after settings fetch through
`Cypien.shared.workspaceSettings.geoZones` (iOS) or
`CypienSDK.workspaceSettings.geoZones` (Android). Ticket 12 delivers the
Native registration is consent-gated and supports typed
circle `enter`/`exit` transitions. iOS reserves capacity after counting host
regions. Android requires fine location and an explicit `maxCypienGeofences`
allocation because its 100-alert platform limit is shared with host alerts.
The SDK only reconciles its `cypien.geo.*` identifiers.

### Commerce (`commerce`)

| Method | Event |
|--------|-----------|
| `viewItem(item:currency:value:)` | `view_item` |
| `viewItemList(items:listName:listId:)` | `view_item_list` |
| `selectItem(item:listName:)` | `select_item` |
| `addToCart(item:currency:value:)` | `add_to_cart` |
| `removeFromCart(item:currency:value:)` | `remove_from_cart` |
| `viewCart(items:currency:value:)` | `view_cart` |
| `beginCheckout(items:currency:value:coupon:)` | `begin_checkout` |
| `addShippingInfo(items:currency:value:shippingTier:)` | `add_shipping_info` |
| `addPaymentInfo(items:currency:value:paymentType:)` | `add_payment_info` |
| `purchase(transactionId:items:currency:value:tax:shipping:coupon:)` | `purchase` |

### Content (`content`)

| Method | Description |
|--------|-------------|
| `fetchDescription(sku:tag:category:lang:)` | Fetch a personalized product description |
| `fetchProductImage(sku:tag:category:lang:)` | Fetch a personalized product image |
| `fetchImage(tag:lang:)` | Fetch a dynamic campaign / banner image |
| `onContentReady(tag:callback:)` | Register a callback for when content is ready |

### iOS SwiftUI Modifiers

| Modifier | Description |
|----------|-------------|
| `.cypienDescription(sku:category:) { text in }` | Product description callback |
| `.cypienProductImage(sku:category:) { url in }` | Product image callback |
| `.cypienImage(tag:) { url, link in }` | Dynamic image callback |
| `.cypienTriggers()` | Auto-display popups and banners |

### CypienItem

```swift
CypienItem(
    itemId: "SKU-001",          // Required
    itemName: "Product Name",
    itemCategory: "Category",
    itemBrand: "Brand",
    price: 49.99,
    quantity: 1,
    currency: "USD",
    discount: 5.0,
    index: 0,
    itemListName: "Featured"
)
```

---

## Project Structure

```
cypien-mobile-sdk/
├── ios/Sources/CypienSDK/
│   ├── Core/           # Cypien public API, CypienConfig, models
│   ├── Content/        # Content management (description, image)
│   ├── Managers/       # Session, interest, deep link, screen
│   ├── Emitters/       # Backend event emission
│   ├── Processors/     # Segment and pattern calculation
│   ├── Trackers/       # Touch, scroll, form tracking
│   └── SwiftUI/        # View modifiers
├── android/            # Android SDK (Kotlin)
├── react-native/       # React Native wrapper (TypeScript)
└── flutter/            # Flutter wrapper
```

---

## License

MIT © [Cypien AI](https://cypien.ai)
