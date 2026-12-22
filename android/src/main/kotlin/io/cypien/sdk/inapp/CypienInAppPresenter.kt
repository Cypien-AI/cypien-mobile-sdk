package io.cypien.sdk.inapp

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.LinearLayout
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Fetches `/sdk/v1/in-app/manifest` and renders GenUI in-app messages across
 * `POPUP`, `BOTTOM_SHEET`, `BANNER`, `TOAST`, and `INLINE_SLOT`.
 */
class CypienInAppPresenter(
    private val workspaceId: String,
    private val apiKey: String = "",
    baseURL: String,
    private val activityProvider: () -> Activity?,
    private val eventEmitter: (String, Map<String, Any>) -> Unit,
    prefs: SharedPreferences? = null,
    private val urlOpener: ((Activity, String) -> Unit)? = null,
    private val httpFetcher: ((String, Map<String, String>) -> Pair<Int, String>?)? = null,
    private val isEnabledProvider: () -> Boolean = { true },
    private val cooldownSecProvider: () -> Double = { 0.0 },
    private val bridgeOverrideJsProvider: () -> String? = { null },
    private val diagnostics: io.cypien.sdk.core.CypienDiagnostics? = null,
    private val nowMs: () -> Long = System::currentTimeMillis
) {
    fun interface InlinePreviewListener {
        fun onInlinePreviewChanged(slotKey: String, message: CypienInAppMessage?)
    }

    val frequencyStore: CypienInAppFrequencyStore = CypienInAppFrequencyStore(prefs)
    private val resolvedBaseURL: String = deriveBaseURL(baseURL)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val cooldownLock = Any()
    private val inlineLock = Any()
    private var lastGlobalShownAtMs: Long? = null

    @Volatile
    private var cachedMessages: List<CypienInAppMessage> = emptyList()

    private val activeInlinePreviews = LinkedHashMap<String, CypienInAppMessage>()
    private val inlineListeners = LinkedHashMap<String, MutableSet<InlinePreviewListener>>()

    private var activeDialog: Dialog? = null
    private var activeWebView: WebView? = null
    private var activeMessage: CypienInAppMessage? = null
    private var toastDismissRunnable: Runnable? = null

    fun manifestUrl(): String {
        val sb = StringBuilder(resolvedBaseURL).append(MANIFEST_PATH).append("?platform=android")
        if (workspaceId.isNotEmpty()) {
            sb.append("&workspaceId=").append(URLEncoder.encode(workspaceId, "UTF-8"))
        }
        return sb.toString()
    }

    suspend fun refreshManifest(): List<CypienInAppMessage> = withContext(Dispatchers.IO) {
        if (!isEnabledProvider()) return@withContext emptyList()
        val url = manifestUrl()
        val headers = LinkedHashMap<String, String>()
        headers["Accept"] = "application/json"
        if (apiKey.isNotEmpty()) {
            headers["X-Cypien-Api-Key"] = apiKey
        }
        val result = httpFetcher?.invoke(url, headers) ?: defaultGet(url, headers)
        if (result == null || result.first !in 200..299) {
            diagnostics?.report(
                module = "inAppGenUi",
                severity = io.cypien.sdk.core.CypienDiagnosticSeverity.WARN,
                errorCode = "INAPP_MANIFEST_HTTP_${result?.first ?: 0}",
                message = "In-App manifest fetch failed (status=${result?.first ?: 0})"
            )
            return@withContext cachedMessages
        }
        return@withContext try {
            val parsed = CypienInAppMessage.parseManifest(result.second)
            cachedMessages = parsed
            parsed
        } catch (err: Throwable) {
            diagnostics?.report(
                module = "inAppGenUi",
                severity = io.cypien.sdk.core.CypienDiagnosticSeverity.ERROR,
                errorCode = "INAPP_MANIFEST_DECODE_ERROR",
                message = "Failed to decode In-App manifest JSON: ${err.message ?: err.javaClass.simpleName}"
            )
            cachedMessages
        }
    }

    fun cachedMessages(): List<CypienInAppMessage> = cachedMessages

    fun setMessages(messages: List<CypienInAppMessage>) {
        cachedMessages = messages
    }

    fun messageForSlot(slotKey: String): CypienInAppMessage? {
        val trimmed = slotKey.trim()
        if (trimmed.isEmpty()) return null
        val preview = synchronized(inlineLock) {
            activeInlinePreviews[trimmed] ?: activeInlinePreviews[WILDCARD_SLOT_KEY]
        }
        if (preview != null) return preview
        return cachedMessages.firstOrNull { it.slotKey == trimmed }
    }

    fun registerInlinePreviewListener(slotKey: String, listener: InlinePreviewListener) {
        val trimmed = slotKey.trim()
        if (trimmed.isEmpty()) return
        val existing: CypienInAppMessage? = synchronized(inlineLock) {
            inlineListeners.getOrPut(trimmed) { LinkedHashSet() }.add(listener)
            activeInlinePreviews[trimmed] ?: activeInlinePreviews[WILDCARD_SLOT_KEY]
        }
        if (existing != null) {
            dispatchInlineNotification(listOf(trimmed to listOf(listener)), existing)
            try {
                mainHandler.post {
                    val active = activeMessage
                    if (active != null && active.presentation == CypienInAppPresentation.INLINE_SLOT &&
                        (active.slotKey == trimmed || active.slotKey == null)
                    ) {
                        dismissOnMainThread(emitCloseEvent = false)
                    }
                }
            } catch (_: Throwable) {
                // Ignore in headless unit tests
            }
        }
    }

    fun unregisterInlinePreviewListener(slotKey: String, listener: InlinePreviewListener) {
        val trimmed = slotKey.trim()
        if (trimmed.isEmpty()) return
        synchronized(inlineLock) {
            val set = inlineListeners[trimmed] ?: return
            set.remove(listener)
            if (set.isEmpty()) {
                inlineListeners.remove(trimmed)
            }
        }
    }

    @JvmOverloads
    fun hasMountedInlineSlot(slotKey: String? = null): Boolean {
        val trimmed = slotKey?.trim().orEmpty()
        return synchronized(inlineLock) {
            if (trimmed.isEmpty() || trimmed == WILDCARD_SLOT_KEY) {
                inlineListeners.values.any { it.isNotEmpty() }
            } else {
                inlineListeners[trimmed]?.isNotEmpty() == true
            }
        }
    }

    fun activeInlinePreviewsSnapshot(): Map<String, CypienInAppMessage> = synchronized(inlineLock) {
        LinkedHashMap(activeInlinePreviews)
    }

    @JvmOverloads
    fun clearInlinePreview(slotKey: String? = null) {
        val trimmed = slotKey?.trim().orEmpty()
        val targets: List<Pair<String, List<InlinePreviewListener>>> = synchronized(inlineLock) {
            if (trimmed.isEmpty()) {
                activeInlinePreviews.clear()
                inlineListeners.map { (k, v) -> k to v.toList() }
            } else {
                activeInlinePreviews.remove(trimmed)
                activeInlinePreviews.remove(WILDCARD_SLOT_KEY)
                inlineListeners[trimmed]?.let { listOf(trimmed to it.toList()) } ?: emptyList()
            }
        }
        if (targets.isNotEmpty()) {
            dispatchInlineNotification(targets, null)
        }
    }

    private fun dispatchInlineNotification(
        targets: List<Pair<String, List<InlinePreviewListener>>>,
        message: CypienInAppMessage?
    ) {
        val deliver = {
            for ((key, listeners) in targets) {
                for (listener in listeners) {
                    listener.onInlinePreviewChanged(key, message)
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            deliver()
        } else {
            try {
                mainHandler.post { deliver() }
            } catch (_: Throwable) {
                deliver()
            }
        }
    }

    fun evaluateForScreen(screenName: String) {
        if (!isEnabledProvider()) return
        val candidate = cachedMessages.firstOrNull { msg ->
            msg.presentation != CypienInAppPresentation.INLINE_SLOT &&
                msg.matchesScreen(screenName) &&
                frequencyStore.canShow(msg)
        } ?: return
        present(candidate, ignoreFrequencyCap = false)
    }

    @JvmOverloads
    fun present(message: CypienInAppMessage, ignoreFrequencyCap: Boolean = false) {
        if (!isEnabledProvider()) return
        if (!ignoreFrequencyCap && !frequencyStore.canShow(message)) return

        if (!ignoreFrequencyCap) {
            val cooldownMs = (cooldownSecProvider() * 1000.0).toLong()
            if (cooldownMs > 0L) {
                val allowed = synchronized(cooldownLock) {
                    val current = nowMs()
                    val last = lastGlobalShownAtMs
                    if (last != null && (current - last) < cooldownMs) {
                        false
                    } else {
                        lastGlobalShownAtMs = current
                        true
                    }
                }
                if (!allowed) return
            }
            frequencyStore.recordImpression(message.layerUid)
        }
        emitImpression(message)

        if (message.presentation == CypienInAppPresentation.INLINE_SLOT) {
            val trimmedSlot = message.slotKey?.trim().orEmpty()
            val targetKey = if (trimmedSlot.isEmpty()) WILDCARD_SLOT_KEY else trimmedSlot
            val targets: List<Pair<String, List<InlinePreviewListener>>> = synchronized(inlineLock) {
                activeInlinePreviews[targetKey] = message
                if (targetKey == WILDCARD_SLOT_KEY) {
                    inlineListeners.map { (k, v) -> k to v.toList() }
                } else {
                    inlineListeners[targetKey]?.let { listOf(targetKey to it.toList()) } ?: emptyList()
                }
            }
            if (targets.isNotEmpty()) {
                dispatchInlineNotification(targets, message)
                dismiss(emitCloseEvent = false)
                return
            }
        }

        mainHandler.post {
            presentOnMainThread(message)
        }
    }

    @JvmOverloads
    fun presentPreview(
        html: String,
        presentation: CypienInAppPresentation = CypienInAppPresentation.POPUP,
        layerUid: String = "studio_preview",
        name: String = "Studio Preview",
        slotKey: String? = null
    ) {
        present(
            CypienInAppMessage(
                layerUid = layerUid,
                name = name,
                presentation = presentation,
                html = html,
                slotKey = slotKey
            ),
            ignoreFrequencyCap = true
        )
    }

    @JvmOverloads
    fun dismiss(emitCloseEvent: Boolean = false) {
        mainHandler.post {
            dismissOnMainThread(emitCloseEvent)
        }
    }

    fun reset() {
        cachedMessages = emptyList()
        synchronized(cooldownLock) { lastGlobalShownAtMs = null }
        clearInlinePreview(slotKey = null)
        frequencyStore.reset()
        dismiss(emitCloseEvent = false)
    }

    internal fun emitImpression(message: CypienInAppMessage) {
        eventEmitter(
            "cypien_content_impression",
            mapOf(
                "layer_uid" to message.layerUid,
                "layer_name" to message.name,
                "presentation" to message.presentation.wireValue
            )
        )
    }

    internal fun handleBridgeAction(message: CypienInAppMessage, type: String, value: String) {
        eventEmitter(
            "cypien_content_click",
            mapOf(
                "layer_uid" to message.layerUid,
                "layer_name" to message.name,
                "presentation" to message.presentation.wireValue,
                "action_type" to type,
                "action_value" to value
            )
        )
        val normalized = type.trim().lowercase()
        if ((normalized == "deep_link" || normalized == "deeplink" || normalized == "url" || normalized == "open_url") && value.isNotEmpty()) {
            mainHandler.post {
                val activity = activityProvider() ?: return@post
                if (urlOpener != null) {
                    urlOpener.invoke(activity, value)
                } else {
                    try {
                        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(value))
                        activity.startActivity(intent)
                    } catch (_: Throwable) {
                    }
                }
            }
        } else if (normalized == "close" || normalized == "dismiss") {
            dismiss(emitCloseEvent = false)
        }
    }

    internal fun handleBridgeClose(message: CypienInAppMessage) {
        eventEmitter(
            "cypien_content_close",
            mapOf(
                "layer_uid" to message.layerUid,
                "layer_name" to message.name,
                "presentation" to message.presentation.wireValue
            )
        )
        dismiss(emitCloseEvent = false)
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun presentOnMainThread(message: CypienInAppMessage) {
        dismissOnMainThread(emitCloseEvent = false)

        val activity = activityProvider() ?: return
        if (activity.isFinishing || activity.isDestroyed) return

        val density = activity.resources.displayMetrics.density
        val dialog = Dialog(activity)
        dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
        dialog.window?.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))

        val webView = WebView(activity).apply {
            setBackgroundColor(Color.TRANSPARENT)
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            webViewClient = object : WebViewClient() {
                @Suppress("DEPRECATION")
                override fun onReceivedError(
                    view: WebView?,
                    errorCode: Int,
                    description: String?,
                    failingUrl: String?
                ) {
                    diagnostics?.report(
                        module = "inAppGenUi",
                        severity = io.cypien.sdk.core.CypienDiagnosticSeverity.ERROR,
                        errorCode = "WEBVIEW_ERROR_$errorCode",
                        message = "GenUI WebView load failed: ${description ?: "unknown"}"
                    )
                }
            }
            addJavascriptInterface(GenUiJsBridge(message), JS_INTERFACE_NAME)
        }

        val wrappedHtml = wrapHtmlWithBridge(message.html, bridgeOverrideJsProvider())
        webView.loadDataWithBaseURL(null, wrappedHtml, "text/html", "UTF-8", null)

        when (message.presentation) {
            CypienInAppPresentation.POPUP, CypienInAppPresentation.INLINE_SLOT -> {
                val card = FrameLayout(activity).apply {
                    background = GradientDrawable().apply {
                        cornerRadius = 18f * density
                        setColor(Color.TRANSPARENT)
                    }
                    clipToOutline = true
                    addView(
                        webView,
                        FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            (320 * density).toInt()
                        )
                    )
                }
                dialog.setContentView(card)
                dialog.setCanceledOnTouchOutside(true)
                dialog.setOnCancelListener { handleBridgeClose(message) }
                dialog.window?.apply {
                    setGravity(Gravity.CENTER)
                    setLayout(
                        (activity.resources.displayMetrics.widthPixels * 0.90f).toInt(),
                        ViewGroup.LayoutParams.WRAP_CONTENT
                    )
                    addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                    setDimAmount(0.5f)
                }
            }

            CypienInAppPresentation.BOTTOM_SHEET -> {
                val sheet = FrameLayout(activity).apply {
                    background = GradientDrawable().apply {
                        cornerRadii = floatArrayOf(
                            20f * density, 20f * density,
                            20f * density, 20f * density,
                            0f, 0f, 0f, 0f
                        )
                        setColor(Color.TRANSPARENT)
                    }
                    clipToOutline = true
                }
                sheet.addView(
                    webView,
                    FrameLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        (320 * density).toInt()
                    )
                )
                val handle = View(activity).apply {
                    background = GradientDrawable().apply {
                        cornerRadius = 3f * density
                        setColor(Color.argb(115, 148, 163, 184))
                    }
                    isClickable = false
                    isFocusable = false
                }
                sheet.addView(
                    handle,
                    FrameLayout.LayoutParams((36 * density).toInt(), (5 * density).toInt()).apply {
                        gravity = Gravity.TOP or Gravity.CENTER_HORIZONTAL
                        topMargin = (10 * density).toInt()
                    }
                )
                dialog.setContentView(sheet)
                dialog.setCanceledOnTouchOutside(true)
                dialog.setOnCancelListener { handleBridgeClose(message) }
                dialog.window?.apply {
                    setGravity(Gravity.BOTTOM)
                    setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    addFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                    setDimAmount(0.45f)
                }
            }

            CypienInAppPresentation.BANNER -> {
                val container = FrameLayout(activity).apply {
                    setPadding((12 * density).toInt(), (8 * density).toInt(), (12 * density).toInt(), 0)
                    addView(
                        webView,
                        FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            (88 * density).toInt()
                        )
                    )
                }
                dialog.setContentView(container)
                dialog.setCanceledOnTouchOutside(false)
                dialog.window?.apply {
                    setGravity(Gravity.TOP)
                    setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                    addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
                }
            }

            CypienInAppPresentation.TOAST -> {
                val container = FrameLayout(activity).apply {
                    setPadding((16 * density).toInt(), 0, (16 * density).toInt(), (16 * density).toInt())
                    addView(
                        webView,
                        FrameLayout.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            (68 * density).toInt()
                        )
                    )
                }
                dialog.setContentView(container)
                dialog.setCanceledOnTouchOutside(false)
                dialog.window?.apply {
                    setGravity(Gravity.BOTTOM)
                    setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT)
                    clearFlags(WindowManager.LayoutParams.FLAG_DIM_BEHIND)
                    addFlags(WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL)
                }
                val dismissTask = Runnable { dismissOnMainThread(emitCloseEvent = false) }
                toastDismissRunnable = dismissTask
                mainHandler.postDelayed(dismissTask, TOAST_DURATION_MS)
            }
        }

        activeDialog = dialog
        activeWebView = webView
        activeMessage = message
        try {
            dialog.show()
        } catch (err: Throwable) {
            diagnostics?.report(
                module = "inAppGenUi",
                severity = io.cypien.sdk.core.CypienDiagnosticSeverity.ERROR,
                errorCode = "INAPP_DIALOG_SHOW_ERROR",
                message = "Failed to show GenUI dialog: ${err.message ?: err.javaClass.simpleName}"
            )
            dismissOnMainThread(emitCloseEvent = false)
        }
    }

    private fun dismissOnMainThread(emitCloseEvent: Boolean) {
        toastDismissRunnable?.let { mainHandler.removeCallbacks(it) }
        toastDismissRunnable = null

        val msg = activeMessage
        if (emitCloseEvent && msg != null) {
            eventEmitter(
                "cypien_content_close",
                mapOf(
                    "layer_uid" to msg.layerUid,
                    "layer_name" to msg.name,
                    "presentation" to msg.presentation.wireValue
                )
            )
        }

        try {
            activeDialog?.dismiss()
        } catch (_: Throwable) {
        }
        try {
            activeWebView?.destroy()
        } catch (_: Throwable) {
        }
        activeDialog = null
        activeWebView = null
        activeMessage = null
    }

    private fun updateActiveHeight(heightDp: Int) {
        val wv = activeWebView ?: return
        val density = wv.resources.displayMetrics.density
        val maxDp = when (activeMessage?.presentation) {
            CypienInAppPresentation.BANNER -> 180
            CypienInAppPresentation.TOAST -> 140
            else -> 540
        }
        val clamped = heightDp.coerceIn(48, maxDp)
        val lp = wv.layoutParams ?: return
        lp.height = (clamped * density).toInt()
        wv.layoutParams = lp
    }

    private inner class GenUiJsBridge(private val message: CypienInAppMessage) {
        @JavascriptInterface
        fun close() {
            handleBridgeClose(message)
        }

        @JavascriptInterface
        fun action(type: String?, value: String?) {
            val t = type?.trim().orEmpty()
            if (t.isNotEmpty()) {
                handleBridgeAction(message, t, value.orEmpty())
            }
        }

        @JavascriptInterface
        fun resize(height: Int) {
            if (height > 0) {
                mainHandler.post { updateActiveHeight(height) }
            }
        }
    }

    companion object {
        const val MANIFEST_PATH = "/sdk/v1/in-app/manifest"
        const val JS_INTERFACE_NAME = "CypienGenUi"
        const val TOAST_DURATION_MS = 4_000L
        const val WILDCARD_SLOT_KEY = "*"

        internal fun deriveBaseURL(raw: String): String {
            return try {
                val u = URL(raw)
                val port = if (u.port != -1) ":${u.port}" else ""
                "${u.protocol}://${u.host}$port"
            } catch (_: Throwable) {
                raw.trimEnd('/')
            }
        }

        internal fun wrapHtmlWithBridge(html: String, bridgeOverrideJs: String? = null): String {
            val trimmedOverride = bridgeOverrideJs?.trim()?.takeIf { it.isNotEmpty() }
            val overrideTag = if (trimmedOverride != null) "\n<script>\n$trimmedOverride\n</script>" else ""
            val bridgeScript = """
                <script>
                (function() {
                  if (window.cypienGenUi) { return; }
                  window.cypienGenUi = {
                    close: function() { if (window.$JS_INTERFACE_NAME) window.$JS_INTERFACE_NAME.close(); },
                    action: function(type, value) { if (window.$JS_INTERFACE_NAME) window.$JS_INTERFACE_NAME.action(String(type || ''), value == null ? '' : String(value)); },
                    resize: function(h) { var n = Math.round(Number(h)); if (isFinite(n) && n > 0 && window.$JS_INTERFACE_NAME) window.$JS_INTERFACE_NAME.resize(n); }
                  };
                  document.addEventListener('DOMContentLoaded', function() {
                    var h = Math.max(document.body ? document.body.scrollHeight : 0, document.documentElement ? document.documentElement.scrollHeight : 0);
                    if (h > 0) window.cypienGenUi.resize(h);
                  });
                })();
                </script>$overrideTag
            """.trimIndent()
            val trimmed = html.trim()
            val lower = trimmed.lowercase()
            return if (lower.contains("<head>")) {
                trimmed.replaceFirst("<head>", "<head>$bridgeScript", ignoreCase = true)
            } else if (lower.contains("<html")) {
                bridgeScript + trimmed
            } else {
                """
                <!doctype html>
                <html>
                <head>
                <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
                <style>html, body { margin: 0; padding: 0; background: transparent; font-family: sans-serif; }</style>
                $bridgeScript
                </head>
                <body>$trimmed</body>
                </html>
                """.trimIndent()
            }
        }

        private fun defaultGet(url: String, headers: Map<String, String>): Pair<Int, String>? {
            var conn: HttpURLConnection? = null
            return try {
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    for ((k, v) in headers) setRequestProperty(k, v)
                }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val body = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
                code to body
            } catch (_: Throwable) {
                null
            } finally {
                conn?.disconnect()
            }
        }
    }
}
