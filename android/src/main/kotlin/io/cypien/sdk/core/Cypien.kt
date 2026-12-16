package io.cypien.sdk.core

import android.app.Application
import android.content.Context
import android.net.Uri
import android.webkit.WebView
import io.cypien.sdk.webview.CypienWebViewBridge

/**
 * 100% Java-compatible static facade for the Cypien Android SDK.
 *
 * ```java
 * CypienConfig config = new CypienConfig.Builder(66, "cyp_sdk_...")
 *     .setDebugMode(BuildConfig.DEBUG)
 *     .build();
 * Cypien.init(getApplicationContext(), config);
 * Cypien.setTrackingConsent(true);
 * Cypien.trackScreen("ProductDetail", "/products/SKU-123");
 * Cypien.attachWebView(webView);
 * ```
 */
object Cypien {

    @JvmStatic
    fun init(context: Context, config: CypienConfig) {
        val app = context.applicationContext as? Application
            ?: throw IllegalArgumentException("Cypien.init requires an Application-backed Context")
        CypienSDK.initialize(app, config)
    }

    @JvmStatic
    fun configure(context: Context, config: CypienConfig) = init(context, config)

    @JvmStatic
    fun setTrackingConsent(granted: Boolean) = CypienSDK.setTrackingConsent(granted)

    @JvmStatic
    fun setLocationConsent(granted: Boolean) = CypienSDK.setLocationConsent(granted)

    @JvmStatic
    fun isTelemetryEnabled(): Boolean = CypienSDK.isTelemetryEnabled

    @JvmStatic
    fun isInitialized(): Boolean = CypienSDK.isInitialized

    @JvmStatic
    @JvmOverloads
    fun trackScreen(
        screenName: String,
        path: String? = null,
        title: String? = null,
        params: Map<String, Any>? = null
    ) {
        if (path != null) {
            CypienSDK.trackScreenWithPath(screenName, path, title, params)
        } else {
            CypienSDK.trackScreen(screenName, title, params)
        }
    }

    @JvmStatic
    @JvmOverloads
    fun track(event: String, parameters: Map<String, Any>? = null) {
        CypienSDK.track(event, parameters)
    }

    @JvmStatic
    fun commerce(): CypienCommerceAPI = CypienSDK.commerce

    @JvmStatic
    fun experiments(): CypienExperimentsAPI = CypienSDK.experiments

    @JvmStatic
    fun recommendations(): CypienRecommendationsAPI = CypienSDK.recommendations

    @JvmStatic
    fun inApp(): CypienInAppAPI = CypienSDK.inApp

    @JvmStatic
    fun studio(): CypienStudioAPI = CypienSDK.studio

    @JvmStatic
    @JvmOverloads
    fun trackSearch(query: String, params: Map<String, Any>? = null) {
        CypienSDK.trackSearch(query, params)
    }

    @JvmStatic
    fun setUserId(userId: String) = CypienSDK.setUserId(userId)

    @JvmStatic
    fun setUserProperties(properties: Map<String, Any>) = CypienSDK.setUserProperties(properties)

    @JvmStatic
    fun resetUser() = CypienSDK.resetUser()

    @JvmStatic
    fun startNewSession() = CypienSDK.startNewSession()

    @JvmStatic
    fun optOut() = CypienSDK.optOut()

    @JvmStatic
    fun optIn() = CypienSDK.optIn()

    @JvmStatic
    fun deleteUserData() = CypienSDK.deleteUserData()

    @JvmStatic
    fun handleDeepLink(uri: Uri) = CypienSDK.handleDeepLink(uri)

    @JvmStatic
    fun attachWebView(webView: WebView) = CypienWebViewBridge.attach(webView)

    @JvmStatic
    fun detachWebView(webView: WebView) = CypienWebViewBridge.detach(webView)

    @JvmStatic
    fun getCurrentSessionId(): String? = CypienSDK.currentSessionId

    @JvmStatic
    fun getAnonymousId(): String? = CypienSDK.anonymousId

    @JvmStatic
    fun getCurrentUserId(): String? = CypienSDK.currentUserId

    @JvmStatic
    fun getCurrentInterest(callback: CypienCallback<String?>) {
        callback.onResult(CypienSDK.currentInterest)
    }
}
