# Cypien Mobile SDK

iOS SDK for personalized product content, A/B testing, dynamic content, and analytics.

## Requirements

- iOS 13.0+
- Swift 5.9+
- Xcode 15+

## Installation

### Swift Package Manager (Recommended)

Add the package to your Xcode project:

```
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Or add to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Cypien-AI/cypien-mobile-sdk.git", from: "1.0.0"),
]
```

### Firebase (Optional)

The SDK detects Firebase at runtime. If your app already includes Firebase Analytics, Cypien events are automatically forwarded to GA4. No configuration needed — just ensure `FirebaseAnalytics` is in your app's dependencies.

## Quick Start

### 1. Initialize (App Entry Point)

```swift
import CypienSDK

@main
struct MyApp: App {
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "<YOUR_WORKSPACE_ID>"
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .cypienTriggers()  // Auto-display popups/banners
                .onOpenURL { url in
                    CypienSDK.shared.handleDeepLink(url)
                }
        }
    }
}
```

### 2. User Identification

```swift
// After login
CypienSDK.shared.setUserId("user-123")

// After logout
CypienSDK.shared.resetUser()
```

### 3. Product Detail Page

```swift
struct ProductDetailView: View {
    let product: Product
    @State private var personalizedDesc: String?
    @State private var personalizedImageUrl: URL?

    var body: some View {
        ScrollView {
            // Personalized product image
            if let imageUrl = personalizedImageUrl {
                AsyncImage(url: imageUrl)
            } else {
                AsyncImage(url: URL(string: product.defaultImageUrl))
            }

            // Personalized description
            Text(personalizedDesc ?? product.defaultDescription)
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/products/\(product.sku)", title: product.name)

            CypienSDK.shared.commerce.viewItem(
                item: CypienItem(
                    itemId: product.sku,
                    itemName: product.name,
                    itemCategory: product.category,
                    itemBrand: product.brand,
                    price: product.price,
                    quantity: 1
                ),
                currency: "TRY",
                value: product.price
            )
        }
        // Personalized description (SwiftUI modifier)
        .cypienDescription(sku: product.sku, category: product.category) { text in
            personalizedDesc = text
        }
        // Personalized product image (SwiftUI modifier)
        .cypienProductImage(sku: product.sku, category: product.category) { url in
            personalizedImageUrl = url
        }
    }
}
```

### 4. Home / Listing Page

```swift
struct HomeView: View {
    var body: some View {
        ScrollView {
            // Dynamic campaign banner
            CypienBanner(tag: "home_banner")

            ProductGrid(products: products)
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/", title: "Home")
        }
    }
}

struct CypienBanner: View {
    let tag: String
    @State private var bannerUrl: URL?

    var body: some View {
        Group {
            if let url = bannerUrl {
                AsyncImage(url: url)
            }
        }
        .cypienImage(tag: tag) { url, _ in
            bannerUrl = url
        }
    }
}
```

### 5. Commerce Events

```swift
// Add to cart
CypienSDK.shared.commerce.addToCart(
    item: cypienItem, currency: "TRY", value: price
)

// View cart
CypienSDK.shared.commerce.viewCart(
    items: cartItems, currency: "TRY", value: total
)

// Purchase
CypienSDK.shared.commerce.purchase(
    transactionId: orderId,
    items: cartItems,
    currency: "TRY",
    value: totalAmount
)
```

### 6. Search Tracking

```swift
CypienSDK.shared.trackScreen("/search", title: "Search")
CypienSDK.shared.trackSearch(query)
```

## API Reference

### Core

| Method | Description |
|--------|-------------|
| `CypienSDK.shared.initialize(config:)` | Initialize SDK with workspace config |
| `CypienSDK.shared.setUserId(_)` | Identify user after login |
| `CypienSDK.shared.resetUser()` | Clear user identity on logout |
| `CypienSDK.shared.trackScreen(_:title:)` | Track screen view |
| `CypienSDK.shared.trackSearch(_)` | Track search query |
| `CypienSDK.shared.handleDeepLink(_)` | Handle campaign deep links |

