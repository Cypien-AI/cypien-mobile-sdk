# Cypien Mobile SDK - Customer Cheat Sheet

> Quick reference guide for integrating Cypien SDK into your mobile app.

---

## 📱 iOS - Copy & Paste Integration

### 1. AppDelegate.swift (Minimal Setup)

```swift
import SwiftUI
import CypienSDK

@main
struct MyApp: App {
    
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID",  // From Cypien dashboard
            debugMode: false,                   // Set true for development
            emitMode: .dual                     // Send to both GA4 and Cypien backend
        ))
    }
    
    var body: some Scene {
        WindowGroup {
            ContentView()
                // Enable automatic trigger handling (popups/banners)
                .cypienTriggers()
                // Handle deep links for UTM tracking
                .onOpenURL { url in
                    CypienSDK.shared.handleDeepLink(url)
                }
        }
    }
}
```

### 2. ProductDetailView.swift (With Description)

```swift
import SwiftUI
import CypienSDK

struct ProductDetailView: View {
    let product: Product
    @State private var cypienDescription: String? = nil
    @State private var dynamicImageUrl: URL? = nil
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading) {
                // Dynamic image from Cypien (if available)
                if let imageUrl = dynamicImageUrl {
                    AsyncImage(url: imageUrl)
                        .frame(height: 300)
                        .overlay(
                            Text("Personalized").font(.caption)
                                .padding(8).background(.ultraThinMaterial)
                        )
                }
                
                Text(product.name).font(.title)
                
                // Personalized description (falls back to default)
                Text(cypienDescription ?? product.description)
                    .padding()
                    .background(cypienDescription != nil ? 
                        Color.orange.opacity(0.1) : Color.clear)
                
                Button("Add to Cart") {
                    CypienSDK.shared.commerce.addToCart(
                        item: product.toCypienItem(),
                        currency: "TRY",
                        value: product.price
                    )
                }
            }
        }
        .onAppear {
            // Track screen view
            CypienSDK.shared.trackScreen("/products/\(product.sku)")
            
            // Track product view
            CypienSDK.shared.commerce.viewItem(
                item: product.toCypienItem(),
                currency: "TRY",
                value: product.price
            )
        }
        // Fetch personalized description
        .cypienDescription(sku: product.sku, category: product.category) { text in
            cypienDescription = text
        }
        // Fetch dynamic image
        .cypienImage(tag: "product_main_image") { url, _ in
            dynamicImageUrl = url
        }
    }
}
```

### 3. HomeView.swift (With Dynamic Banner)

```swift
import SwiftUI
import CypienSDK

struct HomeView: View {
    @State private var bannerUrl: URL? = nil
    @State private var showPromo = false
    @State private var promoText: String? = nil
    
    var body: some View {
        ScrollView {
            VStack {
                // Dynamic banner
                if let url = bannerUrl {
                    AsyncImage(url: url)
                        .frame(height: 200)
                }
                
                // Dynamic promo banner
                if showPromo, let text = promoText {
                    HStack {
                        Image(systemName: "tag.fill")
                        Text(text)
                        Spacer()
                        Button { showPromo = false } label: {
                            Image(systemName: "xmark")
                        }
                    }
                    .padding()
                    .background(Color.orange.opacity(0.1))
                }
                
                // Product grid
                ProductGrid()
            }
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/", title: "Home")
            
            // Listen for dynamic content actions
            CypienSDK.shared.dynamicContent.onAction { action in
                switch action {
                case .show("home_promo", let content):
                    showPromo = true
                    promoText = content?.text
                case .hide("home_promo"):
                    showPromo = false
                default: break
                }
            }
        }
        .cypienImage(tag: "home_banner") { url, _ in
            bannerUrl = url
        }
    }
}
```

### 4. CartView.swift (E-commerce Events)

```swift
import SwiftUI
import CypienSDK

struct CartView: View {
    let items: [CartItem]
    
    var body: some View {
        List {
            ForEach(items) { item in
                CartItemRow(item: item)
            }
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/cart")
            
            // Track cart view with items
            CypienSDK.shared.commerce.viewCart(
                items: items.map { $0.toCypienItem() },
                currency: "TRY",
                value: items.reduce(0) { $0 + $1.total }
            )
        }
        
        Button("Checkout") {
            CypienSDK.shared.commerce.beginCheckout(
                items: items.map { $0.toCypienItem() },
                currency: "TRY",
                value: total
            )
        }
    }
    
    func purchaseCompleted(orderId: String) {
        CypienSDK.shared.commerce.purchase(
            transactionId: orderId,
            items: items.map { $0.toCypienItem() },
            currency: "TRY",
            value: total
        )
    }
}
```

---

## 📱 Android - Copy & Paste Integration

### 1. Application.kt (Minimal Setup)

