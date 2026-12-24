# Modules, Mobile Studio & Remote Control Reference

> **Türkçe versiyon:** [Modüller, Mobile Studio & Uzaktan Kontrol Rehberi (TR)](../tr/modules-studio-remote-control.md)

This reference covers every Cypien mobile capability and how it connects to the Cypien Dashboard (`https://dashboard.cypien.ai`).

---

## 1. Analytics, Funnels & Platform Filtering

- **Durable Offline Queue:** Events are batched and persisted on-device; if the user goes offline, batches flush automatically on reconnect.
- **Consent Gate (Fail-Closed):** No telemetry is transmitted until `setTrackingConsent(true)` is called.
- **Dashboard Metrics & Funnels:** Open **Metrics** (`/metrics`) and use the top **Platform Filter** (`All`, `Web`, `iOS`, `Android`, `WebView`). If a platform has not been integrated yet, the dashboard clearly indicates it is not connected rather than showing misleading empty charts.

---

## 2. Experiment V2 (A/B Testing)

- Uses deterministic **MurmurHash3 (`MURMUR3_32_BPS_V1`)** bucketing so the same user gets consistent arm assignment across app restarts and matches Cypien Web.
- **Exposure Deduplication:** `trackExposure(experimentKey)` emits `cypien_experiment_exposed` once per session per experiment.
- **QA Preview Override:** Pass `?cypien_exp_preview=variant` (or `control` / `off`) via deep link or call `setPreviewOverride(...)` to test any arm on a real device without affecting live traffic.

---

## 3. Structured JSON Recommendations

- Endpoint: `GET /sdk/v1/recommendations/:slotKey` (returns ranked product cards + `attributionId`).
- Configure recommendation strategies (e.g., personalized interest ranking, segment-based campaign order, category bestsellers, `RECENTLY_VIEWED`) in the Cypien Dashboard under **Dynamic Listing / Recommendations**.
- Always call `trackImpression` and `trackClick` with the returned `attributionId` so click-through and post-click purchase attribution appear in **Metrics**.

---

## 4. Generative UI (In-App Messaging — 5 Modes)

Cypien renders AI-generated or custom HTML/CSS/JS experiences inside a lightweight, transparent native WebView:

| Mode | Wire Value | Behavior |
|---|---|---|
| **Popup** | `popup` | Centered modal card with dimmed backdrop |
| **Bottom Sheet** | `bottom_sheet` | Native-feeling bottom drawer (product comparisons, fit quizzes, bundle builders) |
| **Banner** | `banner` | Top or bottom non-blocking strip |
| **Toast** | `toast` | Compact auto-dismissing notification |
| **Inline Slot** | `inline_slot` | Embedded directly inside your native `ScrollView` / `LazyColumn` by `slotKey` — **0px / native fallback when inactive** |

### `window.cypienGenUi` JavaScript Bridge (Inside GenUI HTML)

Every GenUI HTML layer can call native actions:

```js
window.cypienGenUi.dismiss();                           // Close overlay or inline preview
window.cypienGenUi.cta('https://myshop.com/sale');      // Track CTA click & open URL / deep link
window.cypienGenUi.track('quiz_completed', { size: 'M' }); // Emit custom analytics event
```

---

## 5. Zero-Upload Mobile Studio (QR Pair & Snap)

Design and live-preview GenUI experiences on **any physical iPhone/Android or simulator** without uploading `.ipa` or `.apk` builds:

1. Open **Dashboard → Modules → Mobile Studio** (`/modules/mobile-studio`).
2. Click **Pair Device (QR)** — a real camera-scannable ISO/IEC 18004 QR code is generated (`<scheme>://cypien-studio?session=<token>`).
3. Scan with the phone camera (or open via `simctl` / `adb` on emulator).
4. Within ~1 second, the SDK auto-snaps the active screen into **Screen Atlas** and the Dashboard status switches to **Connected**.
5. Pick a preset or write a prompt, click **Push Live Preview** — the paired phone renders the Popup, BottomSheet, Banner, Toast, or Inline Slot live in real time.

### Automatic Vision `DESIGN.md`

- In **Mobile Studio → Brand Design**, upload 3–5 screenshots of your app (or import them via App Store Lookup using your Bundle ID).
- Cypien Vision automatically extracts your exact color palette, typography, spacing, border radii, and component tokens into a managed `DESIGN.md` (`READY` in ~20–30s).
- Every GenUI layer generated for your app automatically follows your `DESIGN.md` so overlays and inline slots look 100% native to your brand.

---

## 6. Remote Control, Kill-Switch & Diagnostics (Zero App-Store Update)

Manage live production mobile apps from **Dashboard → Settings → Platforms → Remote Control** — changes propagate via `GET /sdk/v1/config` (ETag cached, 60s TTL) with **no App Store or Google Play release required**:

- **Global Kill-Switch (`sdkEnabled`):** Instantly disable all SDK activity if needed.
- **Per-Module Toggles:** Independently toggle `tracking`, `experiments`, `recommendations`, `inAppGenUi`, and `studioPairing`.
- **Version Blocking:** Block buggy `disabledSdkVersions` or `disabledAppVersions` remotely.
- **Performance Tuning:** Adjust `flushIntervalSec`, `maxBatchSize`, `sampleRate`, and `inAppCooldownSec`.
- **OTA WebView Bridge Override:** Deploy emergency JS patches to hybrid WebViews.
- **Remote Diagnostics (`POST /sdk/v1/diagnostics`):** Rate-limited (20/min/device), automatically **PII-scrubbed** (emails, tokens, JWTs, phone/card digits redacted) diagnostic feed viewable directly in **Settings → Platforms → Diagnostics**.
