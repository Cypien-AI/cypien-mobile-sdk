# Cypien Mobile SDK - Integration Test Guide

> Comprehensive end-to-end testing guide for validating Cypien Mobile SDK integration.

---

## Pre-requisites

### Workspace Setup (Workspace 66)

Before testing, ensure the following workspace configuration is in place:

| Setting | Value | Description |
|---------|-------|-------------|
| Workspace ID | `66` | Test workspace identifier |
| Endpoint URL | `https://client-watch.cypien.ai` | Production tracking endpoint |
| API Key | `cyp_test_...` | Contact Cypien team for test API key |

### Test Environment

- **iOS**: Xcode 15.0+, iOS 14.0+ Simulator or Device
- **Android**: Android Studio Hedgehog+, API 21+ Emulator or Device
- **Network**: Stable internet connection for real-time event validation

### Dashboard Access

Ensure you have access to the Cypien Dashboard to verify:
- Real-time event stream
- User session data
- Interest assignment
- A/B test assignments

---

## iOS Test Steps

### 1. Xcode Project Setup

```swift
// 1. Add package dependency
// File → Add Package Dependencies
// URL: https://github.com/cypien/cypien-mobile-sdk

// 2. AppDelegate.swift or @main App
import CypienSDK

@main
struct TestApp: App {
    init() {
        CypienSDK.shared.initialize(config: CypienConfig(
            workspaceId: "66",
            apiKey: "YOUR_TEST_API_KEY",
            debugMode: true  // Enable verbose logging
        ))
    }
}
```

### 2. Expected Logs

When running with `debugMode: true`, you should see logs like:

```
[CypienSDK] SDK initialized. workspaceId=66
[CypienSDK] Session started: sessionId=xxx
[InterestManager] Interest updated: sports_fans
[DeepLinkManager] Deep link received: ...
[Emitter] Events emitted: count=5
```

**To view logs:**
1. Open Xcode → Window → Devices and Simulators
2. Select your device/simulator
3. Click "Open Console" or use `os_log` filter in Console app

---

## Android Test Steps

### 1. Android Studio Setup

```kotlin
// build.gradle (app level)
dependencies {
    implementation("io.cypien:sdk-android:1.0.0")
}

// Application.kt
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienConfig

class TestApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        
        CypienSDK.initialize(
            this,
            CypienConfig(
                workspaceId = "66",
                apiKey = "YOUR_TEST_API_KEY",
                debugMode = true  // Enable verbose logging
            )
        )
    }
}
```

### 2. Expected Logs

With `debugMode: true`, check Logcat for:

```
D/CypienSDK: SDK initialized. workspaceId=66
D/CypienSDK: Session started: sessionId=xxx
D/InterestManager: Interest updated: sports_fans
D/DeepLinkManager: Deep link: ...
D/Emitter: Events emitted: count=5
```

**To view logs:**
1. Open Android Studio → Logcat
2. Filter by `tag:CypienSDK`

---

## Test Scenarios

### Scenario 1: SDK Initialization

**Purpose**: Verify SDK initializes correctly and establishes session

**Steps**:
1. Launch app with SDK initialized
2. Check logs for "SDK initialized" message
3. Verify session ID is generated

**Expected Results**:
| Check | Expected |
|-------|----------|
| Log output | `SDK initialized. workspaceId=66` |
| Session ID | Non-null, UUID format |
| Network call | Settings fetch to `/script/workspace/mobile-settings` |

**Validation Query** (PostgreSQL):
```sql
SELECT * FROM sessions 
WHERE workspace_id = 66 
ORDER BY session_start DESC 
LIMIT 1;
```

---

### Scenario 2: Screen Tracking

**Purpose**: Verify screen views are tracked correctly

**Steps**:
1. Navigate to different screens in the app
2. Call `trackScreen()` for each screen

**iOS:**
```swift
.onAppear {
    CypienSDK.shared.trackScreen("/products/nike-air-max")
}
```

**Android:**
```kotlin
override fun onResume() {
    super.onResume()
    CypienSDK.trackScreen("/products/nike-air-max")
}
```

**Expected Results**:
| Screen | Log Output | Dashboard View |
|--------|------------|----------------|
| Home | `trackScreen: /` | Session with page `/` |
| Product | `trackScreen: /products/...` | Product detail page |
| Cart | `trackScreen: /cart` | Cart page event |

**Validation Query**:
```sql
SELECT screen, COUNT(*) 
FROM sessions 
WHERE workspace_id = 66 
  AND session_start > NOW() - INTERVAL '1 hour'
GROUP BY screen;
```

---

### Scenario 3: Interest Assignment (UTM + Backend)

**Purpose**: Verify interest is assigned via UTM params and backend API

**Test Case A: UTM-based Assignment**

1. Open app with deep link:
   ```
   myapp://open?utm_source=facebook&utm_campaign=summer_sale
   ```

2. Handle deep link:
   ```swift
   // iOS
   CypienSDK.shared.handleDeepLink(url)
   
   // Android
   CypienSDK.handleDeepLink(uri)
   ```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Log | `UTM params stored: {utm_source: facebook}` |
| Interest | Assigned based on campaign rules |
| Session source | `PAID` (if gclid or cpc medium) |

**Test Case B: Backend-based Assignment**

1. Fresh install (no cached interest)
2. Initialize SDK
3. Wait for interest fetch

**Expected Results**:
```
[InterestManager] Fetching interest from server...
[InterestManager] Interest updated: tech_enthusiasts
```

---

### Scenario 4: Description Fetch

**Purpose**: Verify personalized content is fetched and delivered

**Steps**:
1. Navigate to product detail screen
2. Call `fetchDescription()`