```kotlin
package com.yourcompany.yourapp

import android.app.Application
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienEnvironment
import io.cypien.sdk.core.EmitMode

class MyApplication : Application() {
    
    override fun onCreate() {
        super.onCreate()
        
        CypienSDK.initialize(
            this,
            CypienConfig(
                workspaceId = "YOUR_WORKSPACE_ID",  // From Cypien dashboard
                debugMode = false,                   // Set true for development
                emitMode = EmitMode.DUAL             // Send to both GA4 and Cypien backend
            )
        )
    }
}
```

**AndroidManifest.xml:**
```xml
<application
    android:name=".MyApplication"
    android:label="@string/app_name"
    ...>
    ...
    <activity android:name=".MainActivity">
        <intent-filter>
            <action android:name="android.intent.action.MAIN" />
            <category android:name="android.intent.category.LAUNCHER" />
        </intent-filter>
        
        <!-- Deep link handler -->
        <intent-filter>
            <action android:name="android.intent.action.VIEW" />
            <category android:name="android.intent.category.DEFAULT" />
            <category android:name="android.intent.category.BROWSABLE" />
            <data android:scheme="yourapp" android:host="open" />
        </intent-filter>
    </activity>
</application>
```

### 2. ProductDetailActivity.kt (With Description)

```kotlin
package com.yourcompany.yourapp

import android.os.Bundle
import android.widget.ImageView
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import coil.load
import io.cypien.sdk.core.CypienContentResult
import io.cypien.sdk.core.CypienSDK

class ProductDetailActivity : AppCompatActivity() {
    
    private lateinit var productImage: ImageView
    private lateinit var productDescription: TextView
    private lateinit var addToCartButton: Button
    
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_product_detail)
        
        productImage = findViewById(R.id.productImage)
        productDescription = findViewById(R.id.productDescription)
        addToCartButton = findViewById(R.id.addToCartButton)
        
        val product = intent.getParcelableExtra<Product>("product")
        
        // Track screen
        CypienSDK.trackScreen("/products/${product.sku}")
        
        // Track product view
        CypienSDK.commerce.viewItem(
            item = product.toCypienItem(),
            currency = "TRY",
            value = product.price
        )
        
        // Fetch personalized description
        CypienSDK.content.onContentReady("product_description") { result ->
            runOnUiThread {
                when (result) {
                    is CypienContentResult.Description -> {
                        productDescription.text = result.text
                        productDescription.setBackgroundColor(
                            resources.getColor(R.color.personalized_bg, null)
                        )
                    }
                    else -> {
                        productDescription.text = product.description
                    }
                }
            }
        }
        CypienSDK.content.fetchDescription(
            sku = product.sku,
            tag = "product_description",
            category = product.category
        )
        
        // Fetch dynamic image
        CypienSDK.content.onContentReady("product_main_image") { result ->
            runOnUiThread {
                if (result is CypienContentResult.Image) {
                    productImage.load(result.url)
                } else {
                    productImage.load(product.imageUrl)
                }
            }
        }
        CypienSDK.content.fetchImage("product_main_image")
        
        // Add to cart
        addToCartButton.setOnClickListener {
            CypienSDK.commerce.addToCart(
                item = product.toCypienItem(),
                currency = "TRY",
                value = product.price
            )
        }
    }
    
    override fun onNewIntent(intent: Intent?) {
        super.onNewIntent(intent)
        intent?.data?.let { uri ->
            CypienSDK.handleDeepLink(uri)
        }
    }
}
```

### 3. HomeActivity.kt (With Dynamic Banner)

```kotlin
package com.yourcompany.yourapp

import android.os.Bundle
import android.view.View
import android.widget.ImageView
import androidx.appcompat.app.AppCompatActivity
import coil.load
import io.cypien.sdk.content.CypienDynamicAction
import io.cypien.sdk.core.CypienContentResult
import io.cypien.sdk.core.CypienSDK

class HomeActivity : AppCompatActivity() {
    
    private lateinit var bannerImage: ImageView
    private lateinit var promoBanner: View
    private lateinit var promoText: TextView
    
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_home)
        
        bannerImage = findViewById(R.id.bannerImage)
        promoBanner = findViewById(R.id.promoBanner)
        promoText = findViewById(R.id.promoText)
        
        // Track screen
        CypienSDK.trackScreen("/", "Home")
        
        // Listen for dynamic content actions
        CypienSDK.dynamicContent.onAction { action ->
            runOnUiThread {
                when (action) {
                    is CypienDynamicAction.Show -> {
                        if (action.tag == "home_promo") {
                            promoBanner.visibility = View.VISIBLE
                            promoText.text = action.content?.text
                        }
                    }
                    is CypienDynamicAction.Hide -> {
                        if (action.tag == "home_promo") {
                            promoBanner.visibility = View.GONE
                        }
                    }
                    else -> {}
                }
            }
        }
        
        // Fetch dynamic banner
        CypienSDK.content.onContentReady("home_banner") { result ->
            runOnUiThread {
                if (result is CypienContentResult.Image) {
                    bannerImage.load(result.url)
                }
            }
        }
        CypienSDK.content.fetchImage("home_banner")
    }
}
```

