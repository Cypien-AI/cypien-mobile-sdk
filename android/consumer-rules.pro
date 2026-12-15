# Cypien Android SDK v2 — Consumer ProGuard / R8 Rules
# Automatically inherited by host apps via consumerProguardFiles.

# Keep public SDK entry points and configuration models
-keep public class io.cypien.sdk.core.Cypien { public *; }
-keep public class io.cypien.sdk.core.CypienSDK { public *; }
-keep public class io.cypien.sdk.core.CypienConfig { public *; }
-keep public class io.cypien.sdk.core.CypienConfig$Builder { public *; }
-keep public interface io.cypien.sdk.core.CypienCallback { public *; }
-keep public class io.cypien.sdk.core.CypienCommerceAPI { public *; }
-keep public class io.cypien.sdk.core.CypienItem { public *; }
-keep public class io.cypien.sdk.webview.CypienWebViewBridge { public *; }

# Keep @JavascriptInterface methods used by WebView bridge
-keepclassmembers class io.cypien.sdk.webview.** {
    @android.webkit.JavascriptInterface <methods>;
}

# Keep WorkManager EmitWorker invoked by reflection
-keep class io.cypien.sdk.emitters.EmitWorker { *; }
-keep class io.cypien.sdk.core.CypienGeofenceReceiver { *; }
