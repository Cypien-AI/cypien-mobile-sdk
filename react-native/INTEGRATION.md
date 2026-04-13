# Cypien React Native SDK - Integration Guide

> React Native bridge for Cypien CRO Platform — personalized experiences, A/B testing, and analytics.

---

## Installation

### 1. NPM Install

```bash
npm install @cypien/react-native-sdk
# or
yarn add @cypien/react-native-sdk
```

---

## iOS Setup

### 2. Pod Install

After installing the npm package, install the native iOS dependencies:

```bash
cd ios
pod install
cd ..
```

### 3. Swift Package Manager (if needed)

The SDK uses native iOS modules. Ensure your `Podfile` supports Swift:

```ruby
# Podfile
platform :ios, '14.0'
use_frameworks! :linkage => :static

# ... rest of your Podfile
```

---

## Android Setup

### No Additional Setup Required

The Android SDK is automatically linked through autolinking. No manual configuration needed.

However, if you encounter issues, verify in your `android/settings.gradle`:

```gradle
// This should be automatic with React Native 0.60+
include ':@cypien_react-native-sdk'
project(':@cypien_react-native-sdk').projectDir = new File(rootProject.projectDir, '../node_modules/@cypien/react-native-sdk/android')
```

---

## Basic Usage

### Initialize the SDK

Call `initialize` once when your app starts, before any other SDK calls:

```typescript
// App.tsx or index.js
import { initialize } from '@cypien/react-native-sdk';

// Initialize with your workspace ID
initialize({
  workspaceId: 'YOUR_WORKSPACE_ID',
  apiKey: 'YOUR_API_KEY',  // Optional for now
  debugMode: __DEV__,      // Enable logs in development
});
```

### Track Screens

Track every screen view for accurate analytics:

```typescript
import { trackScreen } from '@cypien/react-native-sdk';

// In your screen component (React Navigation example)
useEffect(() => {
  const unsubscribe = navigation.addListener('focus', () => {
    trackScreen('/products/nike-air-max', 'Nike Air Max');
  });

  return unsubscribe;
}, [navigation]);
```

### Track Events

Send custom GA4-compatible events:

```typescript
import { track } from '@cypien/react-native-sdk';

// Track a custom event
track('product_like', {
  item_id: 'NIKE-001',
  item_name: 'Nike Air Max',
});
```

### User Management

```typescript
import { setUserId, setUserProperties, resetUser } from '@cypien/react-native-sdk';

// After user login
setUserId('user-12345');

// Set user properties
setUserProperties({
  membership: 'premium',
  country: 'US',
});

// After user logout
resetUser();
```

---

## E-Commerce Tracking

### View Item

```typescript
import { commerce } from '@cypien/react-native-sdk';

commerce.trackViewItem(
  {
    itemId: 'SKU-123',
    itemName: 'Product Name',
    itemCategory: 'Shoes',
    price: 99.99,
  },
  'USD'
);
```

### Add to Cart

```typescript
import { commerce } from '@cypien/react-native-sdk';

commerce.trackAddToCart(
  {
    itemId: 'SKU-123',
    itemName: 'Product Name',
    price: 99.99,
    quantity: 2,
  },
  'USD',
  199.98
);
```

### Purchase

```typescript
import { commerce } from '@cypien/react-native-sdk';

commerce.trackPurchase(
  'ORDER-12345',
  [
    { itemId: 'SKU-123', itemName: 'Product 1', price: 99.99, quantity: 1 },
    { itemId: 'SKU-456', itemName: 'Product 2', price: 49.99, quantity: 2 },
  ],
  'USD',
  199.97,
  {
    tax: 16.00,
    shipping: 10.00,
    coupon: 'SUMMER2024',
  }
);
```

---

## Content Personalization

### Fetch Personalized Description

```typescript
import { content, onContentReady } from '@cypien/react-native-sdk';
import { useEffect, useState } from 'react';

function ProductDetail({ product }) {
  const [description, setDescription] = useState(product.description);

  useEffect(() => {
    // Listen for content
    const unsubscribe = onContentReady((result) => {
      if (result.type === 'description' && result.text) {
        setDescription(result.text);
      }
    });

    // Fetch content for this product
    content.fetchDescription({
      sku: product.sku,
      tag: 'product_description',
      category: product.category,
    });

    return unsubscribe;
  }, [product.sku]);

  return <Text>{description}</Text>;
}
```

### Fetch Dynamic Image

```typescript
import { content, onContentReady } from '@cypien/react-native-sdk';

useEffect(() => {
  const unsubscribe = onContentReady((result) => {
    if (result.type === 'image' && result.imageUrl) {
      setImageUrl(result.imageUrl);
    }
  });

  content.fetchImage({ tag: 'product_main_image' });

  return unsubscribe;
}, []);
```

---

## A/B Testing

### Check Variant Assignment

```typescript
import { abTest } from '@cypien/react-native-sdk';

// In your component
const [isVariant, setIsVariant] = useState<boolean | null>(null);

useEffect(() => {
  abTest.isInVariant('test-checkout-variant').then(setIsVariant);
}, []);

// Render different UI based on variant
if (isVariant === true) {
  return <VariantCheckout />;
} else if (isVariant === false) {
  return <ControlCheckout />;
} else {
  return <Loading />;
}
```

### Track Exposure

```typescript
import { abTest } from '@cypien/react-native-sdk';

// When user sees the test variation
abTest.evaluate('/checkout');
```

---

## Deep Link Setup

### iOS Configuration

#### Info.plist

Add your URL scheme to `Info.plist`:

```xml
<key>CFBundleURLTypes</key>
<array>
  <dict>
    <key>CFBundleURLName</key>
    <string>com.yourapp</string>
    <key>CFBundleURLSchemes</key>
    <array>
      <string>yourapp</string>
    </array>
  </dict>
</array>
```

#### Universal Links (Associated Domains)

Add to `Info.plist`:

```xml
<key>com.apple.developer.associated-domains</key>
<array>
  <string>applinks:yourdomain.com</string>
</array>
```

#### Handle Deep Links

Using React Navigation:

```typescript
// App.tsx
import { handleDeepLink } from '@cypien/react-native-sdk';
import { Linking } from 'react-native';

useEffect(() => {
  // Handle deep links when app is closed
  Linking.getInitialURL().then((url) => {
    if (url) handleDeepLink(url);
  });

  // Handle deep links when app is open
  const subscription = Linking.addEventListener('url', ({ url }) => {
    handleDeepLink(url);
  });

  return () => subscription.remove();
}, []);
```

### Android Configuration

#### AndroidManifest.xml

Add intent filter to your MainActivity:

```xml
<activity
  android:name=".MainActivity"
  android:launchMode="singleTask">
  
  <!-- Existing intent filters -->
  
  <!-- Deep link intent filter -->
  <intent-filter>
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="yourapp" />
  </intent-filter>
  
  <!-- Universal link / App Link -->
  <intent-filter android:autoVerify="true">
    <action android:name="android.intent.action.VIEW" />
    <category android:name="android.intent.category.DEFAULT" />
    <category android:name="android.intent.category.BROWSABLE" />
    <data android:scheme="https" 
          android:host="yourdomain.com" />
  </intent-filter>
</activity>
```

#### Handle Deep Links

Same as iOS - use React Navigation's Linking API.

---

## GDPR Compliance

### Opt Out (Stop Tracking)

```typescript
import { optOut } from '@cypien/react-native-sdk';

// Call when user declines tracking consent
optOut();
```

**Effects:**
- All tracking stops immediately
- Persisted across app restarts
- No events sent to backend

### Opt In (Resume Tracking)

```typescript
import { optIn } from '@cypien/react-native-sdk';

// Call when user provides tracking consent
optIn();
```

### Delete User Data (Right to Erasure)

```typescript
import { deleteUserData } from '@cypien/react-native-sdk';

// GDPR Article 17 - Right to be forgotten
deleteUserData();
```

**Effects:**
- Deletes all locally stored data
- Calls `optOut()` automatically
- Generates new anonymous user ID
- Clears: user properties, session data, interest cache, A/B test assignments

### Check Opt-Out Status

```typescript
import { NativeModules } from 'react-native';

// Check if user has opted out
const isOptedOut = await NativeModules.CypienSDK.isOptedOut();
```

---

## Advanced Usage

### Dynamic Content Actions

```typescript
import { onDynamicAction } from '@cypien/react-native-sdk';

useEffect(() => {
  const unsubscribe = onDynamicAction((action) => {
    switch (action.type) {
      case 'show':
        if (action.tag === 'promo_banner') {
          showPromoBanner(action.content);
        }
        break;
      case 'hide':
        if (action.tag === 'promo_banner') {
          hidePromoBanner();
        }
        break;
      case 'replace':
        if (action.tag === 'hero_image' && action.content?.url) {
          setHeroImage(action.content.url);
        }
        break;
    }
  });

  return unsubscribe;
}, []);
```

### Trigger Events (Popups, Banners)

```typescript
import { onTrigger } from '@cypien/react-native-sdk';

useEffect(() => {
  const unsubscribe = onTrigger((trigger) => {
    switch (trigger.type) {
      case 'popup':
        showPopup({
          title: trigger.content.title,
          body: trigger.content.body,
          ctaText: trigger.content.ctaText,
          ctaLink: trigger.content.ctaLink,
        });
        break;
      case 'banner':
        showBanner(trigger.content);
        break;
      case 'bottomSheet':
        showBottomSheet(trigger.content);
        break;
    }
  });

  return unsubscribe;
}, []);
```

### Interest Detection

```typescript
import { interestDetect, getCurrentInterest } from '@cypien/react-native-sdk';

// Manual interest detection
interestDetect({
  source: 'facebook',
  userType: 'new_user',
  trigger: 'first_visit',
});

// Get current interest
const interest = await getCurrentInterest();
console.log('User interest:', interest); // e.g., "sports_fans"
```

---

## Troubleshooting

### Common Issues

| Issue | Solution |
|-------|----------|
| `Native module not found` | Run `pod install` (iOS) or rebuild Android |
| Events not appearing | Check `debugMode` logs, verify workspaceId |
| Deep links not working | Verify URL scheme in Info.plist/AndroidManifest |
| A/B test not working | Ensure test is active in dashboard |
| Content not loading | Check SKU matches products in dashboard |

### Debug Mode

Enable debug logging:

```typescript
initialize({
  workspaceId: 'YOUR_WORKSPACE_ID',
  debugMode: true,  // Shows all SDK logs
});
```

**iOS Logs:**
- Xcode → Window → Devices and Simulators → Open Console
- Filter: `CypienSDK`

**Android Logs:**
- Android Studio → Logcat
- Filter: `tag:CypienSDK`

---

## API Reference

See [types.ts](./src/types.ts) for complete TypeScript definitions.

---

## Support

- Documentation: https://docs.cypien.ai
- Support: sdk-support@cypien.ai
- Dashboard: https://dashboard.cypien.ai