### 4. CartActivity.kt (E-commerce Events)

```kotlin
package com.yourcompany.yourapp

import android.os.Bundle
import androidx.appcompat.app.AppCompatActivity
import io.cypien.sdk.core.CypienSDK

class CartActivity : AppCompatActivity() {
    
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_cart)
        
        val items = getCartItems()
        val total = items.sumOf { it.total }
        
        // Track screen
        CypienSDK.trackScreen("/cart")
        
        // Track cart view
        CypienSDK.commerce.viewCart(
            items = items.map { it.toCypienItem() },
            currency = "TRY",
            value = total
        )
        
        findViewById<Button>(R.id.checkoutButton).setOnClickListener {
            CypienSDK.commerce.beginCheckout(
                items = items.map { it.toCypienItem() },
                currency = "TRY",
                value = total
            )
            startCheckout()
        }
    }
    
    fun onPurchaseCompleted(orderId: String) {
        val items = getCartItems()
        val total = items.sumOf { it.total }
        
        CypienSDK.commerce.purchase(
            transactionId = orderId,
            items = items.map { it.toCypienItem() },
            currency = "TRY",
            value = total
        )
    }
}
```

---

## 🔧 Common Issues & Solutions

### Issue 1: SDK Not Initializing

**Symptoms:** No logs from CypienSDK, no events appearing in dashboard.

**Check:**
```swift
// iOS: Check initialization
if !CypienSDK.shared.isInitialized {
    print("SDK not initialized")
}

// Android: Check initialization
if (!CypienSDK.isInitialized) {
    Log.e("Cypien", "SDK not initialized")
}
```

**Solution:**
- iOS: Ensure `initialize()` is called in `App.init()` or `@main struct`
- Android: Ensure `Application` class is registered in `AndroidManifest.xml`

### Issue 2: Interest Showing as "-1"

**Symptoms:** All users have "-1" interest in dashboard.

**Check:**
```swift
// iOS
print(CypienSDK.shared.currentInterest)  // Should not be nil or "-1"

// Android
Log.d("Cypien", CypienSDK.currentInterest ?: "null")
```

**Solution:**
- Verify workspaceId is correct
- Check network connectivity
- Enable debugMode to see detailed logs
- Wait for first interest fetch (20 min cache)

### Issue 3: Description Not Loading

**Symptoms:** Product description stays empty or shows default.

**Check:**
```swift
// Add logging
CypienSDK.shared.content.onContentReady(tag: "product_description") { result in
    print("Content result: \(result)")  // Check what you receive
}
```

**Solution:**
- Verify SKU matches between app and Cypien dashboard
- Check that product has description variants in dashboard
- Ensure user has an assigned interest

### Issue 4: Deep Links Not Working

**Symptoms:** UTM params not tracked, overrides not applied.

**iOS Check:**
```swift
// Verify URL scheme in Info.plist
// Verify .onOpenURL is attached to WindowGroup
```

**Android Check:**
```kotlin
// Verify intent-filter in AndroidManifest.xml
// Verify handleDeepLink is called in onNewIntent
```

**Solution:**
- Test with actual deep link: `yourapp://open?utm_source=test`
- Check logs for "Deep link received" message

---

## ✅ Pre-Launch Validation Checklist

### iOS
- [ ] SDK initializes without errors
- [ ] `trackScreen()` called on every screen
- [ ] Deep links handled via `.onOpenURL()`
- [ ] Product detail fetches description successfully
- [ ] E-commerce events firing (view_item, add_to_cart, purchase)
- [ ] GDPR methods accessible (optOut, optIn, deleteUserData)
- [ ] No crashes in debug mode
- [ ] App Store Privacy manifest valid

### Android
- [ ] SDK initializes in Application.onCreate
- [ ] `trackScreen()` called on every Activity
- [ ] Deep links handled via `onNewIntent()`
- [ ] Product detail fetches description successfully
- [ ] E-commerce events firing
- [ ] ProGuard rules applied (if using minification)
- [ ] No crashes in debug mode

### Dashboard Verification
- [ ] Workspace ID correct
- [ ] Interests defined
- [ ] Product descriptions created
- [ ] A/B tests configured (if using)
- [ ] UTM override rules set up (if using)
- [ ] Real-time events visible in dashboard

---

## 📞 Support

- **Documentation:** https://docs.cypien.ai/mobile-sdk
- **Dashboard:** https://dashboard.cypien.ai
- **Support:** support@cypien.ai
- **Slack:** #mobile-sdk-support
