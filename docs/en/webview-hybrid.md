# WebView & Hybrid Mobile App Integration Guide

> **Türkçe versiyon:** [WebView & Hibrit Mobil Uygulama Rehberi (TR)](../tr/webview-hybrid.md)

Use this guide if your mobile app renders your website (or parts of it — checkout, product pages, campaigns) inside a native `WKWebView` (iOS) or `android.webkit.WebView` (Android), and your website already loads the Cypien Web Script (`cypien.js` / `cro.js`).

---

## 1. How the Hybrid Bridge Works

Without a bridge, a WebView looks like an anonymous mobile browser — sessions break between native and web screens, and events appear under `Web` instead of `WebView iOS / Android`.

When you call `attachWebView(...)`:
1. The native Cypien SDK injects a frozen `window.__cypienNativeBridge` context **before page load** containing `platform` (`webview_ios` / `webview_android`), `anonymousId`, `sessionId`, `userId`, `trackingConsent`, `appVersion`, and `sdkVersion`.
2. Cypien's web script (`cro.js`) automatically detects `window.__cypienNativeBridge`, links the visitor/session to the native app, tags analytics with the mobile WebView platform, and avoids duplicate session starts.
3. Consent or login changes on either side stay synchronized.
4. **OTA Bridge Override:** If you ever need an emergency WebView JS patch without an App Store / Play Store release, Cypien Dashboard **Settings → Platforms → Remote Control → WebView Bridge Override JS** can deliver it remotely.

---

## 2. Dashboard Setup

- Use your **existing Web Workspace** (do **not** create a separate workspace).
- Under **Settings → Platforms**, add **WebView Mobile App** (or your iOS / Android platforms) and copy the SDK API Key.

---

## 3. Native iOS (`WKWebView`)

```swift
import WebKit
import CypienSDK

let webView = WKWebView(frame: view.bounds)
Cypien.shared.attachWebView(webView)
webView.load(URLRequest(url: URL(string: "https://www.myshop.com")!))

// Clean up when tearing down the view controller:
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
webView.loadUrl("https://www.myshop.com")

// In onDestroy():
// Cypien.detachWebView(webView)
```

**Java:**
```java
webView.getSettings().setJavaScriptEnabled(true);
Cypien.attachWebView(webView);
webView.loadUrl("https://www.myshop.com");
```

---

## 5. React Native (`react-native-webview`)

```tsx
import WebView from 'react-native-webview';
import { useCypienWebViewProps } from '@cypienai/react-native-sdk';

export function StoreWebView() {
  const cypienProps = useCypienWebViewProps();
  return <WebView source={{ uri: 'https://www.myshop.com' }} {...cypienProps} />;
}
```

---

## 6. Flutter (`webview_flutter`)

Fetch the native bridge context and inject `window.__cypienNativeBridge` before loading your store URL:

```dart
import 'dart:convert';
import 'package:cypien_sdk/cypien_sdk.dart';

final ctx = await Cypien.getWebViewBridgeContext();
final js = 'window.__cypienNativeBridge = Object.freeze(${jsonEncode(ctx.toMap())});';
await webViewController.runJavaScript(js);
```
