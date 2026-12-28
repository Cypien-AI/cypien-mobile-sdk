# Android Integration Guide (Java)

> **Türkçe versiyon:** [Android Java Entegrasyon Rehberi (TR)](../tr/android-java.md)  
> **Using Kotlin?** See the [Android Kotlin Guide](android-kotlin.md).

The Cypien Android SDK (`ai.cypien:cypien-sdk:2.0.1`) ships with a **100% Java-compatible static facade (`io.cypien.sdk.core.Cypien`)**, `CypienConfig.Builder`, `@JvmStatic` / `@JvmOverloads` methods, and `CypienCallback<T>` — no Kotlin code is required in your app.

**Minimum requirements:** Android API 21+ (`minSdk 21`), `compileSdk 34+`, Java 11+.

---

## 1. Installation (Maven Central)

In `app/build.gradle`:

```groovy
dependencies {
    implementation 'ai.cypien:cypien-sdk:2.0.1'
}
```

---

## 2. Deep Link Registration (`AndroidManifest.xml`)

Add the intent filter to your main `Activity`:

```xml
<activity
    android:name=".MainActivity"
    android:exported="true"
    android:launchMode="singleTask">

    <intent-filter>
        <action android:name="android.intent.action.MAIN" />
        <category android:name="android.intent.category.LAUNCHER" />
    </intent-filter>

    <intent-filter>
        <action android:name="android.intent.action.VIEW" />
        <category android:name="android.intent.category.DEFAULT" />
        <category android:name="android.intent.category.BROWSABLE" />
        <data android:scheme="myshop" android:host="cypien-studio" />
        <data android:scheme="myshop" android:host="studio" />
    </intent-filter>
</activity>
```

---

## 3. Initialization (`Application` + `MainActivity`)

```java
import android.app.Application;
import io.cypien.sdk.core.Cypien;
import io.cypien.sdk.core.CypienConfig;

public class MyShopApplication extends Application {
    @Override
    public void onCreate() {
        super.onCreate();
        CypienConfig config = new CypienConfig.Builder(YOUR_WORKSPACE_ID, "YOUR_SDK_API_KEY")
            .setDebugMode(BuildConfig.DEBUG)
            .build();
        Cypien.init(getApplicationContext(), config);

        // Call once your user grants tracking consent:
        Cypien.setTrackingConsent(true);
    }
}
```

In `MainActivity.java`:

```java
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import androidx.appcompat.app.AppCompatActivity;
import io.cypien.sdk.core.Cypien;

public class MainActivity extends AppCompatActivity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        handleIncomingIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIncomingIntent(intent);
    }

    private void handleIncomingIntent(Intent intent) {
        if (intent != null && intent.getData() != null) {
            Uri uri = intent.getData();
            Cypien.handleDeepLink(uri);
        }
    }
}
```

---

## 4. Tracking Events, Users & E-Commerce

```java
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import io.cypien.sdk.core.Cypien;
import io.cypien.sdk.core.CypienItem;

// Screen view
Cypien.trackScreen("ProductDetail", "/products/SKU-1042", "Air Runner Pro");

// Custom event
Map<String, Object> params = new HashMap<>();
params.put("source", "home_banner");
Cypien.track("promo_clicked", params);

// Identify user
Cypien.setUserId("user_48291");
Map<String, Object> userProps = new HashMap<>();
userProps.put("tier", "gold");
Cypien.setUserProperties(userProps);

// E-Commerce
CypienItem item = new CypienItem(
    "SKU-1042",
    "Air Runner Pro",
    2499.90,
    1,
    "Shoes",
    "MyShop"
);
Cypien.commerce().trackViewItem(item, "TRY", 2499.90);
Cypien.commerce().trackAddToCart(item, "TRY", 2499.90);
Cypien.commerce().trackPurchase("ORD-99102", Collections.singletonList(item), "TRY", 2499.90);
```

---

## 5. GenUI Inline Slot Listener (Java)

```java
import android.webkit.WebView;
import android.view.View;
import io.cypien.sdk.core.Cypien;
import io.cypien.sdk.inapp.CypienInAppMessage;
import io.cypien.sdk.inapp.CypienInAppPresenter;

private final CypienInAppPresenter.InlinePreviewListener inlineListener =
    (slotKey, message) -> runOnUiThread(() -> renderInlineSlot(message));

@Override
protected void onStart() {
    super.onStart();
    Cypien.inApp().registerInlinePreviewListener("home_reco", inlineListener);
    renderInlineSlot(Cypien.inApp().messageForSlot("home_reco"));
}

@Override
protected void onStop() {
    super.onStop();
    Cypien.inApp().unregisterInlinePreviewListener("home_reco", inlineListener);
}

private void renderInlineSlot(CypienInAppMessage message) {
    if (message != null) {
        inlineWebView.setVisibility(View.VISIBLE);
        inlineWebView.loadDataWithBaseURL(null, message.getHtml(), "text/html", "UTF-8", null);
        defaultNativeContainer.setVisibility(View.GONE);
    } else {
        inlineWebView.setVisibility(View.GONE);
        defaultNativeContainer.setVisibility(View.VISIBLE);
    }
}
```

---

## 6. WebView Hybrid Bridge & Privacy (Java)

```java
// Attach native WebView for hybrid apps
Cypien.attachWebView(myWebView);

// Consent & GDPR
Cypien.setTrackingConsent(true);
Cypien.setLocationConsent(false);
Cypien.optOut();
Cypien.deleteUserData();
```
