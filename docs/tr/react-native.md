# React Native Entegrasyon Rehberi

> **English version:** [React Native Integration Guide (EN)](../en/react-native.md)

**Minimum gereksinimler:** React Native 0.70+, iOS 13.0+, Android API 21+ (`compileSdk 34+`).

---

## 1. Kurulum (npm)

```bash
npm install @cypienai/react-native-sdk
# veya
yarn add @cypienai/react-native-sdk
```

iOS pod'larını yükleyin:

```bash
cd ios && pod install
```

Android autolinking, Maven Central üzerinden `ai.cypien:cypien-sdk:2.0.1` native SDK'sını otomatik çeker.

---

## 2. Deep Link Kurulumu (QR Studio & QA Önizleme)

- **iOS:** `ios/<App>/Info.plist` içine URL şemanızı ekleyin ([iOS Rehberi → Deep Link](ios.md#2-deep-link-tanımı-mobile-studio-qr--qa-önizleme-i̇çin-zorunlu)).
- **Android:** `android/app/src/main/AndroidManifest.xml` içine `<intent-filter>` ekleyin ([Android Kotlin Rehberi → Deep Link](android-kotlin.md#2-deep-link-tanımı-androidmanifestxml)).

---

## 3. SDK Başlatma & Deep Link Yönlendirme

```tsx
import { useEffect } from 'react';
import { Linking } from 'react-native';
import { Cypien } from '@cypienai/react-native-sdk';

export default function App() {
  useEffect(() => {
    Cypien.initialize({
      workspaceId: 'WORKSPACE_ID',
      apiKey: 'SDK_API_KEY',
      debugMode: __DEV__,
    });

    // KVKK / GDPR / ATT izni onaylandıktan sonra çağırın:
    Cypien.setTrackingConsent(true);

    // Cold-start deep link
    Linking.getInitialURL().then((url) => {
      if (url) Cypien.handleDeepLink(url);
    });

    // Warm-start deep link
    const sub = Linking.addEventListener('url', ({ url }) => {
      Cypien.handleDeepLink(url);
    });
    return () => sub.remove();
  }, []);

  return /* uygulama navigatörünüz */;
}
```

---

## 4. Ekran, Kullanıcı & E-Ticaret Takibi

```ts
import { Cypien } from '@cypienai/react-native-sdk';

// Ekran görüntüleme (React Navigation onStateChange içine bağlayın)
Cypien.trackScreen('ProductDetail', 'Air Runner Pro', { category: 'Ayakkabi' });

// Kullanıcı kimliği
Cypien.setUserId('user_48291');
Cypien.setUserProperties({ tier: 'gold', loyalty_points: 1450 });

// E-Ticaret
const item = {
  itemId: 'SKU-1042',
  itemName: 'Air Runner Pro',
  price: 2499.9,
  quantity: 1,
  itemCategory: 'Ayakkabi',
  itemBrand: 'Magazam',
};

Cypien.commerce.trackViewItem(item, 'TRY', 2499.9);
Cypien.commerce.trackAddToCart(item, 'TRY', 2499.9);
Cypien.commerce.trackBeginCheckout([item], 'TRY', 2499.9);
Cypien.commerce.trackPurchase('ORD-99102', [item], 'TRY', 2499.9);
```

---

## 5. A/B Testleri, Öneriler, GenUI & Studio

```ts
// Experiment V2
const arm = await Cypien.experiments.getArm('checkout_cta_test');
if (arm) {
  await Cypien.experiments.trackExposure('checkout_cta_test');
}

// JSON Ürün Önerileri
const reco = await Cypien.recommendations.fetch('home_carousel', {
  category: 'Ayakkabi',
  limit: 10,
});

// GenUI In-App
await Cypien.inApp.refreshManifest();
Cypien.inApp.dismiss();

// Zero-Upload Mobile Studio
Cypien.studio.snapCurrentScreen('HomeScreen');

// Uzaktan Kontrol & Diagnostics
const enabled = await Cypien.isSdkEnabled();
const remoteConfig = await Cypien.getRemoteConfig();
```

---

## 6. Gömülü WebView (`react-native-webview`)

Yerleşik `useCypienWebViewProps` hook'u ile `window.__cypienNativeBridge` enjekte edilir ve onay/kimlik otomatik senkronize olur:

```tsx
import WebView from 'react-native-webview';
import { useCypienWebViewProps } from '@cypienai/react-native-sdk';

export function HybridStoreScreen() {
  const cypienProps = useCypienWebViewProps();
  return (
    <WebView
      source={{ uri: 'https://www.magazam.com' }}
      {...cypienProps}
    />
  );
}
```
