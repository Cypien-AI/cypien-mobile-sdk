# ── Cypien SDK — ProGuard / R8 rules ─────────────────────────────────────────
#
# Include this file in your app's build.gradle:
#   buildTypes {
#     release {
#       proguardFiles getDefaultProguardFile('proguard-android-optimize.txt'),
#                    'proguard-rules.pro',
#                    '../cypien-sdk-android/proguard-rules.pro'
#     }
#   }

# ── Keep entire SDK public surface ────────────────────────────────────────────

# Public singleton + companion methods called by the host app
-keep class io.cypien.sdk.core.CypienSDK { *; }
-keep class io.cypien.sdk.core.CypienSDK$* { *; }          # companion / nested

# Config and settings — passed by value across module boundary
-keep class io.cypien.sdk.core.CypienConfig { *; }
-keep class io.cypien.sdk.core.CypienWorkspaceSettings { *; }
-keep class io.cypien.sdk.core.CypienWorkspacePageSettings { *; }
-keep class io.cypien.sdk.core.CypienWorkspaceConversionSettings { *; }
-keep class io.cypien.sdk.core.CypienPageRule { *; }
-keep class io.cypien.sdk.core.CypienFormRule { *; }
-keep class io.cypien.sdk.core.CypienConversionRule { *; }

# Item model used in e-commerce API calls
-keep class io.cypien.sdk.core.CypienItem { *; }

# All enums — names are used in JSON payloads and map keys
-keepnames enum io.cypien.sdk.core.** { *; }
-keep enum io.cypien.sdk.core.** { *; }

# ── Keep data models (serialised as JSON via org.json) ────────────────────────

-keep class io.cypien.sdk.core.CypienScreenTrack { *; }
-keep class io.cypien.sdk.core.CypienUserSession { *; }
-keep class io.cypien.sdk.core.CypienTouchTrack { *; }
-keep class io.cypien.sdk.core.CypienScrollTrack { *; }
-keep class io.cypien.sdk.core.CypienScrollMilestones { *; }
-keep class io.cypien.sdk.core.CypienDeviceTrack { *; }
-keep class io.cypien.sdk.core.CypienSegmentData { *; }
-keep class io.cypien.sdk.core.CypienPatternData { *; }

# ── Keep internal managers that are referenced by name ───────────────────────

# AppLifecycleObserver registered via ProcessLifecycleOwner
-keep class io.cypien.sdk.core.AppLifecycleObserver { *; }

# WorkManager worker — instantiated by class name via reflection
-keep class io.cypien.sdk.emitters.EmitWorker { *; }
-keep class io.cypien.sdk.emitters.EmitWorker$* { *; }

# ── WorkManager ───────────────────────────────────────────────────────────────
-keep class androidx.work.** { *; }
-dontwarn androidx.work.**

# ── EncryptedSharedPreferences ────────────────────────────────────────────────
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**

# ── Lifecycle ─────────────────────────────────────────────────────────────────
-keep class androidx.lifecycle.** { *; }
-dontwarn androidx.lifecycle.**

# ── OkHttp (optional — only when autoInterceptNetwork = true) ─────────────────
-dontwarn okhttp3.**
-dontwarn okio.**
-keep class okhttp3.** { *; }
-keep interface okhttp3.** { *; }

# ── Kotlin stdlib / coroutines ────────────────────────────────────────────────
-dontwarn kotlin.**
-keepclassmembers class **$WhenMappings {
    <fields>;
}
-keepclassmembers class kotlin.Metadata {
    public <methods>;
}

# ── Prevent stripping Kotlin @JvmStatic and companion objects ────────────────
-keepclassmembers class * {
    @kotlin.jvm.JvmStatic <methods>;
    @kotlin.jvm.JvmField <fields>;
}

# ── org.json (used for session and UTM serialisation) ────────────────────────
-keep class org.json.** { *; }
-dontwarn org.json.**

# ── Remove logging in release builds ─────────────────────────────────────────
-assumenosideeffects class android.util.Log {
    public static int v(...);
    public static int d(...);
    public static int i(...);
}
