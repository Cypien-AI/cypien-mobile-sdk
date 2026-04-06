# Cypien Mobile SDK — Müşteri Entegrasyon Gereksinimleri

> Bu doküman müşteri geliştirme ekibine iletilecek teknik gereksinimler listesidir.
> SDK kurulumu yapıldıktan sonra aşağıdaki adımların uygulanması gerekmektedir.

---

## 1. SDK Kurulum

### iOS (Swift Package Manager)
```swift
// Xcode → File → Add Package Dependencies
// URL: https://github.com/cypien/cypien-mobile-sdk
// Version: 1.0.0
```

### Android (Gradle)
```kotlin
// build.gradle
implementation("io.cypien:sdk:1.0.0")
```

### React Native
```bash
npm install @cypien/react-native-sdk
```

---

## 2. Başlatma — App açılışında tek seferlik

**iOS** — `AppDelegate.swift` veya `@main App`:
```swift
import CypienSDK

@main
struct MyApp: App {
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(workspaceId: "WORKSPACE_ID"))
    }
}
```

**Android** — `Application.kt`:
```kotlin
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienConfig

class MyApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        CypienSDK.initialize(this, CypienConfig(workspaceId = "WORKSPACE_ID"))
    }
}
```

**React Native** — `App.tsx`:
```typescript
import { initialize } from '@cypien/react-native-sdk';

initialize({ workspaceId: 'WORKSPACE_ID' });
```

> `WORKSPACE_ID` değeri Cypien tarafından sağlanacaktır.

---

## 3. Ekran Takibi — Zorunlu

Her ekran görüntülendiğinde çağrılmalıdır. Cypien bu veriyle kullanıcı davranışını ve segment'ini hesaplar.

**iOS:**
```swift
.onAppear {
    CypienSDK.shared.trackScreen("/products/\(product.sku)")
}
```

**Android:**
```kotlin
LaunchedEffect(Unit) {
    CypienSDK.trackScreen("/products/${product.sku}")
}
```

**Önerilen ekran path formatları:**
| Ekran | Path |
|-------|------|
| Ana sayfa | `/` |
| Kategori | `/collections/kadin-ayakkabi` |
| Ürün detay | `/products/nike-air-max-001` |
| Sepet | `/cart` |
| Ödeme | `/checkout` |
| Arama | `/search` |
| Hesabım | `/account` |

> Path formatı web sitenizle aynı olursa web ve mobil veriler birleşik raporlanabilir.

---

## 4. Kullanıcı Kimliği — Opsiyonel ama önerilir

Kullanıcı giriş yaptıktan sonra çağrılmalıdır. Aynı kullanıcının web ve mobil verilerini eşleştirir.

**iOS:**
```swift
// Kullanıcı giriş yaptığında
CypienSDK.shared.setUserId("user-12345")

// Kullanıcı çıkış yaptığında
CypienSDK.shared.resetUser()
```

**Android:**
```kotlin
CypienSDK.setUserId("user-12345")
CypienSDK.resetUser()
```

---

## 5. Kişiselleştirilmiş İçerik — Ürün Açıklaması

Ürün detay ekranında Cypien'in kişiselleştirilmiş açıklamasını göstermek için:

**iOS:**
```swift
struct ProductDetailView: View {
    let product: Product
    @State var cypienDescription: String?

    var body: some View {
        VStack {
            // Cypien açıklaması varsa göster, yoksa kendi açıklamanı göster
            Text(cypienDescription ?? product.description)
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/products/\(product.sku)")

            // İçerik hazır olduğunda callback gelir
            CypienSDK.shared.content.onContentReady(tag: "product_description") { result in
                if case .description(let text) = result {
                    DispatchQueue.main.async {
                        self.cypienDescription = text
                    }
                }
            }
            // SKU ile açıklama isteği at
            CypienSDK.shared.content.fetchDescription(
                sku: product.sku,
                tag: "product_description",
                category: product.category
            )
        }
    }
}
```

**Android:**
```kotlin
@Composable
fun ProductDetailScreen(product: Product) {
    var cypienDescription by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(product.sku) {
        CypienSDK.trackScreen("/products/${product.sku}")

        CypienSDK.content.onContentReady("product_description") { result ->
            if (result is CypienContentResult.Description) {
                cypienDescription = result.text
            }
        }
        CypienSDK.content.fetchDescription(product.sku, "product_description", product.category)
    }

    Text(cypienDescription ?: product.description)
}
```

**Gereksinim:**
- `product.sku` — Ürünün SKU kodu (Cypien'e iletilen ürün ID'si ile eşleşmeli)
- `product.category` — Ürün kategorisi (opsiyonel ama önerilir)

---

## 6. Kişiselleştirilmiş İçerik — Dinamik Görsel

Ürün görselini Cypien'in dinamik görseli ile değiştirmek için:

**iOS:**
```swift
CypienSDK.shared.content.onContentReady(tag: "product_main_image") { result in
    if case .image(let url) = result {
        // url ile görseli yükle (Kingfisher, SDWebImage vs.)
        imageView.loadImage(from: url)
    }
}
CypienSDK.shared.content.fetchImage(tag: "product_main_image")
```

**Android:**
```kotlin
CypienSDK.content.onContentReady("product_main_image") { result ->
    if (result is CypienContentResult.Image) {
        // result.url ile görseli yükle (Coil, Glide vs.)
        loadImage(result.url)
    }
}
CypienSDK.content.fetchImage("product_main_image")
```

---

## 7. Dinamik İçerik Aksiyonları — Opsiyonel

Dashboard'dan tanımlanan kurallar tetiklendiğinde SDK show/hide/replace aksiyonları üretir. Bu aksiyonları dinleyip native view'larınıza uygulayabilirsiniz.

**iOS:**
```swift
CypienSDK.shared.dynamicContent.onAction { action in
    switch action {
    case .show(let tag, let content):
        // tag ile eşleşen view'u göster
        if tag == "promo_banner" {
            promoBanner.isHidden = false
            promoBanner.text = content?.text
        }
    case .hide(let tag):
        if tag == "promo_banner" {
            promoBanner.isHidden = true
        }
    case .replace(let tag, let content):
        if tag == "hero_image", let url = content?.url {
            heroImageView.loadImage(from: url)
        }
    }
}
```

**Android:**
```kotlin
CypienSDK.dynamicContent.onAction { action ->
    when (action) {
        is CypienDynamicAction.Show -> { /* view'u göster */ }
        is CypienDynamicAction.Hide -> { /* view'u gizle */ }
        is CypienDynamicAction.Replace -> { /* view'u güncelle */ }
    }
}
```

---

## 8. Tetikleyiciler — Popup / Banner / BottomSheet

Dashboard'dan koşul tanımlanmışsa (örn: 10 saniye inactivity, ürün sayfasında scroll) SDK tetikleyicileri ateşler.

**iOS:**
```swift
CypienSDK.shared.triggers.onTrigger { trigger in
    switch trigger.type {
    case "popup":
        showPopup(title: trigger.content.title,
                  body: trigger.content.body,
                  ctaText: trigger.content.ctaText,
                  ctaLink: trigger.content.ctaLink)
    case "banner":
        showBanner(trigger.content)
    case "bottomSheet":
        showBottomSheet(trigger.content)
    default:
        break
    }
}
```

**Android:**
```kotlin
CypienSDK.triggers.onTrigger { trigger ->
    when (trigger.type) {
        "popup" -> showPopup(trigger.content)
        "banner" -> showBanner(trigger.content)
        "bottomSheet" -> showBottomSheet(trigger.content)
    }
}
```

---

## 9. Deep Link — UTM Override

Kullanıcı deep link ile geldiğinde (push notification, kampanya linki) çağrılmalıdır. Cypien bu parametreye göre kullanıcıya özel içerik sunar.

**iOS:**
```swift
// SceneDelegate veya onOpenURL
func scene(_ scene: UIScene, openURLContexts: Set<UIOpenURLContext>) {
    if let url = openURLContexts.first?.url {
        CypienSDK.shared.handleDeepLink(url)
    }
}
```

**Android:**
```kotlin
// Activity onCreate veya intent handling
intent?.data?.let { uri ->
    CypienSDK.handleDeepLink(uri)
}
```

---

## 10. E-Ticaret Eventleri — Opsiyonel

Dönüşüm takibi için standart e-ticaret eventleri:

**iOS:**
```swift
// Ürün görüntüleme
CypienSDK.shared.commerce.viewItem(item: CypienItem(itemId: product.sku, itemName: product.name))

// Sepete ekleme
CypienSDK.shared.commerce.addToCart(item: item, currency: "TRY", value: product.price)

// Satın alma
CypienSDK.shared.commerce.purchase(
    transactionId: order.id,
    items: cartItems,
    currency: "TRY",
    value: order.total
)
```

---

## 11. GDPR — Zorunlu (AB pazarı için)

**iOS:**
```swift
CypienSDK.shared.optOut()       // Takibi durdur
CypienSDK.shared.optIn()        // Takibi başlat
CypienSDK.shared.deleteUserData() // Tüm veriyi sil (GDPR Madde 17)
```

**Android:**
```kotlin
CypienSDK.optOut()
CypienSDK.optIn()
CypienSDK.deleteUserData()
```

---

## Özet — Minimum Entegrasyon

Aşağıdaki 3 adım zorunludur, geri kalanlar opsiyoneldir:

| Adım | Nerede | Ne |
|------|--------|-----|
| 1 | App başlangıcı | `initialize(workspaceId)` |
| 2 | Her ekran | `trackScreen("/path")` |
| 3 | Kullanıcı girişi | `setUserId("id")` |

Bu 3 adım sonrası Cypien dashboard'da mobil veriler görünmeye başlar.
