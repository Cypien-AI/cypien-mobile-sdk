# Android Entegrasyon Rehberi (Kotlin — Compose & XML)

> **English version:** [Android Kotlin Guide (EN)](../en/android-kotlin.md)  
> **Java mı kullanıyorsunuz?** [Android Java Rehberi](android-java.md) sayfasına geçin.

**Minimum gereksinimler:** Android API 21+ (`minSdk 21`), `compileSdk 34+`, Kotlin 1.9+ / 2.x.

---

## 1. Kurulum (Maven Central)

`settings.gradle.kts` içinde `mavenCentral()` tanımlı olduğundan emin olun ve `app/build.gradle.kts` dosyasına ekleyin:

```kotlin
dependencies {
    implementation("ai.cypien:cypien-sdk:2.0.1")
}
```

Groovy `app/build.gradle` için:

```groovy
dependencies {
    implementation 'ai.cypien:cypien-sdk:2.0.1'
}
```

---

## 2. Deep Link Tanımı (`AndroidManifest.xml`)

**Dashboard → Ayarlar → Platformlar → Deep Link Şeması** alanındaki şemayı ana `Activity` üzerine ekleyin:

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTask">

    <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
    </intent-filter>

    <!-- Cypien Mobile Studio QR & QA Deep Link -->
    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="magazam" android:host="cypien-studio" />
        <data android:scheme="magazam" android:host="studio" />
    </intent-filter>
</activity>
```

---

## 3. SDK Başlatma (`Application` + `MainActivity`)

`Application` sınıfınızda tek sefer başlatın:

```kotlin
import android.app.Application
import io.cypien.sdk.core.Cypien
import io.cypien.sdk.core.CypienConfig

class MagazamApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        val config = CypienConfig.Builder(WORKSPACE_ID, "SDK_API_KEY")
            .setDebugMode(BuildConfig.DEBUG)
            .build()
        Cypien.init(this, config)

        // Kullanıcı izni alındıktan sonra çağırın:
        Cypien.setTrackingConsent(true)
    }
}
```

`MainActivity` içinde hem soğuk (cold-start) hem sıcak (warm-start) deep link'leri SDK'ya iletin:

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

## 4. Ekran, Kullanıcı & E-Ticaret Takibi

```kotlin
import io.cypien.sdk.core.Cypien
import io.cypien.sdk.core.CypienItem

// Ekran görüntüleme
Cypien.trackScreen("ProductDetail", "/products/SKU-1042", "Air Runner Pro")

// Giriş yapan kullanıcı
Cypien.setUserId("user_48291")
Cypien.setUserProperties(mapOf("tier" to "gold", "loyalty_points" to 1450))

// E-Ticaret (GA4 uyumlu)
val item = CypienItem(
    itemId = "SKU-1042",
    itemName = "Air Runner Pro",
    price = 2499.90,
    quantity = 1,
    itemCategory = "Ayakkabi",
    itemBrand = "Magazam"
)

Cypien.commerce().trackViewItem(item, "TRY", 2499.90)
Cypien.commerce().trackAddToCart(item, "TRY", 2499.90)
Cypien.commerce().trackBeginCheckout(listOf(item), "TRY", 2499.90)
Cypien.commerce().trackPurchase("ORD-99102", listOf(item), "TRY", 2499.90)
```

---

## 5. Experiment V2 (A/B Test) & Öneriler

```kotlin
import kotlinx.coroutines.launch

lifecycleScope.launch {
    // Experiment V2
    val arm = Cypien.experiments().getArm("checkout_cta_test")
    if (arm != null) {
        Cypien.experiments().trackExposure("checkout_cta_test")
        if (arm.armKey == "variant_a") {
            // Varyant arayüzü
        }
    }

    // JSON Ürün Önerileri
    val reco = Cypien.recommendations().fetch(
        slotKey = "home_carousel",
        category = "Ayakkabi",
        limit = 10
    )
    reco.cards.forEach { card ->
        // Ürün kartını çiz
    }
}
```

---

## 6. Generative UI & Jetpack Compose Inline Slot

Modal katmanlar (`popup`, `bottom_sheet`, `banner`, `toast`) aktif `Activity` üzerinde otomatik açılır.

Sayfa içi (`inline_slot`) yerleşim için `registerInlinePreviewListener` kullanın:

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

1. **Dashboard → Mobile Studio** QR kodunu telefonla okutun (Emülatörde: `adb shell am start -W -a android.intent.action.VIEW -d "magazam://cypien-studio?session=<token>"`).
2. SDK, API 26+ üzerinde donanım uyumlu `PixelCopy` kullanır; Jetpack Compose ve Coil görsellerinde çökme olmadan ekran görüntüsü yakalar.
3. Manuel ekran yakalama:

```kotlin
Cypien.studio().snapCurrentScreen("HomeScreen")
```

---

## 8. Gizlilik, Onay & KVKK / GDPR

```kotlin
Cypien.setTrackingConsent(true)
Cypien.setLocationConsent(false)
Cypien.optOut()
Cypien.deleteUserData()
```
