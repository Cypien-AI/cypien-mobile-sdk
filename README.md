# Cypien Mobile SDK

[![iOS](https://img.shields.io/badge/iOS-13.0%2B-blue?logo=apple)](https://developer.apple.com)
[![Android](https://img.shields.io/badge/Android-API%2021%2B-green?logo=android)](https://developer.android.com)
[![React Native](https://img.shields.io/badge/React%20Native-0.70%2B-61DAFB?logo=react)](https://reactnative.dev)
[![Version](https://img.shields.io/badge/version-1.0.0-orange)](https://github.com/Cypien-AI/cypien-mobile-sdk/releases)
[![License](https://img.shields.io/badge/license-MIT-lightgrey)](LICENSE)

Kullanıcı davranışını analiz ederek ilgi segmentleri oluşturan ve her kullanıcıya özel ürün açıklaması, görsel ve içerik sunan mobil SDK.

**Nasıl çalışır:** Ekran gezinmesi, ürün inceleme ve satın alma davranışları otomatik toplanır. Backend bu verileri işleyerek kullanıcıya bir ilgi segmenti atar (ör. `sport`, `electronics`). Ürün detay sayfalarında bu ilgiye göre filtrelenmiş açıklama ve görsel döner — web'deki kişiselleştirme deneyimi mobil uygulamaya taşınmış olur.

---

## İçindekiler

- [Örnek Uygulama](#örnek-uygulama)
- [Gereksinimler](#gereksinimler)
- [Kurulum](#kurulum)
- [İlk Kurulum](#ilk-kurulum)
- [Sayfa Bazlı Entegrasyon](#sayfa-bazlı-entegrasyon)
  - [Ana Sayfa](#ana-sayfa)
  - [Kategori / Ürün Listesi](#kategori--ürün-listesi)
  - [Ürün Detay](#ürün-detay-sayfası)
  - [Sepet](#sepet)
  - [Ödeme](#ödeme)
  - [Satın Alma](#satın-alma)
  - [Arama](#arama)
- [Kullanıcı Yönetimi](#kullanıcı-yönetimi)
- [Kişiselleştirme](#kişiselleştirme)
- [Trigger ve Dinamik İçerik](#trigger-ve-dinamik-içerik)
- [Debug ve Test](#debug-ve-test)
- [Gizlilik / GDPR](#gizlilik--gdpr)
- [Nasıl Çalışır](#nasıl-çalışır)
- [Yapılandırma](#yapılandırma)
- [API Referansı](#api-referansı)

---

## Örnek Uygulama

SDK'nın tüm özelliklerini çalışır halde görmek için örnek uygulamayı inceleyebilirsiniz:

**[Cypien SDK Test App](https://github.com/Cypien-AI/sdk-test-app)** — iOS ve Android için tam entegrasyon örneği. Ana sayfa, ürün detay, kategori, sepet ve ödeme sayfalarının hepsinde SDK kullanımını içerir.

---

## Ön Koşul — Analitik Hesabı Bağlantısı

Kişiselleştirme boyutlarının (ilgi segmenti, içerik etkileşimleri, dönüşüm skorları) GA4 hesabınızda görünebilmesi için **SDK kurulumundan önce Cypien Dashboard'dan analitik hesabınıza bağlantı yapmanız** gerekir.

1. [Cypien Dashboard](https://dashboard.cypien.ai)'a giriş yapın
2. **Settings → Analytics → Connect GA4** adımına gidin
3. Google ile oturum açın — açılır pencerede GA4 property'nize **en az Editor yetkisi** olan Google hesabını seçin
4. Yetkilendirme sonrasında bağlanmak istediğiniz GA4 property'yi seçin

> Bu adım olmadan SDK olayları toplanmaya ve backend'e iletilmeye devam eder. Ancak GA4'te Cypien'a ait özel boyutlar (ilgi segmenti, kişiselleştirme skoru vb.) görünmez ve analytics raporlaması eksik kalır.

---

## Gereksinimler

| Platform | Minimum |
|----------|---------|
| iOS | 13.0+, Swift 5.9+, Xcode 15+ |
| Android | API 21+ (Android 5.0), Kotlin 1.9+ |
| React Native | 0.70+ |

---

## Kurulum

### iOS — Swift Package Manager

Xcode'da **File → Add Package Dependencies** menüsünü açın ve şu URL'yi girin:

```
https://github.com/Cypien-AI/cypien-mobile-sdk.git
```

Veya `Package.swift` dosyanıza ekleyin:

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

> **Firebase (Opsiyonel):** Uygulamanızda zaten `FirebaseAnalytics` varsa, Cypien olayları otomatik olarak GA4'e iletilir. Ekstra yapılandırma gerekmez.

---

### Android — Gradle

> **Not:** Android paketi yakında GitHub Packages üzerinden yayınlanacaktır (`https://maven.pkg.github.com/Cypien-AI/cypien-mobile-sdk`). Paket yayına girdiğinde bu bölüm güncellenecektir. Şu an için erken erişim almak üzere [iletişime geçin](#lisans).

Paket yayına girdikten sonra `settings.gradle` dosyanıza ekleyin:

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

`app/build.gradle` dosyanıza:

```gradle
dependencies {
    implementation 'io.cypien:sdk-android:1.0.0'
}
```

> **Firebase (Opsiyonel):** `google-services.json` dosyanız projede varsa, Cypien olayları otomatik olarak GA4'e iletilir.

---

### React Native — npm / yarn

> **Not:** `@cypien/react-native-sdk` paketi yakında npm üzerinden yayınlanacaktır. Şu an için erken erişim almak üzere [iletişime geçin](#lisans).

Paket yayına girdikten sonra:

```bash
npm install @cypien/react-native-sdk
# veya
yarn add @cypien/react-native-sdk
```

iOS için:

```bash
cd ios && pod install
```

---

## İlk Kurulum

SDK, uygulama ilk açıldığında **bir kez** başlatılır.

### iOS

**SwiftUI (`@main` App):**

```swift
import CypienSDK

@main
struct MyApp: App {
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID"
        ))
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .cypienTriggers()          // Popup/banner otomatik gösterimi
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

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "YOUR_WORKSPACE_ID"
        ))
        return true
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        CypienSDK.shared.applicationDidBecomeActive()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        CypienSDK.shared.applicationDidEnterBackground()
    }
}
```

---

### Android

`Application` sınıfı oluşturun (yoksa):

```kotlin
import android.app.Application
import io.cypien.sdk.CypienSDK
import io.cypien.sdk.CypienConfig

class MyApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        CypienSDK.initialize(
            application = this,
            config = CypienConfig(workspaceId = "YOUR_WORKSPACE_ID")
        )
    }
}
```

`AndroidManifest.xml` dosyanızda tanımlayın:

```xml
<application
    android:name=".MyApplication"
    ...>
```

---

### React Native

`index.js` veya `App.tsx` dosyanızın en üstüne ekleyin:

```ts
import { initialize } from '@cypien/react-native-sdk'

initialize({ workspaceId: 'YOUR_WORKSPACE_ID' })
```

---

## Sayfa Bazlı Entegrasyon

Her sayfada yapılması gerekenler özeti:

| Sayfa | Zorunlu | Kişiselleştirme |
|-------|---------|-----------------|
| **Her Sayfa** | `trackScreen(path, title)` | — |
| **Ana Sayfa** | `trackScreen("/")` | `fetchImage(tag:)` — dinamik banner |
| **Kategori / Liste** | `trackScreen("/collections/slug")`, `viewItemList()` | — |
| **Ürün Detay** | `trackScreen("/products/sku")`, `viewItem()` | `fetchDescription()`, `fetchProductImage()` |
| **Sepet** | `trackScreen("/cart")`, `viewCart()` | — |
| **Ödeme** | `trackScreen("/checkout")`, `beginCheckout()` | — |
| **Satın Alma** | `purchase()` | — |
| **Arama** | `trackScreen("/search")`, `trackSearch(query)` | — |

---

### Ana Sayfa

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
struct HomeView: View {
    @State private var bannerUrl: URL?

    var body: some View {
        ScrollView {
            // Kişiselleştirilmiş kampanya banner'ı
            if let url = bannerUrl {
                AsyncImage(url: url)
                    .frame(maxWidth: .infinity, height: 200)
                    .clipped()
            }

            // Ürün listesi...
        }
        .onAppear {
            CypienSDK.shared.trackScreen("/", title: "Ana Sayfa")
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
        CypienSDK.trackScreen("/", "Ana Sayfa")
        CypienSDK.dynamicContent.evaluate("/")
        CypienSDK.triggers.evaluate("/")
    }

    Column {
        // Kişiselleştirilmiş kampanya banner'ı
        CypienImageSlot(tag = "home_banner")

        // Ürün listesi...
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
        trackScreen('/', 'Ana Sayfa')
        content.fetchImage({ tag: 'home_banner' }, (result) => {
            if (result.type === 'image') setBannerUrl(result.url)
        })
    }, []))

    return (
        <ScrollView>
            {bannerUrl && (
                <Image source={{ uri: bannerUrl }} style={{ height: 200 }} resizeMode="cover" />
            )}
            {/* Ürün listesi */}
        </ScrollView>
    )
}
```

</details>

---

### Kategori / Ürün Listesi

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

    LazyVerticalGrid(columns = GridCells.Fixed(2)) {
        items(products) { ProductCard(product = it) }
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

### Ürün Detay Sayfası

En kritik entegrasyon noktası. Hem analytics olayları hem kişiselleştirilmiş içerik buradan çekilir.

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
struct ProductDetailView: View {
    let product: Product
    @State private var personalizedDesc: String?
    @State private var personalizedImageUrl: URL?

    var body: some View {
        ScrollView {
            // Görsel: kişiselleştirilmişse Cypien görseli, yoksa varsayılan
            AsyncImage(url: personalizedImageUrl ?? URL(string: product.imageUrl))
                .frame(maxWidth: .infinity, height: 380)
                .clipped()

            VStack(alignment: .leading, spacing: 12) {
                Text(product.name).font(.title2.bold())
                Text("₺\(product.price, specifier: "%.2f")").font(.title3)

                // Açıklama: kişiselleştirilmişse Cypien açıklaması, yoksa varsayılan
                Text(personalizedDesc ?? product.description)
                    .font(.body)
                    .foregroundColor(.secondary)

                Button("Sepete Ekle") {
                    CypienSDK.shared.commerce.addToCart(
                        item: product.toCypienItem(),
                        currency: "TRY",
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
                currency: "TRY",
                value: product.price
            )
        }
        // Kişiselleştirilmiş açıklama
        .cypienDescription(sku: product.sku, category: product.category) { text in
            personalizedDesc = text
        }
        // Kişiselleştirilmiş ürün görseli
        .cypienProductImage(sku: product.sku, category: product.category) { url in
            personalizedImageUrl = url
        }
    }
}

// MARK: — Yardımcı extension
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
        CypienSDK.commerce.viewItem(product.toCypienItem(), "TRY", product.price)

        // Kişiselleştirilmiş açıklama
        CypienSDK.content.fetchDescription(
            sku = product.sku,
            tag = "product_description",
            category = product.category
        )
        CypienSDK.content.onContentReady("product_description") { result ->
            if (result is CypienContentResult.Description) {
                personalizedDesc = result.text
            }
        }

        // Kişiselleştirilmiş görsel
        CypienSDK.content.fetchProductImage(
            sku = product.sku,
            tag = "product_image",
            category = product.category
        )
        CypienSDK.content.onContentReady("product_image") { result ->
            if (result is CypienContentResult.Image) {
                personalizedImageUrl = result.url.toString()
            }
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
            Text(text = product.name, style = MaterialTheme.typography.headlineSmall)
            Text(text = "₺${product.price}", style = MaterialTheme.typography.titleMedium)
            Spacer(modifier = Modifier.height(8.dp))
            Text(text = personalizedDesc ?: product.description)
            Spacer(modifier = Modifier.height(16.dp))

            Button(
                onClick = {
                    CypienSDK.commerce.addToCart(product.toCypienItem(), "TRY", product.price)
                },
                modifier = Modifier.fillMaxWidth()
            ) {
                Text("Sepete Ekle")
            }
        }
    }
}

// Yardımcı extension
fun Product.toCypienItem(quantity: Int = 1) = CypienItem(
    itemId = sku,
    itemName = name,
    itemCategory = category,
    itemBrand = brand,
    price = price,
    quantity = quantity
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
        const screenPath = `/products/${product.sku}`
        trackScreen(screenPath, product.name)
        commerce.viewItem({ item: toCypienItem(product), currency: 'TRY', value: product.price })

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
                <Text style={styles.title}>{product.name}</Text>
                <Text style={styles.price}>₺{product.price.toFixed(2)}</Text>
                <Text>{personalizedDesc ?? product.description}</Text>
                <Button
                    title="Sepete Ekle"
                    onPress={() =>
                        commerce.addToCart({
                            item: toCypienItem(product),
                            currency: 'TRY',
                            value: product.price,
                        })
                    }
                />
            </View>
        </ScrollView>
    )
}

function toCypienItem(product: Product, quantity = 1) {
    return {
        itemId: product.sku,
        itemName: product.name,
        itemCategory: product.category,
        itemBrand: product.brand,
        price: product.price,
        quantity,
    }
}
```

</details>

---

### Sepet

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
.onAppear {
    CypienSDK.shared.trackScreen("/cart", title: "Sepet")
    CypienSDK.shared.commerce.viewCart(
        items: cartItems.map { $0.toCypienItem(quantity: $0.quantity) },
        currency: "TRY",
        value: cartTotal
    )
}
```

</details>

<details>
<summary><strong>Android</strong></summary>

```kotlin
LaunchedEffect(Unit) {
    CypienSDK.trackScreen("/cart", "Sepet")
    CypienSDK.commerce.viewCart(
        items = cartItems.map { it.toCypienItem(it.quantity) },
        currency = "TRY",
        value = cartTotal
    )
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```ts
useFocusEffect(useCallback(() => {
    trackScreen('/cart', 'Sepet')
    commerce.viewCart({
        items: cartItems.map((item) => toCypienItem(item.product, item.quantity)),
        currency: 'TRY',
        value: cartTotal,
    })
}, [cartItems]))
```

</details>

---

### Ödeme

<details>
<summary><strong>iOS (SwiftUI)</strong></summary>

```swift
.onAppear {
    CypienSDK.shared.trackScreen("/checkout", title: "Ödeme")
    CypienSDK.shared.commerce.beginCheckout(
        items: cartItems.map { $0.toCypienItem() },
        currency: "TRY",
        value: cartTotal
    )
}
```

</details>

<details>
<summary><strong>Android</strong></summary>

```kotlin
LaunchedEffect(Unit) {
    CypienSDK.trackScreen("/checkout", "Ödeme")
    CypienSDK.commerce.beginCheckout(
        items = cartItems.map { it.toCypienItem() },
        currency = "TRY",
        value = cartTotal
    )
}
```

</details>

<details>
<summary><strong>React Native</strong></summary>

```ts
useFocusEffect(useCallback(() => {
    trackScreen('/checkout', 'Ödeme')
    commerce.beginCheckout({
        items: cartItems.map(toCypienItem),
        currency: 'TRY',
        value: cartTotal,
    })
}, []))
```

</details>

---

### Satın Alma

Sipariş onay sayfasında veya ödeme başarılı callback'inde çağrılır.

```swift
// iOS
CypienSDK.shared.commerce.purchase(
    transactionId: order.id,
    items: order.items.map { $0.toCypienItem(quantity: $0.quantity) },
    currency: "TRY",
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
    currency = "TRY",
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
    currency: 'TRY',
    value: order.total,
    tax: order.tax,
    shipping: order.shippingCost,
})
```

---

### Arama

```swift
// iOS
CypienSDK.shared.trackScreen("/search", title: "Arama")
CypienSDK.shared.trackSearch(query)
```

```kotlin
// Android
CypienSDK.trackScreen("/search", "Arama")
CypienSDK.trackSearch(query)
```

```ts
// React Native
trackScreen('/search', 'Arama')
trackSearch(query)
```

---

## Kullanıcı Yönetimi

Kullanıcı girişi ve çıkışında SDK'yı bilgilendirin. Bu, anonim ile kayıtlı kullanıcı verilerini doğru şekilde birleştirir.

```swift
// iOS — Giriş sonrası
CypienSDK.shared.setUserId("user-123")
CypienSDK.shared.setUserProperties([
    "plan": "premium",
    "city": "Istanbul"
])

// Çıkış sonrası
CypienSDK.shared.resetUser()
```

```kotlin
// Android — Giriş sonrası
CypienSDK.setUserId("user-123")
CypienSDK.setUserProperties(mapOf("plan" to "premium", "city" to "Istanbul"))

// Çıkış sonrası
CypienSDK.resetUser()
```

```ts
// React Native — Giriş sonrası
setUserId('user-123')
setUserProperties({ plan: 'premium', city: 'Istanbul' })

// Çıkış sonrası
resetUser()
```

---

## Kişiselleştirme

SDK, kullanıcıyı otomatik olarak bir ilgi segmentine atar. Ürün detay sayfalarında `fetchDescription` ve `fetchProductImage` çağrıldığında bu ilgiye göre filtrelenmiş içerik döner.

### İlgi Callback'i

```swift
// iOS — İlgi değişimini dinle (uygulama genelinde, bir kez kaydet)
CypienSDK.shared.onInterestUpdated { interest in
    // interest: "sport", "electronics", "home" gibi değerler
    print("Kullanıcı ilgisi: \(interest ?? "belirsiz")")
}

// Anlık ilgi
let currentInterest = CypienSDK.shared.currentInterest
```

```kotlin
// Android
CypienSDK.onInterestUpdated { interest ->
    Log.d("Cypien", "İlgi: $interest")
}
```

### İçerik Sonuç Tipleri

```swift
// CypienContentResult
switch result {
case .description(let text):
    // Metin içerik
case .image(let url, let link):
    // url: görsel URL, link: tıklandığında gidilecek URL (opsiyonel)
case .empty:
    // Bu kullanıcı için içerik tanımlanmamış — varsayılan içeriği gösterin
case .error(let error):
    // Ağ hatası — varsayılan içeriği gösterin
}
```

---

## Trigger ve Dinamik İçerik

### Triggerlar (Popup / Banner / Toast / Bottom Sheet)

Tetikleyiciler kullanıcı davranışına ve kurallara göre otomatik olarak devreye girer.

**iOS:** `ContentView`'a `.cypienTriggers()` modifier'ı eklemeniz yeterlidir — popup ve banner'lar otomatik gösterilir.

```kotlin
// Android — Callback kayıt + değerlendirme
CypienSDK.triggers.onTrigger { event ->
    when (event.type) {
        "popup"       -> showPopupDialog(event.content)
        "banner"      -> showTopBanner(event.content)
        "toast"       -> showToast(event.content.body)
        "bottomSheet" -> showBottomSheet(event.content)
    }
}

// Her sayfada tetikleyicileri değerlendir
CypienSDK.triggers.evaluate(forScreen = "/products/sku-123")
```

### Dinamik İçerik (Göster / Gizle / Değiştir)

```swift
// iOS — Uygulama genelinde bir kez kaydet
CypienSDK.shared.dynamicContent.onAction { action in
    DispatchQueue.main.async {
        switch action {
        case .show(let tag, let content):
            // tag'a göre UI elementini göster
        case .hide(let tag):
            // tag'a göre UI elementini gizle
        case .replace(let tag, let content):
            // tag'a göre içeriği güncelle
        }
    }
}

// Her sayfada dinamik içerikleri değerlendir
CypienSDK.shared.dynamicContent.evaluate(forScreen: "/")
```

---

## Debug ve Test

```swift
// iOS — Geliştirme sırasında
CypienSDK.shared.initialize(config: CypienConfig(
    workspaceId: "YOUR_WORKSPACE_ID",
    debugMode: true,       // Konsol loglarını etkinleştir
    emitInterval: 5.0      // Test için hızlı batch (5 saniye)
))

// Test için ilgi segmentini zorla
CypienSDK.shared.debug.setInterestOverride(interest: "sport", durationDays: 1)

// Event buffer'ı hemen gönder
CypienSDK.shared.debug.forceEmit()

// Backend'den güncel ilgiyi çek
let interest = await CypienSDK.shared.debug.fetchInterest()

// Mevcut segmenti görüntüle
let segment = CypienSDK.shared.debug.currentSegment
// QUICK_SCANNER | SIMPLE_VISITOR | DETAIL_ORIENTED
```

```kotlin
// Android
CypienSDK.debug.setInterestOverride("sport", durationDays = 1)
CypienSDK.debug.forceEmit()
```

> **Üretim ortamında** `debugMode: false` ve `emitInterval: 15.0` (varsayılan) kullanın.

---

## Gizlilik / GDPR

```swift
// iOS
CypienSDK.shared.optOut()          // İzlemeyi durdur (oturum boyunca kalıcı)
CypienSDK.shared.optIn()           // İzlemeyi yeniden başlat
CypienSDK.shared.deleteUserData()  // Tüm kullanıcı verisini sil (GDPR Madde 17)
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

## Nasıl Çalışır

```
1. SDK Init
   └─ Workspace ayarları çekilir: trigger kuralları, içerik slotları, ilgi hiyerarşisi

2. Kullanıcı Davranışı Toplanır
   └─ trackScreen(), commerce.viewItem(), addToCart(), trackSearch() ...
      Olaylar bellekte biriktilir (event buffer)

3. Event Batch Gönderimi (her 15 sn)
   └─ Cypien backend'ine POST /v1/events
   └─ Firebase GA4'e iletim (opsiyonel, varsa)

4. İlgi Belirlenir (backend)
   └─ Kullanıcının gezinme örüntüsü analiz edilir
   └─ İlgi segmenti atanır: "sport", "electronics", vb.

5. Kişiselleştirme İsteği
   └─ Ürün detay sayfası açıldığında fetchDescription() / fetchProductImage()
   └─ Backend kullanıcının ilgisine göre filtrelenmiş içerik döner

6. İçerik Gösterilir
   └─ Ürün açıklaması ve/veya görseli kişiselleştirilmiş versiyonla değiştirilir
```

---

## Yapılandırma

```swift
// iOS — Tüm seçenekler
CypienConfig(
    workspaceId: "YOUR_WORKSPACE_ID",   // Zorunlu
    apiKey: "",                          // Opsiyonel (gelecekte kullanım için)
    environment: .production,            // .production | .staging | .custom(url:)
    debugMode: false,                    // Konsol logları
    emitInterval: 15.0,                  // Event batch aralığı (saniye)
    emitMode: .dual                      // .dual | .ga4Only | .backendOnly
)
```

| Parametre | Varsayılan | Açıklama |
|-----------|-----------|---------|
| `workspaceId` | — | **Zorunlu.** Cypien dashboard'dan alınan ID |
| `debugMode` | `false` | Konsol loglarını etkinleştirir |
| `emitInterval` | `15.0` | Saniye cinsinden batch gönderim aralığı |
| `emitMode` | `.dual` | `dual`: GA4 + backend, `ga4Only`, `backendOnly` |
| `environment` | `.production` | Hangi ortama bağlanılacağı |

---

## API Referansı

### Çekirdek

| Metot | Açıklama |
|-------|---------|
| `initialize(config:)` | SDK'yı başlat |
| `trackScreen(_ path:title:params:)` | Ekran görüntülemesini kaydet |
| `trackSearch(_ query:params:)` | Arama sorgusunu kaydet |
| `track(event:parameters:)` | Özel GA4 standardı olay gönder |
| `setUserId(_)` | Kullanıcıyı tanımla |
| `resetUser()` | Kullanıcı kimliğini temizle (çıkış) |
| `setUserProperties(_)` | Kalıcı kullanıcı özellikleri tanımla |
| `handleDeepLink(_)` | Deep link işle, UTM parametrelerini yakala |
| `optOut()` | İzlemeyi durdur |
| `optIn()` | İzlemeyi yeniden başlat |
| `deleteUserData()` | Tüm kullanıcı verisini sil |

### E-Ticaret (`commerce`)

| Metot | GA4 Olayı |
|-------|----------|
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

### İçerik (`content`)

| Metot | Açıklama |
|-------|---------|
| `fetchDescription(sku:tag:category:lang:)` | Kişiselleştirilmiş ürün açıklaması |
| `fetchProductImage(sku:tag:category:lang:)` | Kişiselleştirilmiş ürün görseli |
| `fetchImage(tag:lang:)` | Dinamik kampanya / banner görseli |
| `onContentReady(tag:callback:)` | İçerik hazır olduğunda callback |

### iOS SwiftUI Modifier'ları

| Modifier | Açıklama |
|----------|---------|
| `.cypienDescription(sku:category:) { text in }` | Ürün açıklaması callback |
| `.cypienProductImage(sku:category:) { url in }` | Ürün görseli callback |
| `.cypienImage(tag:) { url, link in }` | Dinamik görsel callback |
| `.cypienTriggers()` | Popup/banner otomatik gösterimi |

### CypienItem

```swift
CypienItem(
    itemId: "SKU-001",          // Zorunlu: ürün kodu
    itemName: "Ürün Adı",
    itemCategory: "Kategori",
    itemBrand: "Marka",
    price: 299.90,
    quantity: 1,
    currency: "TRY",
    discount: 50.0,
    index: 0,                   // Listedeki sıra
    itemListName: "Öne Çıkanlar"
)
```

### Gizlilik

| Metot | Açıklama |
|-------|---------|
| `optOut()` | İzlemeyi durdur |
| `optIn()` | İzlemeyi yeniden başlat |
| `deleteUserData()` | Tüm kullanıcı verisini sil |

---

## Proje Yapısı

```
cypien-mobile-sdk/
├── ios/Sources/CypienSDK/
│   ├── Core/           # CypienSDK, CypienConfig, modeller
│   ├── Content/        # İçerik yönetimi (açıklama, görsel)
│   ├── Managers/       # Session, ilgi, deep link, ekran yönetimi
│   ├── Emitters/       # Event emission, GA4 köprüsü
│   ├── Processors/     # Segment/pattern hesaplama
│   ├── Trackers/       # Dokunma, kaydırma, form takibi
│   └── SwiftUI/        # View modifier'ları
├── android/            # Android SDK (Kotlin)
├── react-native/       # React Native wrapper (TypeScript)
└── flutter/            # Flutter wrapper
```

---

## Lisans

MIT © Cypien AI
