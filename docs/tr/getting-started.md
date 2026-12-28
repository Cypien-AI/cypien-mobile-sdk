# Başlangıç Rehberi — Cypien Mobil Uygulama Entegrasyonu

> **English version:** [Getting Started Guide (EN)](../en/getting-started.md)

Bu rehber, herhangi bir mobil uygulamayı (**iOS**, **Android**, **React Native**, **Flutter** veya **WebView / Hibrit**) Cypien Dashboard kurulumundan canlıya çıkışa kadar adım adım nasıl entegre edeceğinizi anlatır.

---

## 1. Yeni Workspace (WS) Açılması Gerekiyor mu?

Ürün yapınıza göre doğru kurulum modeli:

| Senaryo | Yeni Workspace Gerekir mi? | Neden ve Ne Kazanırsınız? |
|---|---|---|
| **Web + Mobil Uygulama (Aynı Marka / Mağaza)** | **Hayır — mevcut Web Workspace'inizi kullanın** | Mevcut workspace'te **Ayarlar → Platformlar** ekranından iOS / Android / RN / Flutter / WebView platformu ekleyin. Ürün kataloğu, segmentler, kampanyalar ve A/B testleri ortak kullanılır; **Metrikler / Huniler** ekranlarında **Platform Filtresi** (`Tümü`, `Web`, `iOS`, `Android`, `WebView`) otomatik açılır. |
| **Sadece Mobil Uygulama** (web sitesi yok — örn. Loyalty / Sadakat Uygulaması) | **Evet — yeni bir Workspace açın** | Dashboard'da yeni bir workspace oluşturup **Ayarlar → Platformlar** ekranından mobil platformları ekleyin. |
| **Ayrı Marka / White-Label Uygulama** | **Evet — ayrı Workspace açın** | Katalog, kullanıcı kimlikleri, segmentler ve GenUI marka tasarımı (`DESIGN.md`) marka bazında izole kalır. |

---

## 2. Dashboard Kurulumu (5 Dakika)

1. Cypien Dashboard'da workspace'inizi açın: `https://dashboard.cypien.ai/workspace/<WORKSPACE_ID>/settings/platforms`.
2. **Platform Ekle** butonuna tıklayıp uygulama tipinizi seçin:
   - `iOS` (Native Swift — SwiftUI / UIKit)
   - `Android` (Native Kotlin veya Java)
   - `React Native` (her mağaza uygulaması için ayrı `iOS` ve `Android` platformu ekleyin)
   - `Flutter` (`iOS` ve `Android` platformlarını ekleyin)
   - `WebView Mobil Uygulama` (web sitenizi WebView içinde açan hibrit uygulama)
3. Bilgileri doldurun:
   - **App / Bundle ID** (örn. `com.ornek.magaza` — App Store Lookup ve Mobile Studio için kullanılır)
   - **Deep Link Şeması** (örn. `magazam` — Zero-Upload Mobile Studio QR eşleştirmesini `magazam://cypien-studio?session=<token>` üzerinden çalıştırır)
4. Kaydedin ve şu iki değeri kopyalayın:
   - **Workspace ID** (sayısal, örn. `80`)
   - **SDK API Key** (`cyp_sdk_...` — yalnızca bu workspace ve platforma yetkilidir; asla admin anahtarlarını mobil uygulamaya gömmeyin)

---

## 3. Platformunuza Göre Rehberi Seçin

| Kurulum Tipi | Rehber (TR) | Guide (EN) | Paket / Kayıt |
|---|---|---|---|
| **Native iOS (SwiftUI & UIKit)** | [iOS Rehberi](ios.md) | [iOS Guide](../en/ios.md) | SwiftPM (`v2.0.2`) / CocoaPods |
| **Native Android (Kotlin)** | [Android Kotlin Rehberi](android-kotlin.md) | [Android Kotlin Guide](../en/android-kotlin.md) | Maven Central `ai.cypien:cypien-sdk:2.0.1` |
| **Native Android (Java)** | [Android Java Rehberi](android-java.md) | [Android Java Guide](../en/android-java.md) | Maven Central `ai.cypien:cypien-sdk:2.0.1` |
| **React Native** | [React Native Rehberi](react-native.md) | [React Native Guide](../en/react-native.md) | npm `@cypienai/react-native-sdk` (`2.0.0`) |
| **Flutter** | [Flutter Rehberi](flutter.md) | [Flutter Guide](../en/flutter.md) | pub.dev `cypien_sdk: ^2.0.1` |
| **WebView / Hibrit Uygulama** | [WebView Hibrit Rehberi](webview-hybrid.md) | [WebView Hybrid Guide](../en/webview-hybrid.md) | `attachWebView` Köprüsü |
| **Modüller, Studio & Uzaktan Kontrol** | [Modüller & Studio Rehberi](modules-studio-remote-control.md) | [Modules & Studio Guide](../en/modules-studio-remote-control.md) | Tüm Platformlar |

---

## 4. Canlı (Production) Adresler

SDK varsayılan olarak Cypien production adresine otomatik bağlanır; canlı ortamda özel URL tanımlamanız gerekmez:

- **Production SDK Gateway:** `https://client-watch.cypien.ai`
- **Dashboard:** `https://dashboard.cypien.ai`

*(Yalnızca Cypien teknik ekibi QA/test için ayrı bir preprod/staging adresi verdiyse `baseURL` değerini değiştirin.)*

---

## 5. Canlıya Çıkış (Go-Live) Kontrol Listesi

App Store / Google Play yayını öncesinde şu 6 maddeyi doğrulayın:

- [ ] **Başlatma & Onay (Consent):** `initialize(...)` uygulama açılışında tek sefer çalışıyor; KVKK / GDPR / ATT izni verildikten sonra `setTrackingConsent(true)` çağrılıyor (izin verilene kadar telemetri kapalıdır / fail-closed).
- [ ] **Ekran & E-Ticaret Olayları:** Sayfa geçişlerinde `trackScreen(...)` gidiyor; `view_item`, `add_to_cart`, `begin_checkout` ve `purchase` olayları doğru `itemId`/`sku`, `currency` ve `value` ile iletiliyor.
- [ ] **Deep Link / QR Studio Eşleştirme:** URL şeması (`<scheme>://cypien-studio?session=<token>`) `Info.plist` / `AndroidManifest.xml` içinde tanımlı ve `handleDeepLink(...)` metoduna aktarılıyor.
- [ ] **Mobile Studio Canlı Testi:** **Dashboard → Mobile Studio** ekranından QR kodu telefonla okutun — rozet **Bağlandı** olur, ilk ekran otomatik **Screen Atlas**'a düşer ve test Popup / BottomSheet / Inline Slot telefonda canlı görünür.
- [ ] **Marka Tasarımı (`DESIGN.md`):** **Mobile Studio → Brand Design** altında 3–5 uygulama ekran görüntüsü yükleyin (veya App Store'dan çekin) ve Vision `DESIGN.md` durumunun `READY` olduğunu doğrulayın.
- [ ] **Uzaktan Kontrol & Kill-Switch:** **Ayarlar → Platformlar → Remote Control** ekranının sorunsuz açıldığını ve yeni App Store güncellemesi gerekmeden modül açma/kapatma yapılabildiğini doğrulayın.
