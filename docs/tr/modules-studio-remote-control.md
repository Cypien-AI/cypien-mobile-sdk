# Modüller, Mobile Studio & Uzaktan Kontrol Rehberi

> **English version:** [Modules, Mobile Studio & Remote Control Reference (EN)](../en/modules-studio-remote-control.md)

Bu rehber, Cypien'in tüm mobil modüllerini ve Cypien Dashboard (`https://dashboard.cypien.ai`) üzerindeki yönetim ekranlarını özetler.

---

## 1. Analitik, Huniler & Platform Filtreleme

- **Dayanıklı Çevrimdışı Kuyruk:** Olaylar cihazda güvenle saklanır; internet kesilirse bağlantı geldiğinde otomatik gönderilir.
- **Onay Kapısı (Fail-Closed):** `setTrackingConsent(true)` çağrılana kadar hiçbir telemetri verisi gönderilmez.
- **Dashboard Metrikler & Huniler:** `/metrics` ekranında üstteki **Platform Filtresi** (`Tümü`, `Web`, `iOS`, `Android`, `WebView`) ile kırılım alabilirsiniz. Henüz entegre edilmemiş bir platform seçildiğinde yanıltıcı boş grafik yerine net bir "entegre edilmedi" uyarısı gösterilir.

---

## 2. Experiment V2 (A/B Testleri)

- Deterministik **MurmurHash3 (`MURMUR3_32_BPS_V1`)** algoritması ile aynı kullanıcı uygulama yeniden açılsa da aynı gruba düşer ve Web tarafıyla %100 uyumludur.
- **Tekilleştirilmiş Gösterim:** `trackExposure(experimentKey)` aynı oturumda deney başına yalnızca bir kez `cypien_experiment_exposed` gönderir.
- **QA Önizleme:** Canlı trafiği etkilemeden cihazda herhangi bir grubu test etmek için deep link'e `?cypien_exp_preview=variant` (veya `control` / `off`) ekleyin ya da `setPreviewOverride(...)` çağırın.

---

## 3. Yapısal JSON Ürün Önerileri (Recommendations)

- Uç nokta: `GET /sdk/v1/recommendations/:slotKey` (sıralı ürün kartları + `attributionId` döner).
- Stratejiler (ilgi/segment bazlı sıralama, kategori çok satanlar, `RECENTLY_VIEWED`) Dashboard'da **Dinamik Listeleme / Öneriler** üzerinden yönetilir.
- Tıklama ve tıklama sonrası satın alma metriklerinin **Metrikler** ekranına düşmesi için dönen `attributionId` ile `trackImpression` ve `trackClick` çağırın.

---

## 4. Generative UI (Uygulama İçi Deneyimler — 5 Mod)

Cypien, yapay zekâ ile üretilmiş veya özel HTML/CSS/JS deneyimleri şeffaf, hafif native WebView içinde çalıştırır:

| Mod | Değer | Davranış |
|---|---|---|
| **Popup** | `popup` | Ekran ortasında karartmalı modal kart |
| **Bottom Sheet** | `bottom_sheet` | Alttan açılan native görünümlü çekmece (ürün karşılaştırma, beden bulucu anket, kombin önerisi) |
| **Banner** | `banner` | Üst veya altta akışı kesmeyen şerit |
| **Toast** | `toast` | Kısa sürede otomatik kapanan bildirim |
| **Inline Slot** | `inline_slot` | Native `ScrollView` / `LazyColumn` akışının tam içine `slotKey` ile gömülür — **aktif değilken 0px / native fallback** |

### `window.cypienGenUi` JavaScript Köprüsü (GenUI HTML İçinden)

```js
window.cypienGenUi.dismiss();                              // Katmanı veya önizlemeyi kapat
window.cypienGenUi.cta('https://magazam.com/indirim');     // CTA tıklaması kaydet & link / deep link aç
window.cypienGenUi.track('anket_tamamlandi', { beden: 'M' }); // Özel analitik olayı gönder
```

---

## 5. Zero-Upload Mobile Studio (QR Eşleştirme & Ekran Yakalama)

`.ipa` veya `.apk` yüklemeden **herhangi bir fiziksel iPhone/Android telefonda veya simülatörde** canlı GenUI tasarlayıp önizleyin:

1. **Dashboard → Modüller → Mobile Studio** (`/modules/mobile-studio`) ekranını açın.
2. **Cihaz Eşleştir (QR)** butonuna tıklayın — gerçek kamera ile taranabilir ISO/IEC 18004 QR kod üretilir (`<scheme>://cypien-studio?session=<token>`).
3. Telefon kamerasıyla QR kodu okutun (simülatörde `simctl` / `adb` ile açın).
4. ~1 saniye içinde SDK mevcut ekranı otomatik yakalar (**Screen Atlas**) ve Dashboard rozeti **Bağlandı** olur.
5. Hazır şablon seçin veya prompt yazıp **Canlı Önizleme Gönder** butonuna basın — Popup, BottomSheet, Banner, Toast veya Inline Slot telefonda anında görünür.

### Otomatik Vision `DESIGN.md`

- **Mobile Studio → Brand Design** bölümüne uygulamanızın 3–5 ekran görüntüsünü yükleyin (veya Bundle ID ile App Store Lookup'tan çekin).
- Cypien Vision renk paletinizi, tipografinizi, boşluk ve köşe yarıçaplarınızı otomatik çıkarıp yönetilebilir bir `DESIGN.md` üretir (~20–30 sn içinde `READY`).
- Üretilen her GenUI katmanı bu `DESIGN.md`'ye uyarak uygulamanızın native parçası gibi görünür.

---

## 6. Uzaktan Kontrol, Kill-Switch & Diagnostics (Mağaza Güncellemesi Gerektirmez)

Canlıdaki mobil uygulamalarınızı **Dashboard → Ayarlar → Platformlar → Remote Control** üzerinden yönetin — değişiklikler `GET /sdk/v1/config` (ETag önbellekli, 60 sn) üzerinden **App Store / Google Play güncellemesi olmadan** cihazlara ulaşır:

- **Global Kill-Switch (`sdkEnabled`):** Acil durumda tüm SDK'yı tek tıkla durdurun.
- **Modül Bazlı Aç/Kapa:** `tracking`, `experiments`, `recommendations`, `inAppGenUi`, `studioPairing` modüllerini ayrı ayrı kontrol edin.
- **Sürüm Engelleme:** Hatalı bir `disabledSdkVersions` veya `disabledAppVersions` sürümünü uzaktan devre dışı bırakın.
- **Performans Ayarları:** `flushIntervalSec`, `maxBatchSize`, `sampleRate` ve `inAppCooldownSec` değerlerini canlı değiştirin.
- **OTA WebView Bridge Override:** Hibrit WebView uygulamalarına acil JS yaması gönderin.
- **Uzaktan Tanılama (`POST /sdk/v1/diagnostics`):** Cihaz başı hız sınırlı (20/dk) ve otomatik **PII temizlemeli** (e-posta, token, JWT, telefon/kart rakamları maskelenir) hata akışı doğrudan **Ayarlar → Platformlar → Diagnostics** ekranında görünür.