### Content

| Method | Description |
|--------|-------------|
| `content.fetchDescription(sku:tag:category:lang:)` | Fetch personalized product description |
| `content.fetchProductImage(sku:tag:category:lang:)` | Fetch personalized product image |
| `content.fetchImage(tag:lang:)` | Fetch dynamic campaign image |
| `content.bindDescription(sku:tag:category:lang:callback:)` | Register + fetch description |
| `content.bindProductImage(sku:tag:category:lang:callback:)` | Register + fetch product image |
| `content.bindImage(tag:lang:callback:)` | Register + fetch dynamic image |

### Commerce

| Method | Description |
|--------|-------------|
| `commerce.viewItem(item:currency:value:)` | Product page viewed |
| `commerce.addToCart(item:currency:value:)` | Item added to cart |
| `commerce.removeFromCart(item:currency:value:)` | Item removed from cart |
| `commerce.viewCart(items:currency:value:)` | Cart page viewed |
| `commerce.beginCheckout(items:currency:value:coupon:)` | Checkout started |
| `commerce.purchase(transactionId:items:currency:value:tax:shipping:coupon:)` | Purchase completed |

### A/B Testing

| Method | Description |
|--------|-------------|
| `abTest.isInVariant(_)` | Check if user is in variant group |
| `abTest.getVariant(_)` | Get assigned variant for a test |
| `abTest.trackExposure(_:screen:sku:)` | Track test exposure |

### SwiftUI Modifiers

```swift
.cypienDescription(sku:category:) { text in ... }      // Product description
.cypienProductImage(sku:category:) { url in ... }       // Product image
.cypienImage(tag:) { url, link in ... }                 // Dynamic image
.cypienTriggers()                                        // Auto popup/banner display
```

### Privacy / GDPR

```swift
CypienSDK.shared.optOut()          // Stop tracking
CypienSDK.shared.optIn()           // Resume tracking
CypienSDK.shared.deleteUserData()  // Delete all user data
```

## Configuration Options

```swift
CypienConfig(
    workspaceId: "66",              // Required: workspace identifier
    apiKey: nil,                     // Optional: API key (future use)
    environment: .production,        // .production, .staging, or .custom(url:)
    debugMode: false,                // Enable console logging
    emitInterval: 30.0,              // Event batch interval (seconds)
    emitMode: .dual                  // .dual (GA4+backend), .ga4Only, .backendOnly
)
```

## How It Works

1. **SDK Init** — Fetches workspace settings (interest hierarchy, A/B tests, content slots, triggers)
2. **User Tracking** — Tracks screens, searches, and commerce events
3. **Interest Assignment** — Backend assigns user interest based on behavior (refreshed every 20 min)
4. **Content Personalization** — Fetches product descriptions and images filtered by user's interest
5. **A/B Testing** — Evaluates tests on screen view, assigns variants, can override interest
6. **Dynamic Content** — Shows/hides content based on conditions (segment, interest, scroll depth, etc.)
7. **Event Emission** — Batches events and sends to Cypien backend + GA4 (if available)

## Project Structure

```
cypien-mobile-sdk/
├── Package.swift              # SPM package definition
├── ios/
│   ├── Sources/CypienSDK/
│   │   ├── Core/              # CypienSDK, CypienConfig, Models
│   │   ├── Content/           # ContentManager (description, image)
│   │   ├── Managers/          # Session, Interest, DeepLink, Screen
│   │   ├── Emitters/          # Event emission, GA4Bridge
│   │   ├── Processors/        # Segment/pattern calculation
│   │   ├── Trackers/          # Touch, scroll, form, error tracking
│   │   └── SwiftUI/           # View modifiers
│   └── Tests/
├── android/                   # Android SDK (Kotlin)
├── react-native/              # React Native wrapper
└── flutter/                   # Flutter wrapper
```

## License

MIT