**iOS:**
```swift
CypienSDK.shared.content.onContentReady(tag: "product_description") { result in
    if case .description(let text) = result {
        print("Cypien description: \(text)")
    }
}
CypienSDK.shared.content.fetchDescription(
    sku: "NIKE-001",
    tag: "product_description",
    category: "Shoes"
)
```

**Android:**
```kotlin
CypienSDK.content.onContentReady("product_description") { result ->
    if (result is CypienContentResult.Description) {
        println("Cypien description: ${result.text}")
    }
}
CypienSDK.content.fetchDescription("NIKE-001", "product_description", "Shoes")
```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Network call | `GET /api/v1/content/description` |
| Log | `Content fetched for tag: product_description` |
| Callback | Received within 2-3 seconds |

---

### Scenario 5: Dynamic Content

**Purpose**: Verify dynamic content rules are evaluated and actions triggered

**Steps**:
1. Set up dynamic content rule in Dashboard:
   - Condition: `screenContains = "product"`
   - Action: `show` with tag `promo_banner`

2. Navigate to product screen

**iOS:**
```swift
CypienSDK.shared.dynamicContent.onAction { action in
    switch action {
    case .show(let tag, let content):
        if tag == "promo_banner" {
            showBanner(content?.text)
        }
    default: break
    }
}
```

**Android:**
```kotlin
CypienSDK.dynamicContent.onAction { action ->
    when (action) {
        is CypienDynamicAction.Show -> {
            if (action.tag == "promo_banner") {
                showBanner(action.content?.text)
            }
        }
        else -> {}
    }
}
```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Log | `Dynamic content rule matched: promo_banner` |
| Callback | `CypienDynamicAction.Show` received |
| Content | Non-empty text or URL |

---

### Scenario 6: A/B Test Assignment

**Purpose**: Verify A/B test variant assignment and exposure tracking

**Prerequisites**: Create A/B test in Dashboard:
- Test ID: `test-checkout-variant`
- From: `50`% → To: `50`%
- Target: checkout screen

**Steps**:
1. Navigate to checkout screen
2. Check variant assignment
3. Track exposure

**iOS:**
```swift
// Check if user is in variant group
let isVariant = CypienSDK.shared.abTest.isInVariant(testUid: "test-checkout-variant")

// Get specific variant
let variant = CypienSDK.shared.abTest.getVariant(testUid: "test-checkout-variant")

// Track exposure
CypienSDK.shared.abTest.trackExposure(
    testUid: "test-checkout-variant",
    screen: "/checkout",
    sku: nil
)
```

**Android:**
```kotlin
// Check variant
val isVariant = CypienSDK.abTest.isInVariant("test-checkout-variant")
val variant = CypienSDK.abTest.getVariant("test-checkout-variant")

// Track exposure
CypienSDK.abTest.trackExposure("test-checkout-variant", "/checkout", null)
```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Variant | Either "control" or "variant" |
| Consistency | Same user always gets same variant |
| Exposure log | `AB test exposure: test-checkout-variant` |

---

### Scenario 7: Deep Link Handling

**Purpose**: Verify deep links are parsed and override rules applied

**Test Case A: UTM Parameter Extraction**

1. Open app with URL:
   ```
   https://shop.example.com/products/123?utm_source=email&utm_campaign=newsletter
   ```

2. Handle in app:
   ```swift
   // iOS - SceneDelegate
   func scene(_ scene: UIScene, openURLContexts: Set<UIOpenURLContext>) {
       if let url = openURLContexts.first?.url {
           CypienSDK.shared.handleDeepLink(url)
       }
   }
   ```

   ```kotlin
   // Android - Activity
   override fun onCreate(savedInstanceState: Bundle?) {
       super.onCreate(savedInstanceState)
       intent?.data?.let { uri ->
           CypienSDK.handleDeepLink(uri)
       }
   }
   ```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Log | `Deep link: https://shop.example.com/...` |
| UTM stored | `utm_source=email, utm_campaign=newsletter` |
| Session source | `ORGANIC` |

**Test Case B: Interest Override via Deep Link**

1. Configure override rule in Dashboard:
   - Type: `QUERY`
   - Key: `campaign`
   - Pattern: `vip_sale`
   - Interest override: `vip_customers`

2. Open deep link:
   ```
   myapp://open?campaign=vip_sale
   ```

**Expected Results**:
| Check | Expected |
|-------|----------|
| Log | `UTM override hit: uid=xxx type=QUERY` |
| Interest | `vip_customers` (30-day override) |
| Expiry | Set to 30 days from now |

---

## Troubleshooting

### Common Issues

| Issue | Solution |
|-------|----------|
| No events in dashboard | Check `debugMode` logs, verify workspaceId |
| Interest not updating | Clear app data, check 20-minute cache |
| Deep link not working | Verify URL scheme in Info.plist/AndroidManifest |
| A/B test not assigning | Check test is active, user qualifies |
| Content not loading | Verify content slot exists, SKU is correct |

### Debug Commands

**iOS - Clear UserDefaults:**
```swift
UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
```

**Android - Clear App Data:**
```bash
adb shell pm clear com.yourpackage.name
```

---

## Validation Checklist

Use this checklist after completing all test scenarios:

- [ ] SDK initializes without errors
- [ ] Session ID is generated
- [ ] Screen tracking shows in dashboard
- [ ] Interest is assigned (UTM or backend)
- [ ] Description fetch returns content
- [ ] Dynamic content actions trigger
- [ ] A/B test assigns consistently
- [ ] Deep links parse correctly
- [ ] Override rules apply correctly
- [ ] Events appear in real-time stream

---

## Support

For issues or questions:
- Email: sdk-support@cypien.ai
- Dashboard: https://dashboard.cypien.ai
- Documentation: https://docs.cypien.ai
