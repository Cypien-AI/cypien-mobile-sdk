# Android Integration Guide (Kotlin — Compose & XML)

> **Türkçe versiyon:** [Android Kotlin Entegrasyon Rehberi (TR)](../tr/android-kotlin.md)  
> **Using Java?** See the [Android Java Guide](android-java.md).

**Minimum requirements:** Android API 21+ (`minSdk 21`), `compileSdk 34+`, Kotlin 1.9+ / 2.x.

---

## 1. Installation (Maven Central)

Ensure `mavenCentral()` is in `settings.gradle.kts` (or `settings.gradle`), then add the dependency in `app/build.gradle.kts`:

```kotlin
dependencies {
    implementation("ai.cypien:cypien-sdk:2.0.1")
}
```

Or in Groovy `app/build.gradle`:

```groovy
dependencies {
    implementation 'ai.cypien:cypien-sdk:2.0.1'
}
```

---

## 2. Deep Link Registration (`AndroidManifest.xml`)

Register your custom URL scheme (matching **Dashboard → Settings → Platforms → Deep Link Scheme**) on your launcher `Activity` so QR pairing and QA preview links open your app:

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTask">

    <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
    </intent-filter>

    <!-- Cypien Mobile Studio QR & QA Deep Links -->
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="myshop" android:host="cypien-studio" />
        <data android:scheme="myshop" android:host="studio" />
    </intent-filter>
</activity>
```

---

## 3. Initialization (`Application` + `MainActivity`)

Initialize once in your `Application` class:

```kotlin
import android.app.Application
import io.cypien.sdk.core.Cypien
import io.cypien.sdk.core.CypienConfig

class MyShopApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val config = CypienConfig.Builder(YOUR_WORKSPACE_ID, "YOUR_SDK_API_KEY")
            .setDebugMode(BuildConfig.DEBUG)
            .build()
        Cypien.init(this, config)

        // Call after user accepts your GDPR/analytics consent prompt:
        Cypien.setTrackingConsent(true)
    }
}
```

Forward both cold-start and warm-start deep links in `MainActivity`:

```kotlin
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import io.cypien.sdk.core.Cypien

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        intent?.data?.let { Cypien.handleDeepLink(it) }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        intent.data?.let { Cypien.handleDeepLink(it) }
    }
}
```

---

## 4. Screen, User & E-Commerce Tracking

```kotlin
import io.cypien.sdk.core.Cypien
import io.cypien.sdk.core.CypienItem

// Screen view
Cypien.trackScreen("ProductDetail", "/products/SKU-1042", "Air Runner Pro")

// Logged-in user
Cypien.setUserId("user_48291")
Cypien.setUserProperties(mapOf("tier" to "gold", "loyalty_points" to 1450))

// E-Commerce (GA4-compatible)
val item = CypienItem(
    itemId = "SKU-1042",
    itemName = "Air Runner Pro",
    price = 2499.90,
    quantity = 1,
    itemCategory = "Shoes",
    itemBrand = "MyShop"
)

Cypien.commerce().trackViewItem(item, "TRY", 2499.90)
Cypien.commerce().trackAddToCart(item, "TRY", 2499.90)
Cypien.commerce().trackBeginCheckout(listOf(item), "TRY", 2499.90)
Cypien.commerce().trackPurchase("ORD-99102", listOf(item), "TRY", 2499.90)
```

---

## 5. Experiment V2 (A/B Testing) & Recommendations

```kotlin
import kotlinx.coroutines.launch

// Inside a coroutine scope (e.g., lifecycleScope / viewModelScope):
lifecycleScope.launch {
    // Experiment V2
    val arm = Cypien.experiments().getArm("checkout_cta_test")
    if (arm != null) {
        Cypien.experiments().trackExposure("checkout_cta_test")
        if (arm.armKey == "variant_a") {
            // Render variant UI
        }
    }

    // Structured JSON Recommendations
    val reco = Cypien.recommendations().fetch(
        slotKey = "home_carousel",
        category = "Shoes",
        limit = 10
    )
    reco.cards.forEach { card ->
        // Render product card
    }
}
```

---

## 6. Generative UI (`popup`, `bottom_sheet`, `banner`, `toast`, `inline_slot`)

Modal overlays (`popup`, `bottom_sheet`, `banner`, `toast`) display automatically over the active `Activity`.

### Inline Slot in Jetpack Compose

Subscribe to a named `slotKey` (e.g., `home_reco`) via `Cypien.inApp().registerInlinePreviewListener(...)`. When a GenUI inline message is active, render it inside an `AndroidView` `WebView`; otherwise render your native fallback:

```kotlin
@Composable
fun CypienInlineSlot(
    slotKey: String,
    fallback: @Composable () -> Unit
) {
    var activeMessage by remember(slotKey) {
        mutableStateOf(Cypien.inApp().messageForSlot(slotKey))
    }

    DisposableEffect(slotKey) {
        val listener = CypienInAppPresenter.InlinePreviewListener { _, msg ->
            activeMessage = msg
        }
        Cypien.inApp().registerInlinePreviewListener(slotKey, listener)
        onDispose {
            Cypien.inApp().unregisterInlinePreviewListener(slotKey, listener)
        }
    }

    val msg = activeMessage
    if (msg != null) {
        AndroidView(
            modifier = Modifier.fillMaxWidth().height(240.dp),
            factory = { ctx ->
                WebView(ctx).apply {
                    settings.javaScriptEnabled = true
                    setBackgroundColor(android.graphics.Color.TRANSPARENT)
                    loadDataWithBaseURL(null, msg.html, "text/html", "UTF-8", null)
                }
            },
            update = { webView ->
                webView.loadDataWithBaseURL(null, msg.html, "text/html", "UTF-8", null)
            }
        )
    } else {
        fallback()
    }
}
```

---

## 7. Mobile Studio (QR Pair & Snap)

1. Scan the QR code from **Dashboard → Mobile Studio** (or test on Android Emulator with `adb shell am start -W -a android.intent.action.VIEW -d "myshop://cypien-studio?session=<token>"`).
2. The SDK uses hardware-safe `PixelCopy` (API 26+) so Jetpack Compose & Coil hardware bitmaps capture cleanly with zero crashes.
3. Manual snap from code:

```kotlin
Cypien.studio().snapCurrentScreen("HomeScreen")
```

---

## 8. Privacy, Consent & GDPR

```kotlin
Cypien.setTrackingConsent(true)
Cypien.setLocationConsent(false)
Cypien.optOut()
Cypien.deleteUserData()
```
