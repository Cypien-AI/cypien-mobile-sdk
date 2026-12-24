# Flutter Integration Guide

> **Türkçe versiyon:** [Flutter Entegrasyon Rehberi (TR)](../tr/flutter.md)

**Minimum requirements:** Flutter 3.10+, Dart 3.0+, iOS 13.0+, Android API 21+ (`compileSdk 34+`).

---

## 1. Installation (`pub.dev`)

```bash
flutter pub add cypien_sdk
```

Or add to `pubspec.yaml`:

```yaml
dependencies:
  cypien_sdk: ^2.0.1
```

Then run:

```bash
flutter pub get
cd ios && pod install
```

---

## 2. Deep Link Setup (QR Studio & QA Preview)

- **iOS:** Register your custom URL scheme in `ios/Runner/Info.plist` (see [iOS Guide → Deep Links](ios.md#2-deep-link-registration-required-for-mobile-studio-qr--qa-preview)).
- **Android:** Add the `<intent-filter>` to `android/app/src/main/AndroidManifest.xml` (see [Android Kotlin Guide → Deep Links](android-kotlin.md#2-deep-link-registration-androidmanifestxml)).

---

## 3. Initialization & Deep Link Forwarding

```dart
import 'package:flutter/material.dart';
import 'package:cypien_sdk/cypien_sdk.dart';
// Optional: use `app_links` package to forward incoming URLs
// import 'package:app_links/app_links.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Cypien.initialize(
    const CypienConfig(
      workspaceId: 'YOUR_WORKSPACE_ID',
      apiKey: 'YOUR_SDK_API_KEY',
      debugMode: false,
    ),
  );

  // Call after your GDPR / ATT consent dialog accepts tracking:
  await Cypien.setTrackingConsent(true);

  runApp(const MyShopApp());
}
```

Forward incoming deep links (e.g., with `app_links`):

```dart
final appLinks = AppLinks();
appLinks.uriLinkStream.listen((uri) {
  Cypien.handleDeepLink(uri.toString());
});
```

---

## 4. Screen, User & E-Commerce Tracking

```dart
// Screen view
await Cypien.trackScreen(
  'ProductDetail',
  path: '/products/SKU-1042',
  title: 'Air Runner Pro',
  params: {'category': 'Shoes'},
);

// Identify user
await Cypien.setUserId('user_48291');
await Cypien.setUserProperties({'tier': 'gold', 'loyalty_points': 1450});

// E-Commerce (GA4-compatible)
const item = CypienItem(
  itemId: 'SKU-1042',
  itemName: 'Air Runner Pro',
  price: 2499.90,
  quantity: 1,
  itemCategory: 'Shoes',
  itemBrand: 'MyShop',
);

await Cypien.commerce.trackViewItem(item, 'TRY', value: 2499.90);
await Cypien.commerce.trackAddToCart(item, 'TRY', value: 2499.90);
await Cypien.commerce.trackBeginCheckout([item], 'TRY', value: 2499.90);
await Cypien.commerce.trackPurchase('ORD-99102', [item], 'TRY', 2499.90);
```

---

## 5. Experiments, Recommendations, GenUI & Studio

```dart
// Experiment V2
final arm = await Cypien.experiments.getArm('checkout_cta_test');
if (arm != null) {
  await Cypien.experiments.trackExposure('checkout_cta_test');
}

// Structured JSON Recommendations
final reco = await Cypien.recommendations.fetch(
  'home_carousel',
  category: 'Shoes',
  limit: 10,
);

// GenUI In-App
await Cypien.inApp.refreshManifest();
await Cypien.inApp.dismiss();

// Mobile Studio (Pair & Snap)
await Cypien.studio.snapCurrentScreen(screenName: 'HomeScreen');

// Remote Control & Diagnostics
final enabled = await Cypien.isSdkEnabled();
final remoteConfig = await Cypien.getRemoteConfig();
```

---

## 6. Privacy & GDPR

```dart
await Cypien.setTrackingConsent(true);
await Cypien.setLocationConsent(false);
await Cypien.optOut();
await Cypien.deleteUserData();
```
