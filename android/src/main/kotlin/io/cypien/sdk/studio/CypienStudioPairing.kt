package io.cypien.sdk.studio

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.PixelCopy
import android.view.View
import android.view.ViewGroup
import android.widget.EditText
import io.cypien.sdk.inapp.CypienInAppPresentation
import io.cypien.sdk.inapp.CypienInAppPresenter
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Zero-Upload Studio Pair & Snap coordinator for Android.
 * - Handles deep links `cypien-studio?session=<token>`
 * - Captures privacy-safe JPEG snapshots (masking EditText bounds, <= 390px width, 55% quality)
 * - Polls `GET /sdk/v1/studio/session/<token>` every 2.5s and presents live previews via [CypienInAppPresenter].
 */
class CypienStudioPairing(
    private val workspaceId: String,
    private val apiKey: String = "",
    baseURL: String,
    private val presenter: CypienInAppPresenter?,
    private val activityProvider: () -> Activity?,
    private val logHandler: ((String) -> Unit)? = null,
    private val httpExecutor: ((method: String, url: String, headers: Map<String, String>, body: String?) -> Pair<Int, String>?)? = null,
    private val isEnabledProvider: () -> Boolean = { true },
    private val diagnostics: io.cypien.sdk.core.CypienDiagnostics? = null
) {
    private val resolvedBaseURL: String = CypienInAppPresenter.deriveBaseURL(baseURL)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

    @Volatile
    var sessionToken: String? = null
        private set

    val isPaired: Boolean
        get() = sessionToken != null

    @Volatile
    var lastPreviewId: String? = null
        private set

    @Volatile
    private var currentScreenName: String = "Main"

    private var pollJob: Job? = null

    fun handleDeepLink(uri: Uri): Boolean = handleDeepLink(uri.toString())

    fun handleDeepLink(rawUrl: String): Boolean {
        if (!isEnabledProvider()) return false
        val token = parseSessionToken(rawUrl) ?: return false
        pair(token)
        return true
    }

    fun pair(token: String) {
        if (!isEnabledProvider()) return
        val trimmed = token.trim()
        if (trimmed.isEmpty()) return
        sessionToken = trimmed
        lastPreviewId = null
        logHandler?.invoke("Studio paired — session=$trimmed")
        startPolling(trimmed)
        // Delay initial auto-snap so deep-link / cold-launch Activity window settles first
        try {
            mainHandler.postDelayed({
                if (sessionToken != trimmed) return@postDelayed
                if (activityProvider() != null) {
                    snapCurrentScreen()
                } else {
                    mainHandler.postDelayed({
                        if (sessionToken == trimmed) snapCurrentScreen()
                    }, 1200L)
                }
            }, 600L)
        } catch (_: Throwable) {
            snapCurrentScreen()
        }
    }

    fun unpair() {
        sessionToken = null
        lastPreviewId = null
        pollJob?.cancel()
        pollJob = null
        logHandler?.invoke("Studio unpaired")
    }

    fun onScreenTracked(screenName: String) {
        if (!isEnabledProvider()) return
        val trimmed = screenName.trim()
        if (trimmed.isEmpty()) return
        currentScreenName = trimmed
        if (!isPaired) return
        try {
            mainHandler.postDelayed({ snapCurrentScreen(trimmed) }, 350L)
        } catch (_: Throwable) {
            // In JVM unit tests without Main Looper
        }
    }

    @JvmOverloads
    fun snapCurrentScreen(screenName: String? = null) {
        if (!isEnabledProvider()) return
        val token = sessionToken ?: return
        val resolvedScreen = screenName ?: currentScreenName
        try {
            mainHandler.post {
                val activity = activityProvider() ?: return@post
                capturePrivacySafeSnapshotAsync(activity, mainHandler) { snapshot ->
                    if (snapshot != null) {
                        scope.launch {
                            uploadSnapshot(token, resolvedScreen, snapshot.first, snapshot.second, snapshot.third)
                        }
                    }
                }
            }
        } catch (_: Throwable) {
            // Ignore in headless unit tests
        }
    }

    fun snapUrl(): String = "$resolvedBaseURL$SNAP_PATH"

    fun sessionUrl(token: String): String =
        "$resolvedBaseURL$SESSION_BASE_PATH${URLEncoder.encode(token, "UTF-8")}"

    private fun startPolling(token: String) {
        pollJob?.cancel()
        pollJob = scope.launch {
            while (isActive && sessionToken == token) {
                pollOnce(token)
                delay(POLL_INTERVAL_MS)
            }
        }
    }

    suspend fun pollOnce(token: String) {
        val url = sessionUrl(token)
        val headers = LinkedHashMap<String, String>()
        headers["Accept"] = "application/json"
        if (apiKey.isNotEmpty()) {
            headers["X-Cypien-Api-Key"] = apiKey
        }
        val response = execute("GET", url, headers, null) ?: return
        val (statusCode, body) = response
        if (statusCode == 404 || statusCode == 410) {
            unpair()
            return
        }
        if (statusCode !in 200..299 || body.isBlank()) return

        try {
            val root = JSONObject(body)
            val status = root.optString("status", "").lowercase()
            if (status == "closed" || status == "expired") {
                unpair()
                return
            }
            val preview = root.optJSONObject("activePreview") ?: root.optJSONObject("active_preview") ?: return
            val previewId = preview.optString("previewId")
                .ifEmpty { preview.optString("preview_id") }
                .ifEmpty { preview.optString("id") }
            if (previewId.isEmpty() || previewId == lastPreviewId) return

            lastPreviewId = previewId
            val html = preview.optString("html", "")
            val presentationRaw = preview.optString("presentation")
                .ifEmpty { preview.optString("presentation_mode") }
            val presentation = CypienInAppPresentation.fromRaw(presentationRaw)
            val layerUid = preview.optString("layerUid")
                .ifEmpty { preview.optString("layer_uid") }
                .ifEmpty { previewId }
            val name = preview.optString("name", "Studio Preview").ifEmpty { "Studio Preview" }
            val targeting = preview.optJSONObject("targeting")
            val slotKey = preview.optString("slotKey")
                .ifEmpty { preview.optString("slot_key") }
                .ifEmpty { targeting?.optString("slotKey").orEmpty() }
                .ifEmpty { targeting?.optString("slot_key").orEmpty() }
                .trim()
                .takeIf { it.isNotEmpty() }

            presenter?.presentPreview(
                html = html,
                presentation = presentation,
                layerUid = layerUid,
                name = name,
                slotKey = slotKey
            )
        } catch (_: Throwable) {
        }
    }

    private fun uploadSnapshot(
        token: String,
        screenName: String,
        jpegBytes: ByteArray,
        width: Int,
        height: Int
    ) {
        val payload = JSONObject().apply {
            put("token", token)
            put("sessionToken", token)
            put("screenName", screenName)
            put("platform", "android")
            put("width", width)
            put("height", height)
            put("mimeType", "image/jpeg")
            put("imageBase64", Base64.encodeToString(jpegBytes, Base64.NO_WRAP))
            if (workspaceId.isNotEmpty()) put("workspaceId", workspaceId)
        }
        val headers = LinkedHashMap<String, String>()
        headers["Content-Type"] = "application/json"
        if (apiKey.isNotEmpty()) {
            headers["X-Cypien-Api-Key"] = apiKey
        }
        val res = execute("POST", snapUrl(), headers, payload.toString())
        if (res == null || res.first !in 200..299) {
            diagnostics?.report(
                module = "studioPairing",
                severity = io.cypien.sdk.core.CypienDiagnosticSeverity.WARN,
                errorCode = "STUDIO_SNAP_HTTP_${res?.first ?: 0}",
                message = "Studio snap upload failed (status=${res?.first ?: 0})",
                screenName = screenName
            )
        }
    }

    private fun execute(
        method: String,
        url: String,
        headers: Map<String, String>,
        body: String?
    ): Pair<Int, String>? {
        httpExecutor?.let { return it(method, url, headers, body) }
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = method
                connectTimeout = 8_000
                readTimeout = 8_000
                for ((k, v) in headers) setRequestProperty(k, v)
                if (body != null) {
                    doOutput = true
                    outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                }
            }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val resp = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            code to resp
        } catch (_: Throwable) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    companion object {
        const val SNAP_PATH = "/sdk/v1/studio/snap"
        const val SESSION_BASE_PATH = "/sdk/v1/studio/session/"
        const val POLL_INTERVAL_MS = 2_500L
        const val MAX_SNAPSHOT_WIDTH = 390
        const val JPEG_QUALITY = 55

        /**
         * Pure JVM-safe parser for `cypien-studio?session=<token>` deep links.
         */
        @JvmStatic
        fun parseSessionToken(rawUrl: String): String? {
            val trimmed = rawUrl.trim()
            if (trimmed.isEmpty()) return null

            val uri = try {
                URI(trimmed)
            } catch (_: Throwable) {
                return null
            }

            val schemeMatches = uri.scheme?.equals("cypien-studio", ignoreCase = true) == true
            val hostMatches = uri.host?.equals("cypien-studio", ignoreCase = true) == true ||
                uri.host?.equals("studio", ignoreCase = true) == true
            val pathMatches = uri.path
                ?.split("/")
                ?.any { it.equals("cypien-studio", ignoreCase = true) || it.equals("studio", ignoreCase = true) } == true

            if (!schemeMatches && !hostMatches && !pathMatches) {
                return null
            }

            val query = uri.rawQuery ?: return null
            for (pair in query.split("&")) {
                val idx = pair.indexOf('=')
                if (idx <= 0) continue
                val key = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
                if (key.equals("pair", ignoreCase = true) ||
                    key.equals("session", ignoreCase = true) ||
                    key.equals("token", ignoreCase = true)
                ) {
                    val value = URLDecoder.decode(pair.substring(idx + 1), "UTF-8").trim()
                    if (value.isNotEmpty()) return value
                }
            }
            return null
        }

        internal fun capturePrivacySafeSnapshotAsync(
            activity: Activity,
            handler: Handler,
            onResult: (Triple<ByteArray, Int, Int>?) -> Unit
        ) {
            val window = activity.window
            val root = window?.decorView?.rootView
            if (window == null || root == null || root.width <= 0 || root.height <= 0) {
                onResult(null)
                return
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                try {
                    val fullBitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
                    PixelCopy.request(
                        window,
                        fullBitmap,
                        { copyResult ->
                            if (copyResult == PixelCopy.SUCCESS) {
                                val encoded = scaleMaskAndEncode(fullBitmap, root)
                                fullBitmap.recycle()
                                onResult(encoded)
                            } else {
                                fullBitmap.recycle()
                                onResult(capturePrivacySafeSnapshot(activity))
                            }
                        },
                        handler
                    )
                    return
                } catch (_: Throwable) {
                    // Fall back to software capture below
                }
            }
            onResult(capturePrivacySafeSnapshot(activity))
        }

        private fun scaleMaskAndEncode(fullBitmap: Bitmap, root: View): Triple<ByteArray, Int, Int>? {
            if (root.width <= 0 || root.height <= 0) return null
            val scale = min(1.0f, MAX_SNAPSHOT_WIDTH.toFloat() / root.width.toFloat())
            val targetW = (root.width * scale).roundToInt().coerceAtLeast(1)
            val targetH = (root.height * scale).roundToInt().coerceAtLeast(1)

            val scaled = Bitmap.createScaledBitmap(fullBitmap, targetW, targetH, true)
            val canvas = Canvas(scaled)
            canvas.save()
            canvas.scale(scale, scale)

            val maskPaint = Paint().apply {
                color = Color.parseColor("#CBD5E1")
                style = Paint.Style.FILL
            }
            val rootLoc = IntArray(2)
            root.getLocationOnScreen(rootLoc)
            val sensitiveRects = ArrayList<Rect>()
            collectSensitiveRects(root, rootLoc, sensitiveRects)
            for (r in sensitiveRects) {
                canvas.drawRect(r, maskPaint)
            }
            canvas.restore()

            val out = ByteArrayOutputStream()
            scaled.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out)
            if (scaled !== fullBitmap) scaled.recycle()
            return Triple(out.toByteArray(), targetW, targetH)
        }

        internal fun capturePrivacySafeSnapshot(activity: Activity): Triple<ByteArray, Int, Int>? {
            val root = activity.window?.decorView?.rootView ?: return null
            if (root.width <= 0 || root.height <= 0) return null

            val scale = min(1.0f, MAX_SNAPSHOT_WIDTH.toFloat() / root.width.toFloat())
            val targetW = (root.width * scale).roundToInt().coerceAtLeast(1)
            val targetH = (root.height * scale).roundToInt().coerceAtLeast(1)

            val bitmap = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            canvas.save()
            canvas.scale(scale, scale)
            try {
                root.draw(canvas)
            } catch (_: Throwable) {
                bitmap.recycle()
                return null
            }

            // Mask all visible EditText fields before JPEG encoding
            val maskPaint = Paint().apply {
                color = Color.parseColor("#CBD5E1")
                style = Paint.Style.FILL
            }
            val rootLoc = IntArray(2)
            root.getLocationOnScreen(rootLoc)
            val sensitiveRects = ArrayList<Rect>()
            collectSensitiveRects(root, rootLoc, sensitiveRects)
            for (r in sensitiveRects) {
                canvas.drawRect(r, maskPaint)
            }
            canvas.restore()

            val out = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.JPEG, JPEG_QUALITY, out)
            bitmap.recycle()
            return Triple(out.toByteArray(), targetW, targetH)
        }

        private fun collectSensitiveRects(view: View, rootLoc: IntArray, out: MutableList<Rect>) {
            if (view.visibility != View.VISIBLE || view.alpha <= 0.01f) return
            if (view is EditText && view.width > 0 && view.height > 0) {
                val loc = IntArray(2)
                view.getLocationOnScreen(loc)
                val left = loc[0] - rootLoc[0]
                val top = loc[1] - rootLoc[1]
                out.add(Rect(left, top, left + view.width, top + view.height))
            }
            if (view is ViewGroup) {
                for (i in 0 until view.childCount) {
                    collectSensitiveRects(view.getChildAt(i), rootLoc, out)
                }
            }
        }
    }
}
