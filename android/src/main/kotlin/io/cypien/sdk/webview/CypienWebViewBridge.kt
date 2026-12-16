package io.cypien.sdk.webview

import android.annotation.SuppressLint
import android.webkit.JavascriptInterface
import android.webkit.WebView
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.trackers.DeviceTracker
import org.json.JSONObject

/**
 * Bridges native Android SDK identity, session, and consent state into an Android [WebView]
 * so `cro.js` running inside the WebView shares `anonymousId`, `sessionId`, `userId`,
 * `trackingConsent`, and `platform = "webview_android"` without splitting sessions.
 */
object CypienWebViewBridge {

    const val JS_INTERFACE_NAME = "CypienAndroid"
    const val PROTOCOL_VERSION = 1
    const val SDK_VERSION = "2.0.0"

    /** Returns the JSON payload exposed as `window.__cypienNativeBridge`. */
    @JvmStatic
    fun buildBridgePayload(): JSONObject {
        val ctx = CypienSDK.application
        val device = ctx?.let { DeviceTracker.payloadDict(it) } ?: emptyMap()
        return JSONObject().apply {
            put("protocol", PROTOCOL_VERSION)
            put("platform", "webview_android")
            put("anonymousId", CypienSDK.anonymousId ?: "")
            put("sessionId", CypienSDK.currentSessionId ?: "")
            CypienSDK.currentUserId?.takeIf { it.isNotEmpty() }?.let { put("userId", it) }
            put("trackingConsent", CypienSDK.trackingConsentGranted && !CypienSDK.isOptedOut)
            put("appVersion", device["app_version"]?.toString() ?: "unknown")
            put("sdkVersion", SDK_VERSION)
            put("apiKey", CypienSDK.config?.apiKey ?: "")
        }
    }

    /** Builds the JavaScript snippet that defines `window.__cypienNativeBridge`. */
    @JvmStatic
    fun buildInjectedScript(): String {
        val json = buildBridgePayload().toString()
        return """
            (function() {
              try {
                window.__cypienNativeBridge = Object.freeze($json);
              } catch (e) {}
            })();
        """.trimIndent()
    }

    /**
     * Attaches the Cypien bridge to an Android [WebView]:
     * 1. Registers the `@JavascriptInterface` named `"CypienAndroid"`.
     * 2. Evaluates `window.__cypienNativeBridge` immediately (and exposes `getBridgePayload()`
     *    so `cro.js` can read fresh state on any subsequent navigation).
     */
    @SuppressLint("JavascriptInterface")
    @JvmStatic
    fun attach(webView: WebView) {
        webView.removeJavascriptInterface(JS_INTERFACE_NAME)
        webView.addJavascriptInterface(AndroidBridgeInterface(), JS_INTERFACE_NAME)
        inject(webView)
        CypienSDK.log("[WebViewBridge] Attached to WebView (platform=webview_android)")
    }

    /** Re-injects `window.__cypienNativeBridge` (e.g. from `WebViewClient.onPageStarted`). */
    @JvmStatic
    fun inject(webView: WebView) {
        val script = buildInjectedScript()
        webView.post {
            webView.evaluateJavascript(script, null)
        }
    }

    /** Detaches the `"CypienAndroid"` JavaScript interface from a [WebView]. */
    @JvmStatic
    fun detach(webView: WebView) {
        webView.removeJavascriptInterface(JS_INTERFACE_NAME)
    }

    internal class AndroidBridgeInterface {
        @JavascriptInterface
        fun getBridgePayload(): String = buildBridgePayload().toString()

        @JavascriptInterface
        fun setTrackingConsent(granted: Boolean) {
            CypienSDK.setTrackingConsent(granted)
        }

        @JavascriptInterface
        fun setLocationConsent(granted: Boolean) {
            CypienSDK.setLocationConsent(granted)
        }

        @JavascriptInterface
        fun setUserId(userId: String?) {
            if (!userId.isNullOrBlank()) {
                CypienSDK.setUserId(userId)
            }
        }

        @JavascriptInterface
        fun resetUser() {
            CypienSDK.resetUser()
        }

        @JavascriptInterface
        fun postMessage(rawJson: String?) {
            if (rawJson.isNullOrBlank()) return
            runCatching {
                val json = JSONObject(rawJson)
                val action = json.optString("type", json.optString("action", ""))
                when (action) {
                    "setTrackingConsent" -> {
                        val granted = when {
                            json.has("granted") -> json.optBoolean("granted", false)
                            json.has("trackingConsent") -> json.optBoolean("trackingConsent", false)
                            else -> return
                        }
                        CypienSDK.setTrackingConsent(granted)
                    }
                    "setLocationConsent" -> {
                        if (json.has("granted")) {
                            CypienSDK.setLocationConsent(json.optBoolean("granted", false))
                        }
                    }
                    "setUserId" -> {
                        val userId = json.optString("userId", "")
                        if (userId.isNotEmpty()) CypienSDK.setUserId(userId)
                    }
                    "resetUser" -> CypienSDK.resetUser()
                }
            }
        }
    }
}
