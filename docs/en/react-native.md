# React Native Integration Guide

> **Türkçe versiyon:** [React Native Entegrasyon Rehberi (TR)](../tr/react-native.md)

**Minimum requirements:** React Native 0.70+, iOS 13.0+, Android API 21+ (`compileSdk 34+`).

---

## 1. Installation (npm)

```bash
npm install @cypienai/react-native-sdk
# or
yarn add @cypienai/react-native-sdk
```

Install iOS native pods:

```bash
cd ios && pod install
```

Android autolinking resolves the native Android SDK (`ai.cypien:cypien-sdk:2.0.1`) automatically via Maven Central.

---

## 2. Deep Link Setup (QR Studio & QA Preview)

- **iOS:** Register your custom URL scheme in `ios/<App>/Info.plist` (see [iOS Guide → Deep Links](ios.md#2-deep-link-registration-required-for-mobile-studio-qr--qa-preview)).
- **Android:** Add the `<intent-filter>` to `android/app/src/main/AndroidManifest.xml` (see [Android Kotlin Guide → Deep Links](android-kotlin.md#2-deep-link-registration-androidmanifestxml)).

---

## 3. Initialization & Deep Link Forwarding

```tsx
import { useEffect } from 'react';
import { Linking } from 'react-native';
import { Cypien } from '@cypienai/react-native-sdk';

export default function App() {
  useEffect(() => {
    Cypien.initialize({
      workspaceId: 'YOUR_WORKSPACE_ID',
      apiKey: 'YOUR_SDK_API_KEY',
      debugMode: __DEV__,
    });

    // Call after your GDPR / ATT consent prompt accepts tracking:
    Cypien.setTrackingConsent(true);

    // Handle cold-start deep link
    Linking.getInitialURL().then((url) => {
      if (url) Cypien.handleDeepLink(url);
    });

    // Handle warm-start deep links
    const sub = Linking.addEventListener('url', ({ url }) => {
      Cypien.handleDeepLink(url);
    });
    return () => sub.remove();
  }, []);

  return /* your app navigator */;
}
```

---

## 4. Screen, User & E-Commerce Tracking

```ts
import { Cypien } from '@cypienai/react-native-sdk';

// Screen view (wire to React Navigation onStateChange)
Cypien.trackScreen('ProductDetail', 'Air Runner Pro', { category: 'Shoes' });

// Identify user
Cypien.setUserId('user_48291');
Cypien.setUserProperties({ tier: 'gold', loyalty_points: 1450 });

// E-Commerce
const item = {
  itemId: 'SKU-1042',
  itemName: 'Air Runner Pro',
  price: 2499.9,
  quantity: 1,
  itemCategory: 'Shoes',
  itemBrand: 'MyShop',
};

Cypien.commerce.trackViewItem(item, 'TRY', 2499.9);
Cypien.commerce.trackAddToCart(item, 'TRY', 2499.9);
Cypien.commerce.trackBeginCheckout([item], 'TRY', 2499.9);
Cypien.commerce.trackPurchase('ORD-99102', [item], 'TRY', 2499.9);
```

---

## 5. Experiments, Recommendations, GenUI & Studio

```ts
// Experiment V2
const arm = await Cypien.experiments.getArm('checkout_cta_test');
if (arm) {
  await Cypien.experiments.trackExposure('checkout_cta_test');
}

// Structured JSON Recommendations
const reco = await Cypien.recommendations.fetch('home_carousel', {
  category: 'Shoes',
  limit: 10,
});

// GenUI In-App
await Cypien.inApp.refreshManifest();
Cypien.inApp.dismiss();

// Zero-Upload Mobile Studio
Cypien.studio.snapCurrentScreen('HomeScreen');

// Remote Control & Diagnostics
const enabled = await Cypien.isSdkEnabled();
const remoteConfig = await Cypien.getRemoteConfig();
```

---

## 6. Embedded WebView (`react-native-webview`)

Use the built-in `useCypienWebViewProps` hook to inject `window.__cypienNativeBridge` and sync consent/identity automatically:

```tsx
import WebView from 'react-native-webview';
import { useCypienWebViewProps } from '@cypienai/react-native-sdk';

export function HybridStoreScreen() {
  const cypienProps = useCypienWebViewProps();
  return (
    <WebView
      source={{ uri: 'https://www.myshop.com' }}
      {...cypienProps}
    />
  );
}
```
