# Getting Started — Cypien Mobile Integration Guide

> **Türkçe versiyon:** [Başlangıç Rehberi (TR)](../tr/getting-started.md)

This guide explains how to onboard any mobile app (**iOS**, **Android**, **React Native**, **Flutter**, or **WebView / Hybrid**) onto Cypien — starting from the Cypien Dashboard through production launch.

---

## 1. Do You Need a New Workspace?

Choose the setup that matches your product architecture:

| Scenario | New Workspace? | Why & What You Get |
|---|---|---|
| **Web + Mobile App (Same Brand / Store)** | **No — use your existing Web Workspace** | Add iOS / Android / RN / Flutter / WebView platforms under your existing workspace's **Settings → Platforms**. Product catalog, segments, campaigns, and experiments are shared, and **Metrics / Funnels** automatically unlock the **Platform Filter** (`All`, `Web`, `iOS`, `Android`, `WebView`). |
| **Mobile-Only App** (no website, e.g., Loyalty / Utility App) | **Yes — create a new Workspace** | Create a dedicated workspace in the Cypien Dashboard, then add your mobile platforms under **Settings → Platforms**. |
| **Separate Brand / White-Label App** | **Yes — create a separate Workspace** | Keeps catalog, user identities, segments, and GenUI brand design (`DESIGN.md`) isolated per brand. |

---

## 2. Dashboard Setup (5 Minutes)

1. Open your workspace in the Cypien Dashboard: `https://dashboard.cypien.ai/workspace/<WORKSPACE_ID>/settings/platforms`.
2. Click **Add Platform** and select your platform type:
   - `iOS` (Native Swift — SwiftUI / UIKit)
   - `Android` (Native Kotlin or Java)
   - `React Native` (register separate `iOS` and `Android` platforms or one per store app)
   - `Flutter` (register `iOS` and `Android` platforms)
   - `WebView Mobile App` (hybrid app wrapping your website)
3. Fill in:
   - **App / Bundle ID** (e.g., `com.example.shop` — used for App Store lookup & Mobile Studio)
   - **Deep Link Scheme** (e.g., `myshop` — enables Zero-Upload Mobile Studio QR pairing via `myshop://cypien-studio?session=<token>`)
4. Save and copy your:
   - **Workspace ID** (numeric, e.g., `80`)
   - **SDK API Key** (`cyp_sdk_...` — scoped to this workspace and platform; never commit private admin keys into mobile apps)

---

## 3. Pick Your Platform Guide

| Integration Type | Guide (EN) | Rehber (TR) | Package / Registry |
|---|---|---|---|
| **Native iOS (SwiftUI & UIKit)** | [iOS Guide](ios.md) | [iOS Rehberi](../tr/ios.md) | SwiftPM (`v2.0.2`) / CocoaPods |
| **Native Android (Kotlin)** | [Android Kotlin Guide](android-kotlin.md) | [Android Kotlin Rehberi](../tr/android-kotlin.md) | Maven Central `ai.cypien:cypien-sdk:2.0.1` |
| **Native Android (Java)** | [Android Java Guide](android-java.md) | [Android Java Rehberi](../tr/android-java.md) | Maven Central `ai.cypien:cypien-sdk:2.0.1` |
| **React Native** | [React Native Guide](react-native.md) | [React Native Rehberi](../tr/react-native.md) | npm `@cypienai/react-native-sdk` (`2.0.0`) |
| **Flutter** | [Flutter Guide](flutter.md) | [Flutter Rehberi](../tr/flutter.md) | pub.dev `cypien_sdk: ^2.0.1` |
| **WebView / Hybrid App** | [WebView Hybrid Guide](webview-hybrid.md) | [WebView Hibrit Rehberi](../tr/webview-hybrid.md) | `attachWebView` Bridge |
| **Modules, Studio & Remote Control** | [Modules & Studio Guide](modules-studio-remote-control.md) | [Modüller & Studio Rehberi](../tr/modules-studio-remote-control.md) | All Platforms |

---

## 4. Production Endpoints

The SDK defaults to Cypien's production edge automatically — you do **not** need to configure custom URLs for production:

- **Production SDK Gateway:** `https://client-watch.cypien.ai`
- **Dashboard:** `https://dashboard.cypien.ai`

*(Only override `baseURL` if your Cypien account manager gave you a preprod/staging endpoint for QA.)*

---

## 5. Go-Live Verification Checklist

Before submitting to the App Store / Google Play:

- [ ] **Initialization & Consent:** `initialize(...)` runs once at app startup; `setTrackingConsent(true)` is called after your ATT / GDPR consent banner accepts tracking (telemetry is fail-closed until granted).
- [ ] **Screen & Commerce Events:** `trackScreen(...)` fires on route changes; `view_item`, `add_to_cart`, `begin_checkout`, and `purchase` fire with matching `itemId`/`sku`, `currency`, and `value`.
- [ ] **Deep Link / QR Studio Pairing:** URL scheme (`<scheme>://cypien-studio?session=<token>`) is registered in `Info.plist` / `AndroidManifest.xml` and forwarded to `handleDeepLink(...)`.
- [ ] **Mobile Studio Test:** Scan the QR code from **Dashboard → Mobile Studio** — badge turns **Connected**, initial screen auto-snaps into **Screen Atlas**, and a test Popup / BottomSheet / Inline Slot renders cleanly.
- [ ] **Brand Design (`DESIGN.md`):** Upload 3–5 app screenshots in **Mobile Studio → Brand Design** and verify automatic Vision `DESIGN.md` reaches `READY`.
- [ ] **Remote Control & Kill-Switch:** Verify **Settings → Platforms → Remote Control** loads cleanly and your app respects module toggles without needing an App Store update.
