# Flutter Entegrasyon Rehberi

> **English version:** [Flutter Integration Guide (EN)](../en/flutter.md)

**Minimum gereksinimler:** Flutter 3.10+, Dart 3.0+, iOS 13.0+, Android API 21+ (`compileSdk 34+`).

---

## 1. Kurulum (`pub.dev`)

```bash
flutter pub add cypien_sdk
```

Veya `pubspec.yaml` içine ekleyin:

```yaml
dependencies:
  cypien_sdk: ^2.0.1
```

Ardından:

```bash
flutter pub get
cd ios && pod install
```

---

## 2. Deep Link Kurulumu (QR Studio & QA Önizleme)

- **iOS:** `ios/Runner/Info.plist` içine URL şemanızı ekleyin ([iOS Rehberi → Deep Link](ios.md#2-deep-link-tanımı-mobile-studio-qr--qa-önizleme-i̇çin-zorunlu)).
- **Android:** `android/app/src/main/AndroidManifest.xml` içine `<intent-filter>` ekleyin ([Android Kotlin Rehberi → Deep Link](android-kotlin.md#2-deep-link-tanımı-androidmanifestxml)).

---

## 3. SDK Başlatma & Deep Link Yönlendirme

```dart
import 'package:flutter/material.dart';
import 'package:cypien_sdk/cypien_sdk.dart';
// Gelen linkleri yakalamak için `app_links` paketi önerilir:
// import 'package:app_links/app_links.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Cypien.initialize(
    const CypienConfig(
      workspaceId: 'WORKSPACE_ID',
      apiKey: 'SDK_API_KEY',
      debugMode: false,
    ),
  );

  // KVKK / GDPR / ATT izni onaylandıktan sonra çağırın:
  await Cypien.setTrackingConsent(true);

  runApp(const MagazamApp());
}
```

Gelen deep link'leri SDK'ya aktarma (`app_links` ile):

```dart
final appLinks = AppLinks();
appLinks.uriLinkStream.listen((uri) {
  Cypien.handleDeepLink(uri.toString());
});
```

---

## 4. Ekran, Kullanıcı & E-Ticaret Takibi

```dart
// Ekran görüntüleme
await Cypien.trackScreen(
  'ProductDetail',
  path: '/products/SKU-1042',
  title: 'Air Runner Pro',
  params: {'category': 'Ayakkabi'},
);

// Kullanıcı kimliği
await Cypien.setUserId('user_48291');
await Cypien.setUserProperties({'tier': 'gold', 'loyalty_points': 1450});

// E-Ticaret (GA4 uyumlu)
const item = CypienItem(
  itemId: 'SKU-1042',
  itemName: 'Air Runner Pro',
  price: 2499.90,
  quantity: 1,
  itemCategory: 'Ayakkabi',
  itemBrand: 'Magazam',
);

await Cypien.commerce.trackViewItem(item, 'TRY', value: 2499.90);
await Cypien.commerce.trackAddToCart(item, 'TRY', value: 2499.90);
await Cypien.commerce.trackBeginCheckout([item], 'TRY', value: 2499.90);
await Cypien.commerce.trackPurchase('ORD-99102', [item], 'TRY', 2499.90);
```

---

## 5. A/B Testleri, Öneriler, GenUI & Studio

```dart
// Experiment V2
final arm = await Cypien.experiments.getArm('checkout_cta_test');
if (arm != null) {
  await Cypien.experiments.trackExposure('checkout_cta_test');
}

// JSON Ürün Önerileri
final reco = await Cypien.recommendations.fetch(
  'home_carousel',
  category: 'Ayakkabi',
  limit: 10,
);

// GenUI In-App
await Cypien.inApp.refreshManifest();
await Cypien.inApp.dismiss();

// Mobile Studio (QR Pair & Snap)
await Cypien.studio.snapCurrentScreen(screenName: 'HomeScreen');

// Uzaktan Kontrol & Diagnostics
final enabled = await Cypien.isSdkEnabled();
final remoteConfig = await Cypien.getRemoteConfig();
```

---

## 6. Gizlilik & KVKK / GDPR

```dart
await Cypien.setTrackingConsent(true);
await Cypien.setLocationConsent(false);
await Cypien.optOut();
await Cypien.deleteUserData();
```
