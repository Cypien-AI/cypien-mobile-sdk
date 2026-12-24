# WebView & Hibrit Mobil Uygulama Entegrasyon Rehberi

> **English version:** [WebView & Hybrid Mobile App Guide (EN)](../en/webview-hybrid.md)

Mobil uygulamanız web sitenizi (veya ödeme, ürün detayı, kampanya gibi bölümlerini) native `WKWebView` (iOS) ya da `android.webkit.WebView` (Android) içinde açıyorsa ve sitenizde zaten Cypien Web Script (`cypien.js` / `cro.js`) yüklüyse bu rehberi uygulayın.

---

## 1. Hibrit Köprü (Bridge) Nasıl Çalışır?

Köprü olmadan WebView dışarıdan sıradan bir mobil tarayıcı gibi görünür; native ekranlarla web ekranları arasında oturum bölünür ve olaylar `WebView iOS / Android` yerine `Web` altında toplanır.

`attachWebView(...)` çağırdığınızda:
1. Native Cypien SDK, sayfa yüklenmeden **önce** dondurulmuş `window.__cypienNativeBridge` nesnesini enjekte eder (`platform`: `webview_ios` / `webview_android`, `anonymousId`, `sessionId`, `userId`, `trackingConsent`, `appVersion`, `sdkVersion`).
2. Sitenizdeki Cypien web script'i (`cro.js`) bu köprüyü otomatik algılar; ziyaretçi/oturum kimliğini native uygulama ile birleştirir, olayları doğru mobil WebView platformu ile etiketler ve mükerrer oturum açmaz.
3. Onay (consent) veya kullanıcı girişi değişiklikleri iki tarafta da senkronize kalır.
4. **OTA Bridge Override:** App Store / Google Play güncellemesi çıkmadan acil bir WebView JS yaması gerekirse **Dashboard → Ayarlar → Platformlar → Remote Control → WebView Bridge Override JS** üzerinden uzaktan gönderilebilir.

---

## 2. Dashboard Kurulumu

- **Mevcut Web Workspace'inizi kullanın** (ayrı workspace açmayın).
- **Ayarlar → Platformlar** ekranından **WebView Mobil Uygulama** (veya iOS / Android platformlarınızı) ekleyip SDK API Key'i alın.

---

## 3. Native iOS (`WKWebView`)

```swift
import WebKit
import CypienSDK

let webView = WKWebView(frame: view.bounds)
Cypien.shared.attachWebView(webView)
webView.load(URLRequest(url: URL(string: "https://www.magazam.com")!))

// Ekran kapanırken temizlemek için:
// Cypien.shared.detachWebView(webView)
```

---

## 4. Native Android (`android.webkit.WebView`) — Kotlin & Java

**Kotlin:**
```kotlin
import android.webkit.WebView
import io.cypien.sdk.core.Cypien

webView.settings.javaScriptEnabled = true
Cypien.attachWebView(webView)
webView.loadUrl("https://www.magazam.com")

// onDestroy() içinde:
// Cypien.detachWebView(webView)
```

**Java:**
```java
webView.getSettings().setJavaScriptEnabled(true);
Cypien.attachWebView(webView);
webView.loadUrl("https://www.magazam.com");
```

---

## 5. React Native (`react-native-webview`)

```tsx
import WebView from 'react-native-webview';
import { useCypienWebViewProps } from '@cypienai/react-native-sdk';

export function StoreWebView() {
  const cypienProps = useCypienWebViewProps();
  return <WebView source={{ uri: 'https://www.magazam.com' }} {...cypienProps} />;
}
```

---

## 6. Flutter (`webview_flutter`)

```dart
import 'dart:convert';
import 'package:cypien_sdk/cypien_sdk.dart';

final ctx = await Cypien.getWebViewBridgeContext();
final js = 'window.__cypienNativeBridge = Object.freeze(${jsonEncode(ctx.toMap())});';
await webViewController.runJavaScript(js);
```
