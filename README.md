# Cypien Mobile SDK

[![iOS](https://img.shields.io/badge/iOS-13.0%2B-blue?logo=apple)](https://developer.apple.com)
[![Android](https://img.shields.io/badge/Android-API%2021%2B-green?logo=android)](https://developer.android.com)
[![React Native](https://img.shields.io/badge/React%20Native-0.70%2B-61DAFB?logo=react)](https://reactnative.dev)
[![Version](https://img.shields.io/badge/version-1.0.0-orange)](https://github.com/Cypien-AI/cypien-mobile-sdk/releases)
[![License](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

Mobile SDK for behavioral analytics and personalized content delivery. Tracks user interactions to build interest profiles and serves personalized product descriptions, images, and banners — bringing web-level personalization to native mobile apps.

**How it works:** Screen views, product interactions, and purchase events are collected automatically. The backend processes this data to assign the user an interest segment (e.g. `sport`, `electronics`). On product detail pages, descriptions and images are filtered by that interest in real time.

---

## Example App

See the SDK in action with a full working integration for iOS and Android:

**[Cypien SDK Test App](https://github.com/Cypien-AI/sdk-test-app)** — covers home, category, product detail, cart, and checkout screens.

---

## Table of Contents

- [Requirements](#requirements)
- [Installation](#installation)
- [Setup](#setup)
- [Analytics Account](#analytics-account)
- [Page Integration](#page-integration)
  - [Home](#home)
  - [Category / List](#category--list)
  - [Product Detail](#product-detail)
  - [Cart](#cart)
  - [Checkout](#checkout)
  - [Purchase](#purchase)
  - [Search](#search)
- [User Management](#user-management)
- [Personalization](#personalization)
- [Triggers & Dynamic Content](#triggers--dynamic-content)
- [Debug & Testing](#debug--testing)
- [Privacy / GDPR](#privacy--gdpr)
- [How It Works](#how-it-works)
- [Configuration](#configuration)
- [API Reference](#api-reference)

---

## Requirements

| Platform | Minimum |
|----------|---------|
| iOS | 13.0+, Swift 5.9+, Xcode 15+ |
| Android | API 21+ (Android 5.0), Kotlin 1.9+ |
| React Native | 0.70+ |

---

## Installation

### iOS — Swift Package Manager

In Xcode, open **File → Add Package Dependencies** and enter:

```
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Or add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Cypien-AI/cypien-mobile-sdk.git", from: "1.0.0"),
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

> **Firebase (Optional):** If your app already includes `FirebaseAnalytics`, Cypien events are automatically forwarded to GA4. No extra configuration needed.

---

### Android — Gradle

> **Note:** The Android package will be published to GitHub Packages (`https://maven.pkg.github.com/Cypien-AI/cypien-mobile-sdk`). Contact us for early access.

Once published, add to `settings.gradle`:

```gradle
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
        maven {
            url = uri("https://maven.pkg.github.com/Cypien-AI/cypien-mobile-sdk")
            credentials {
                username = providers.gradleProperty("gpr.user")
                    .orElse(System.getenv("GITHUB_USERNAME") ?: "").get()
                password = providers.gradleProperty("gpr.token")
                    .orElse(System.getenv("GITHUB_TOKEN") ?: "").get()
            }
        }
    }
}
```

And to `app/build.gradle`:

```gradle
dependencies {
    implementation 'io.cypien:sdk-android:1.0.0'
}
```

> **Firebase (Optional):** If `google-services.json` is present, Cypien events are automatically forwarded to GA4.

---

### React Native — npm

> **Note:** `@cypien/react-native-sdk` will be available on npm soon. Contact us for early access.

Once published:

```bash
npm install @cypien/react-native-sdk
# then
cd ios && pod install
```

---

## Setup

Initialize the SDK once at app startup. You need two values from the Cypien Dashboard: **Workspace ID** and **API Key**.

### iOS

**SwiftUI (`@main` App):**

```swift
import CypienSDK

@main
struct MyApp: App {
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID",
            apiKey: "YOUR_API_KEY"
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .cypienTriggers()
                .onOpenURL { url in
                    CypienSDK.shared.handleDeepLink(url)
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
    CypienSDK.shared.initialize(config: CypienConfig(
        workspaceId: "YOUR_WORKSPACE_ID",
        apiKey: "YOUR_API_KEY"
    ))
    return true
}

func applicationDidBecomeActive(_ application: UIApplication) {
    CypienSDK.shared.applicationDidBecomeActive()
}

func applicationDidEnterBackground(_ application: UIApplication) {
    CypienSDK.shared.applicationDidEnterBackground()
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
import { initialize } from '@cypien/react-native-sdk'

initialize({ workspaceId: 'YOUR_WORKSPACE_ID' })
```

---

## Analytics Account

To surface Cypien dimensions (interest segment, personalization score, content interactions) in your GA4 account, connect your analytics property before going live:

1. Open [Cypien Dashboard](https://dashboard.cypien.ai)
2. Go to **Settings → Analytics → Connect GA4**
3. Sign in with Google — use an account with at least **Editor** access on the GA4 property
4. Select the GA4 property to connect

> Without this step, the SDK continues to collect and send events. However, Cypien-specific dimensions will not appear in GA4 reports.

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
            CypienSDK.shared.trackScreen("/", title: "Home")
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
import { trackScreen, content } from '@cypien/react-native-sdk'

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
            CypienSDK.shared.trackScreen(
                "/collections/\(category.slug)",
                title: category.name
            )
            CypienSDK.shared.commerce.viewItemList(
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
                    CypienSDK.shared.commerce.addToCart(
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
            CypienSDK.shared.trackScreen("/products/\(product.sku)", title: product.name)
            CypienSDK.shared.commerce.viewItem(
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
import { trackScreen, commerce, content } from '@cypien/react-native-sdk'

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
    CypienSDK.shared.trackScreen("/cart", title: "Cart")
    CypienSDK.shared.commerce.viewCart(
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
    CypienSDK.shared.trackScreen("/checkout", title: "Checkout")
    CypienSDK.shared.commerce.beginCheckout(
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
CypienSDK.shared.commerce.purchase(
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
CypienSDK.shared.trackScreen("/search", title: "Search")
CypienSDK.shared.trackSearch(query)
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
CypienSDK.shared.setUserId("user-123")
CypienSDK.shared.setUserProperties(["plan": "premium", "country": "US"])

// On logout
CypienSDK.shared.resetUser()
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
CypienSDK.shared.onInterestUpdated { interest in
    // "sport", "electronics", "home", etc.
}

let currentInterest = CypienSDK.shared.currentInterest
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
CypienSDK.shared.dynamicContent.onAction { action in
    DispatchQueue.main.async {
        switch action {
        case .show(let tag, let content):   // show UI element for tag
        case .hide(let tag):                // hide UI element for tag
        case .replace(let tag, let content): // update content for tag
        }
    }
}

CypienSDK.shared.dynamicContent.evaluate(forScreen: "/")
```

---

## Debug & Testing

```swift
// iOS — development config
CypienSDK.shared.initialize(config: CypienConfig(
    workspaceId: "YOUR_WORKSPACE_ID",
    debugMode: true,      // Enable console logging
    emitInterval: 5.0     // Flush every 5s instead of 15s
))

// Force a specific interest segment
CypienSDK.shared.debug.setInterestOverride(interest: "sport", durationDays: 1)

// Flush the event buffer immediately
CypienSDK.shared.debug.forceEmit()

// Fetch the current assigned interest from the backend
let interest = await CypienSDK.shared.debug.fetchInterest()
```

```kotlin
// Android
CypienSDK.debug.setInterestOverride("sport", durationDays = 1)
CypienSDK.debug.forceEmit()
```

> Use `debugMode: false` and the default `emitInterval: 15.0` in production.

---

## Privacy / GDPR

```swift
// iOS
CypienSDK.shared.optOut()          // Stop all tracking
CypienSDK.shared.optIn()           // Resume tracking
CypienSDK.shared.deleteUserData()  // Erase all user data (GDPR Art. 17)
```

```kotlin
// Android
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
   └─ Fetches workspace settings: trigger rules, content slots, interest hierarchy

2. Behavioral Data Collection
   └─ trackScreen(), commerce.viewItem(), addToCart(), trackSearch() ...
      Events are buffered in memory

3. Batch Emission (every 15s)
   └─ POST /v1/events → Cypien backend
   └─ Forwarded to Firebase GA4 (if available)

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
    emitInterval: 15.0,                 // Seconds between batch sends
    emitMode: .dual                     // .dual | .ga4Only | .backendOnly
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
    emitMode = EmitMode.DUAL
)
```

| Parameter | Default | Description |
|-----------|---------|-------------|
| `workspaceId` | — | **Required.** Obtained from Cypien Dashboard |
| `apiKey` | — | **Required.** SDK API key — obtained from Cypien Dashboard |
| `debugMode` | `false` | Enables verbose console logging |
| `emitInterval` | `15.0` | Seconds between event batch sends |
| `emitMode` | `.dual` | `dual`: GA4 + backend, `ga4Only`, `backendOnly` |
| `environment` | `.production` | Target environment (`.production` only) |

---

## API Reference

### Core

| Method | Description |
|--------|-------------|
| `initialize(config:)` | Initialize the SDK |
| `trackScreen(_ path:title:params:)` | Record a screen view |
| `trackSearch(_ query:params:)` | Record a search query |
| `track(event:parameters:)` | Send a custom GA4 event |
| `setUserId(_)` | Identify the current user |
| `resetUser()` | Clear user identity (logout) |
| `setUserProperties(_)` | Set persistent user properties |
| `handleDeepLink(_)` | Process a deep link and capture UTM parameters |
| `optOut()` | Stop all tracking |
| `optIn()` | Resume tracking |
| `deleteUserData()` | Erase all user data |

### Commerce (`commerce`)

| Method | GA4 Event |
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
│   ├── Core/           # CypienSDK, CypienConfig, models
│   ├── Content/        # Content management (description, image)
│   ├── Managers/       # Session, interest, deep link, screen
│   ├── Emitters/       # Event emission, GA4 bridge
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
