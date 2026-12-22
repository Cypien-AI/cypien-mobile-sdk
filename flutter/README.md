# Cypien SDK for Flutter (`cypien_sdk`)

Official Flutter plugin for **Cypien AI** — CRO, Personalization, Experiment V2, Native JSON Recommendations, GenUI In-App Messaging, and Zero-Upload Mobile Studio.

Wraps the native **iOS (`CypienSDK`)** and **Android (`ai.cypien:cypien-sdk`)** v2 SDKs over a lightweight platform channel with fail-closed consent, remote kill-switch & diagnostics, and full WebView bridge support.

## Installation

Add `cypien_sdk` to your `pubspec.yaml`:

```yaml
dependencies:
  cypien_sdk: ^2.0.1
```

Then run:

```bash
flutter pub get
```

## Quick Start

```dart
import 'package:cypien_sdk/cypien_sdk.dart';

await CypienSDK.initialize(
  workspaceId: 'YOUR_WORKSPACE_ID',
  apiKey: 'YOUR_MOBILE_SDK_API_KEY',
  debugMode: true,
);

// Grant tracking consent once user opts in
await CypienSDK.setTrackingConsent(true);

// Track screen views & custom events
await CypienSDK.trackScreen('HomeScreen', title: 'Home');
await CypienSDK.trackEvent('select_promotion', parameters: {
  'promotion_id': 'welcome_offer',
});
```

## Features

- **Fail-Closed Consent:** Events are held until explicit consent is granted.
- **Experiment V2:** Deterministic arm assignment with exposure tracking & QA overrides.
- **Native JSON Recommendations:** Fetch personalized product/campaign cards per `slotKey`.
- **GenUI In-App Messaging (5 Modes):** Popup, BottomSheet, Top Banner, Toast, and In-Feed `inline_slot`.
- **Zero-Upload Mobile Studio:** Pair via deep link (`cypien://studio?pair=<token>`) with privacy-safe auto-snap and live preview streaming.
- **Remote Kill-Switch & Diagnostics:** Disable modules or block broken app versions remotely from the Cypien Dashboard without shipping a store update.

## Documentation & Source

- Repository: https://github.com/Cypien-AI/cypien-mobile-sdk
- Issues: https://github.com/Cypien-AI/cypien-mobile-sdk/issues
- Website: https://cypien.ai
