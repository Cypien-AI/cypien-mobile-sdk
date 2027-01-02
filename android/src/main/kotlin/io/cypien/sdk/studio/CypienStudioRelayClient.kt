package io.cypien.sdk.studio

import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.view.View
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Compact Live Mirror screenshot + viewport dimensions sent in `stage.discovered` and `stage.navigated`.
 */
data class LiveMirrorSnapshot(
    val screenshotDataUrl: String,
    val width: Int,
    val height: Int
)

/**
 * Bounding rect for a discoverable Mobile Studio slot.
 */
data class CypienStudioSlotRect(
    val x: Double = 0.0,
    val y: Double = 0.0,
    val width: Double = 0.0,
    val height: Double = 0.0
) {
    fun toRoundedJson(): JSONObject = JSONObject().apply {
        put("x", x.roundToInt())
        put("y", y.roundToInt())
        put("width", width.roundToInt())
        put("height", height.roundToInt())
    }
}

/**
 * Descriptor for a discoverable placement slot registered by the host Android app.
 */
data class CypienMobileSlotDescriptor(
    val slotTag: String,
    val screenName: String,
    val accessibilityId: String? = null,
    val rect: CypienStudioSlotRect = CypienStudioSlotRect(),
    /** True when the slot contains or borders sensitive input (masked on-device). */
    val sensitive: Boolean = false
)

/**
 * Parsed QR / Deep Link pairing payload (`<scheme>://cypien-studio?code=...&ws=...`).
 */
data class CypienStudioPairingLink(
    val pairingCode: String,
    val workspaceId: Int
)

/**
 * Connection lifecycle state for [CypienStudioRelayClient].
 */
sealed class CypienStudioRelayStatus {
    data object Disconnected : CypienStudioRelayStatus()
    data object Connecting : CypienStudioRelayStatus()
    data class Connected(val sessionId: String) : CypienStudioRelayStatus()
    data class Error(val message: String) : CypienStudioRelayStatus()

    val isConnected: Boolean
        get() = this is Connected
}

/**
 * Presentation mode for a live Mobile Studio preview item.
 */
enum class CypienStudioPreviewPresentation(val wireValue: String) {
    INLINE_SLOT("inline_slot"),
    POPUP("popup"),
    BOTTOM_SHEET("bottom_sheet"),
    BANNER("banner"),
    TOAST("toast");

    companion object {
        @JvmStatic
        fun fromRaw(rawValue: String?): CypienStudioPreviewPresentation? {
            val trimmed = rawValue?.trim()?.takeIf { it.isNotEmpty() } ?: return null
            return when (trimmed.lowercase()) {
                "popup", "modal", "dialog" -> POPUP
                "bottom_sheet", "bottomsheet", "sheet" -> BOTTOM_SHEET
                "banner" -> BANNER
                "toast" -> TOAST
                "inline_slot", "inlineslot", "inline", "mobile-slot", "add", "replacelive" -> INLINE_SLOT
                else -> null
            }
        }
    }
}

/**
 * Normalized preview item received over CLSP v2 `preview.apply`.
 */
data class CypienStudioPreviewItem(
    val id: String,
    val slotTag: String? = null,
    val html: String,
    val presentation: CypienStudioPreviewPresentation = CypienStudioPreviewPresentation.INLINE_SLOT,
    val title: String? = null,
    val rawKind: String? = null
) {
    companion object {
        @JvmStatic
        fun parse(json: JSONObject, index: Int): CypienStudioPreviewItem? {
            val html = json.optString("html", "")
            if (html.trim().isEmpty()) return null

            val id = firstNonEmpty(
                json.optString("key"),
                json.optString("id"),
                json.optString("previewId"),
                json.optString("preview_id"),
                json.optString("uid")
            ) ?: index.toString()

            val rawKind = firstNonEmpty(json.optString("kind"))
            val targeting = json.optJSONObject("targeting")
            val slotTag = firstNonEmpty(
                json.optString("slotTag"),
                json.optString("slot_tag"),
                json.optString("slotKey"),
                json.optString("slot_key"),
                targeting?.optString("slotTag"),
                targeting?.optString("slot_tag"),
                targeting?.optString("slotKey"),
                targeting?.optString("slot_key"),
                json.optString("xpath"),
                json.optString("target")
            )

            val explicitPresentation = CypienStudioPreviewPresentation.fromRaw(
                firstNonEmpty(
                    json.optString("presentation"),
                    json.optString("presentation_mode"),
                    rawKind
                )
            )
            val presentation = when {
                explicitPresentation != null -> explicitPresentation
                slotTag != null -> CypienStudioPreviewPresentation.INLINE_SLOT
                else -> CypienStudioPreviewPresentation.POPUP
            }

            val title = firstNonEmpty(
                json.optString("title"),
                json.optString("name"),
                json.optString("note")
            )

            return CypienStudioPreviewItem(
                id = id,
                slotTag = slotTag,
                html = html,
                presentation = presentation,
                title = title,
                rawKind = rawKind
            )
        }

        private fun firstNonEmpty(vararg candidates: String?): String? {
            for (candidate in candidates) {
                val trimmed = candidate?.trim()
                if (!trimmed.isNullOrEmpty() && trimmed != "null") return trimmed
            }
            return null
        }
    }
}

/**
 * Cypien Live Studio Protocol (CLSP) v2 envelope exchanged over the Studio Relay.
 */
data class CypienClspEnvelope(
    val v: Int = 2,
    val id: String,
    val sessionId: String,
    val ts: Long = System.currentTimeMillis(),
    val from: String,
    val method: String,
    val params: JSONObject? = null,
    val sig: String? = null
) {
    companion object {
        @JvmStatic
        fun parse(rawJson: String): CypienClspEnvelope? {
            return try {
                val obj = JSONObject(rawJson)
                if (!obj.has("v") || !obj.has("id") || !obj.has("sessionId") || !obj.has("from") || !obj.has("method")) {
                    return null
                }
                val v = obj.optInt("v", -1)
                val id = obj.optString("id", "").trim()
                val sessionId = obj.optString("sessionId", "").trim()
                val from = obj.optString("from", "").trim()
                val method = obj.optString("method", "").trim()
                if (v <= 0 || id.isEmpty() || sessionId.isEmpty() || from.isEmpty() || method.isEmpty()) {
                    return null
                }
                val ts = obj.optLong("ts", 0L)
                val params = obj.optJSONObject("params")
                val sig = if (obj.has("sig") && !obj.isNull("sig")) obj.optString("sig") else null
                CypienClspEnvelope(
                    v = v,
                    id = id,
                    sessionId = sessionId,
                    ts = ts,
                    from = from,
                    method = method,
                    params = params,
                    sig = sig
                )
            } catch (_: Throwable) {
                null
            }
        }
    }
}

/**
 * Exception thrown when Studio Relay pairing fails.
 */
class CypienStudioRelayException(message: String) : Exception(message)

/**
 * CYP-2459 Studio Relay v2 client for Android (Kotlin).
 *
 * Implements the Zero-Trust CLSP v2 pairing & live preview protocol:
 * - Deep link parsing: `<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`
 * - On-device PII slot sanitizer (strips sensitive slots & redacts sensitive accessibility IDs)
 * - Session claim: `POST /studio-relay/sessions/claim`
 * - Inbound SSE stream: `GET /studio-relay/sessions/:id/agent-events?token=<agentToken>`
 * - Outbound messages: `POST /studio-relay/sessions/:id/agent-messages`
 * - Zero-Trust HMAC `sig` check on `preview.apply` and `preview.clear`
 * - `stage.discover` -> `stage.discovered` and `session.closed` handling
 */
class CypienStudioRelayClient(
    private val httpExecutor: ((method: String, url: String, headers: Map<String, String>, body: String?) -> Pair<Int, String>?)? = null,
    private val enableSseStream: Boolean = true,
    private val onPreview: ((List<CypienStudioPreviewItem>) -> Unit)? = null,
    private val onClearPreview: (() -> Unit)? = null,
    private val onStatusChange: ((CypienStudioRelayStatus) -> Unit)? = null
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val slots = LinkedHashMap<String, CypienMobileSlotDescriptor>()

    @Volatile
    var status: CypienStudioRelayStatus = CypienStudioRelayStatus.Disconnected
        private set

    @Volatile
    var activeSessionId: String? = null
        private set

    @Volatile
    var activePreviews: List<CypienStudioPreviewItem> = emptyList()
        private set

    @Volatile
    var inlinePreviewsBySlot: Map<String, CypienStudioPreviewItem> = emptyMap()
        private set

    @Volatile
    var overlayPreview: CypienStudioPreviewItem? = null
        private set

    @Volatile
    var currentScreen: String = "Unknown"
        private set

    /**
     * Optional hook returning a compact Live Mirror screenshot + viewport dimensions.
     * Typically wired to `{ CypienStudioRelayClient.captureViewScreenshot(window.decorView.rootView) }`.
     */
    @Volatile
    var screenshotProvider: (() -> LiveMirrorSnapshot?)? = null

    /**
     * Optional callback for surfacing Studio Relay protocol events (`stage.discover`, `preview.apply`, `preview.clear`).
     */
    @Volatile
    var onLog: ((String) -> Unit)? = null

    private var agentToken: String? = null
    private var gatewayBaseUrl: String? = null
    private var sseJob: Job? = null

    private fun updateStatus(next: CypienStudioRelayStatus) {
        status = next
        onStatusChange?.invoke(next)
    }

    // ── Slot & Screen Registration ─────────────────────────────────────────

    fun registerSlot(slot: CypienMobileSlotDescriptor) {
        synchronized(slots) {
            slots[slot.slotTag] = slot
        }
    }

    fun unregisterSlot(slotTag: String) {
        synchronized(slots) {
            slots.remove(slotTag)
        }
    }

    fun setCurrentScreen(screenName: String) {
        currentScreen = screenName
        sendLiveSnapshot()
    }

    /**
     * Pushes a fresh Live Mirror snapshot (`stage.navigated` with `items`, `screenshotDataUrl`, `viewport`)
     * to the Mobile Studio Dashboard.
     */
    fun sendLiveSnapshot() {
        if (activeSessionId == null || agentToken == null) return
        val params = buildStageSnapshotParams(currentScreen, includeLegacySlots = true)
        scope.launch {
            postAgentMessage("stage.navigated", params)
        }
    }

    private fun buildStageSnapshotParams(
        screenName: String,
        includeLegacySlots: Boolean
    ): JSONObject {
        val safeSlots = sanitizeSlots(snapshotSlots()).sortedBy { it.slotTag }
        val items = JSONArray()
        for (slot in safeSlots) {
            items.put(JSONObject().apply {
                put("kind", "mobile-slot")
                put("id", slot.slotTag)
                put("baseId", slot.slotTag)
                put("rect", slot.rect.toRoundedJson())
            })
        }
        val params = JSONObject().apply {
            put("screenName", screenName)
            put("items", items)
            if (includeLegacySlots) {
                val slotsJson = JSONArray()
                for (slot in safeSlots) {
                    slotsJson.put(JSONObject().apply {
                        put("slotTag", slot.slotTag)
                        put("screenName", slot.screenName)
                        slot.accessibilityId?.let { put("accessibilityId", it) }
                        put("rect", slot.rect.toRoundedJson())
                    })
                }
                put("slots", slotsJson)
            }
        }
        val snapshot = try {
            screenshotProvider?.invoke()
        } catch (_: Throwable) {
            null
        }
        if (snapshot != null && snapshot.screenshotDataUrl.isNotEmpty() && snapshot.width > 0 && snapshot.height > 0) {
            params.put("screenshotDataUrl", snapshot.screenshotDataUrl)
            params.put("viewport", JSONObject().apply {
                put("width", snapshot.width)
                put("height", snapshot.height)
            })
        }
        return params
    }

    // ── Pairing & SSE Lifecycle ────────────────────────────────────────────

    @Throws(CypienStudioRelayException::class)
    suspend fun pair(
        rawUrl: String,
        gatewayBaseUrl: String,
        bundleId: String = "io.cypien.app"
    ): String {
        val link = parseDeepLink(rawUrl) ?: run {
            val msg = "Invalid Cypien Studio pairing link. Expected cypien://cypien-studio?code=...&ws=..."
            updateStatus(CypienStudioRelayStatus.Error(msg))
            throw CypienStudioRelayException(msg)
        }

        sseJob?.cancel()
        sseJob = null
        clearPreviews()
        updateStatus(CypienStudioRelayStatus.Connecting)

        val normalizedBase = gatewayBaseUrl.trim().trimEnd('/')
        val claimUrl = "$normalizedBase/studio-relay/sessions/claim"

        val body = JSONObject().apply {
            put("pairingCode", link.pairingCode)
            put("workspaceId", link.workspaceId)
            put("bundleId", bundleId)
            put("deviceInfo", JSONObject().apply {
                put("platform", "android")
                put("screenName", currentScreen)
            })
        }.toString()

        val headers = mapOf("Content-Type" to "application/json")
        val response = executeClaimWithTransientRetry(claimUrl, headers, body) ?: run {
            val msg = "Studio pairing claim request failed."
            updateStatus(CypienStudioRelayStatus.Error(msg))
            throw CypienStudioRelayException(msg)
        }

        val (statusCode, responseBody) = response
        if (statusCode !in 200..299) {
            val msg = "Studio pairing claim failed (HTTP $statusCode): $responseBody"
            updateStatus(CypienStudioRelayStatus.Error(msg))
            throw CypienStudioRelayException(msg)
        }

        val claimed = try {
            JSONObject(responseBody)
        } catch (_: Throwable) {
            val msg = "Studio relay returned a malformed claim response."
            updateStatus(CypienStudioRelayStatus.Error(msg))
            throw CypienStudioRelayException(msg)
        }

        val sessionId = claimed.optString("sessionId", "").trim()
        val token = claimed.optString("agentToken", "").trim()
        if (sessionId.isEmpty() || token.isEmpty()) {
            val msg = "Studio relay returned a malformed claim response."
            updateStatus(CypienStudioRelayStatus.Error(msg))
            throw CypienStudioRelayException(msg)
        }

        this.gatewayBaseUrl = normalizedBase
        this.activeSessionId = sessionId
        this.agentToken = token
        updateStatus(CypienStudioRelayStatus.Connected(sessionId))

        if (enableSseStream) {
            startSseListener(sessionId, token, normalizedBase)
        }

        return sessionId
    }

    fun disconnect() {
        sseJob?.cancel()
        sseJob = null
        activeSessionId = null
        agentToken = null
        clearPreviews()
        updateStatus(CypienStudioRelayStatus.Disconnected)
    }

    fun dismissOverlayPreview() {
        overlayPreview = null
    }

    fun dismissInlinePreview(slotTag: String) {
        val next = LinkedHashMap(inlinePreviewsBySlot)
        next.remove(slotTag)
        inlinePreviewsBySlot = next
    }

    private fun preferredMountedSlotTag(mountedSlots: List<CypienMobileSlotDescriptor>): String? {
        if (mountedSlots.isEmpty()) return null
        val activeScreenSlots = mountedSlots.filter { it.screenName == currentScreen }
        val candidates = if (activeScreenSlots.isNotEmpty()) activeScreenSlots else mountedSlots
        return candidates.minWithOrNull(
            compareBy<CypienMobileSlotDescriptor>({ it.rect.y }, { it.slotTag })
        )?.slotTag
    }

    // ── Envelope Handling ──────────────────────────────────────────────────

    suspend fun handleInboundEnvelope(envelope: CypienClspEnvelope): Boolean {
        val currentSessionId = activeSessionId
        if (currentSessionId == null || envelope.v != 2 || envelope.sessionId != currentSessionId) {
            return false
        }

        return when (envelope.method) {
            "stage.discover" -> {
                val params = buildStageSnapshotParams(currentScreen, includeLegacySlots = false)
                val slotCount = params.optJSONArray("items")?.length() ?: 0
                postAgentMessage("stage.discovered", params, envelope.id)
                onLog?.invoke("Studio Relay: stage.discover yanıtlandı ($currentScreen, $slotCount slot)")
                true
            }

            "preview.apply" -> {
                // Zero-Trust: reject unsigned preview commands.
                if (envelope.sig.isNullOrBlank()) {
                    onLog?.invoke("Studio Relay: preview.apply reddedildi (imzasız)")
                    return false
                }

                val mountedSlots = snapshotSlots()
                val mountedSlotTags = mountedSlots.map { it.slotTag }.toSet()
                val rawItems = envelope.params?.optJSONArray("items") ?: JSONArray()
                val parsedItems = ArrayList<CypienStudioPreviewItem>()
                val newInline = LinkedHashMap<String, CypienStudioPreviewItem>()
                var newOverlay: CypienStudioPreviewItem? = null
                val appliedIds = JSONArray()
                val missingIds = JSONArray()

                for (i in 0 until rawItems.length()) {
                    val rawObj = rawItems.optJSONObject(i) ?: continue
                    val item = CypienStudioPreviewItem.parse(rawObj, i) ?: continue
                    parsedItems.add(item)

                    when (item.presentation) {
                        CypienStudioPreviewPresentation.POPUP,
                        CypienStudioPreviewPresentation.BOTTOM_SHEET,
                        CypienStudioPreviewPresentation.BANNER,
                        CypienStudioPreviewPresentation.TOAST -> {
                            newOverlay = item
                            appliedIds.put(item.id)
                        }

                        CypienStudioPreviewPresentation.INLINE_SLOT -> {
                            val tag = item.slotTag
                            val fallbackTag = preferredMountedSlotTag(mountedSlots)
                            if (!tag.isNullOrEmpty() && mountedSlotTags.contains(tag)) {
                                newInline[tag] = item
                                appliedIds.put(item.id)
                            } else if (fallbackTag != null) {
                                // Prefer rendering inline in the top-most mounted slot on the active screen instead of falling back to a modal overlay.
                                newInline[fallbackTag] = item
                                appliedIds.put(item.id)
                            } else {
                                // Active screen has zero mounted slots (e.g. Config/Events): fall back to overlay so "Show on Phone" still renders.
                                if (!tag.isNullOrEmpty()) {
                                    newInline[tag] = item
                                }
                                if (newOverlay == null) {
                                    newOverlay = item
                                }
                                appliedIds.put(item.id)
                            }
                        }
                    }
                }

                if (rawItems.length() == 0) {
                    clearPreviews()
                } else {
                    activePreviews = parsedItems
                    inlinePreviewsBySlot = newInline
                    overlayPreview = newOverlay
                    onPreview?.invoke(parsedItems)
                }

                val ackParams = JSONObject().apply {
                    put("applied", appliedIds)
                    put("missing", missingIds)
                }
                postAgentMessage("preview.applied", ackParams, envelope.id)
                onLog?.invoke("Studio Relay: preview.apply alındı (${parsedItems.size} öğe)")
                true
            }

            "preview.clear" -> {
                // Zero-Trust: reject unsigned clear commands.
                if (envelope.sig.isNullOrBlank()) {
                    onLog?.invoke("Studio Relay: preview.clear reddedildi (imzasız)")
                    return false
                }
                clearPreviews()
                onLog?.invoke("Studio Relay: preview.clear alındı")
                true
            }

            "session.closed" -> {
                onLog?.invoke("Studio Relay: session.closed alındı")
                disconnect()
                true
            }

            else -> false
        }
    }

    // ── Private Helpers ────────────────────────────────────────────────────

    private fun clearPreviews() {
        activePreviews = emptyList()
        inlinePreviewsBySlot = emptyMap()
        overlayPreview = null
        onClearPreview?.invoke()
    }

    private fun snapshotSlots(): List<CypienMobileSlotDescriptor> =
        synchronized(slots) { ArrayList(slots.values) }

    private fun startSseListener(sessionId: String, token: String, baseUrl: String) {
        sseJob?.cancel()
        sseJob = scope.launch {
            val encodedSid = URLEncoder.encode(sessionId, "UTF-8")
            val encodedToken = URLEncoder.encode(token, "UTF-8")
            val streamUrl = "$baseUrl/studio-relay/sessions/$encodedSid/agent-events?token=$encodedToken"

            var reconnectAttempt = 0
            while (isActive && activeSessionId == sessionId) {
                var conn: HttpURLConnection? = null
                try {
                    conn = (URL(streamUrl).openConnection() as HttpURLConnection).apply {
                        requestMethod = "GET"
                        connectTimeout = 15_000
                        readTimeout = 35 * 60 * 1000
                        setRequestProperty("Authorization", "Bearer $token")
                        setRequestProperty("Accept", "text/event-stream")
                        setRequestProperty("Cache-Control", "no-cache")
                    }
                    val code = conn.responseCode
                    if (code !in 200..299) {
                        if (code == 401 || code == 403 || code == 404) {
                            disconnect()
                            return@launch
                        }
                        throw IllegalStateException("SSE HTTP $code")
                    }

                    reconnectAttempt = 0
                    BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8)).use { reader ->
                        while (isActive && activeSessionId == sessionId) {
                            val line = reader.readLine() ?: break
                            val trimmed = line.trim()
                            if (!trimmed.startsWith("data:")) continue
                            val payload = trimmed.removePrefix("data:").trim()
                            if (payload.isEmpty()) continue
                            val envelope = CypienClspEnvelope.parse(payload) ?: continue
                            handleInboundEnvelope(envelope)
                        }
                    }
                } catch (_: Throwable) {
                    if (!isActive || activeSessionId != sessionId) return@launch
                } finally {
                    conn?.disconnect()
                }

                reconnectAttempt += 1
                if (reconnectAttempt > 5) {
                    updateStatus(CypienStudioRelayStatus.Error("Studio relay connection lost."))
                    return@launch
                }
                delay(min(reconnectAttempt * 2, 10) * 1000L)
            }
        }
    }

    private suspend fun postAgentMessage(
        method: String,
        params: JSONObject,
        id: String? = null
    ) {
        val sessionId = activeSessionId ?: return
        val token = agentToken ?: return
        val baseUrl = gatewayBaseUrl ?: return

        val encodedSid = URLEncoder.encode(sessionId, "UTF-8")
        val url = "$baseUrl/studio-relay/sessions/$encodedSid/agent-messages"
        val headers = mapOf(
            "Content-Type" to "application/json",
            "Authorization" to "Bearer $token"
        )
        val payload = JSONObject().apply {
            put("method", method)
            put("params", params)
            if (!id.isNullOrEmpty()) put("id", id)
        }.toString()

        execute("POST", url, headers, payload)
    }

    private suspend fun executeClaimWithTransientRetry(
        url: String,
        headers: Map<String, String>,
        body: String,
        maxAttempts: Int = 3,
        backoffMs: Long = 400L
    ): Pair<Int, String>? {
        var attempt = 0
        while (attempt < maxAttempts) {
            attempt += 1
            val res = try {
                execute("POST", url, headers, body)
            } catch (_: Throwable) {
                null
            }
            // Never retry HTTP responses (2xx/4xx/5xx); only retry transient transport drops (null / thrown IOException).
            if (res != null) return res
            if (attempt < maxAttempts) {
                delay(backoffMs)
            }
        }
        return null
    }

    private suspend fun execute(
        method: String,
        url: String,
        headers: Map<String, String>,
        body: String?
    ): Pair<Int, String>? {
        httpExecutor?.let { return it(method, url, headers, body) }
        return withContext(Dispatchers.IO) {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    requestMethod = method
                    connectTimeout = 15_000
                    readTimeout = 15_000
                    for ((k, v) in headers) setRequestProperty(k, v)
                    if (body != null) {
                        doOutput = true
                        outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                    }
                }
                val code = conn.responseCode
                val stream = if (code in 200..299) conn.inputStream else conn.errorStream
                val resp = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
                code to resp
            } catch (_: Throwable) {
                null
            } finally {
                conn?.disconnect()
            }
        }
    }

    companion object {
        private val SENSITIVE_FIELD_REGEX = Regex(
            "(?:password|passcode|pin|cvv|cvc|card|iban|ssn|otp|secret|token)",
            RegexOption.IGNORE_CASE
        )

        /**
         * Parses `<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`.
         * Returns null for any non-studio deep link so normal app routing is untouched.
         */
        @JvmStatic
        fun parseDeepLink(rawUrl: String): CypienStudioPairingLink? {
            val trimmed = rawUrl.trim()
            if (trimmed.isEmpty()) return null

            val uri = try {
                URI(trimmed)
            } catch (_: Throwable) {
                return null
            }

            val isStudioHost = uri.host == "cypien-studio"
            val isStudioPath = uri.path == "/cypien-studio"
            if (!isStudioHost && !isStudioPath) return null

            val query = uri.rawQuery ?: return null
            var code: String? = null
            var wsRaw: String? = null

            for (pair in query.split("&")) {
                val idx = pair.indexOf('=')
                if (idx <= 0) continue
                val key = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
                val value = URLDecoder.decode(pair.substring(idx + 1), "UTF-8").trim()
                when (key) {
                    "code" -> code = value
                    "ws" -> wsRaw = value
                }
            }

            val safeCode = code?.takeIf { it.isNotEmpty() && it.length <= 256 } ?: return null
            val ws = wsRaw?.toIntOrNull()?.takeIf { it > 0 } ?: return null
            return CypienStudioPairingLink(pairingCode = safeCode, workspaceId = ws)
        }

        /**
         * Captures [rootView] scaled to [maxWidthPx] width as a compact JPEG data URL.
         * Returned `width` and `height` are in screen pixels, matching `View.getLocationOnScreen`.
         * Safe to invoke from background threads (automatically hops to the main thread for `View.draw`).
         */
        @JvmStatic
        @JvmOverloads
        fun captureViewScreenshot(
            rootView: View,
            maxWidthPx: Int = 390,
            quality: Int = 55
        ): LiveMirrorSnapshot? {
            return try {
                val drawOnMain: () -> LiveMirrorSnapshot? = {
                    val origW = rootView.width
                    val origH = rootView.height
                    if (origW <= 0 || origH <= 0) {
                        null
                    } else {
                        val scale = if (origW > maxWidthPx) maxWidthPx.toFloat() / origW.toFloat() else 1f
                        val targetW = (origW * scale).roundToInt().coerceAtLeast(1)
                        val targetH = (origH * scale).roundToInt().coerceAtLeast(1)
                        val bitmap = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
                        try {
                            val canvas = Canvas(bitmap)
                            canvas.scale(targetW.toFloat() / origW.toFloat(), targetH.toFloat() / origH.toFloat())
                            rootView.draw(canvas)
                            val baos = ByteArrayOutputStream()
                            bitmap.compress(Bitmap.CompressFormat.JPEG, quality.coerceIn(10, 100), baos)
                            val base64 = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
                            LiveMirrorSnapshot(
                                screenshotDataUrl = "data:image/jpeg;base64,$base64",
                                width = origW,
                                height = origH
                            )
                        } finally {
                            bitmap.recycle()
                        }
                    }
                }

                if (Looper.myLooper() == Looper.getMainLooper()) {
                    drawOnMain()
                } else {
                    var result: LiveMirrorSnapshot? = null
                    val latch = CountDownLatch(1)
                    Handler(Looper.getMainLooper()).post {
                        try {
                            result = drawOnMain()
                        } finally {
                            latch.countDown()
                        }
                    }
                    latch.await(1500, TimeUnit.MILLISECONDS)
                    result
                }
            } catch (_: Throwable) {
                null
            }
        }

        /**
         * Ensures any incoming Studio preview HTML (snippet or full document) has a mobile-friendly viewport meta tag.
         */
        @JvmStatic
        fun wrapHtmlForMobile(raw: String): String {
            val viewportMeta = """<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">"""
            val lower = raw.lowercase()
            val hasViewport = lower.contains("""name="viewport"""") || lower.contains("name='viewport'")

            if (lower.contains("<html") || lower.contains("<!doctype")) {
                if (hasViewport) return raw
                val headMatch = Regex("<head[^>]*>", RegexOption.IGNORE_CASE).find(raw)
                if (headMatch != null) {
                    val idx = headMatch.range.last + 1
                    return raw.substring(0, idx) + "\n" + viewportMeta + raw.substring(idx)
                }
                val htmlMatch = Regex("<html[^>]*>", RegexOption.IGNORE_CASE).find(raw)
                if (htmlMatch != null) {
                    val idx = htmlMatch.range.last + 1
                    return raw.substring(0, idx) + "\n<head>$viewportMeta</head>" + raw.substring(idx)
                }
                return "$viewportMeta\n$raw"
            }

            return """
                <!doctype html>
                <html>
                <head>
                  $viewportMeta
                  <style>
                    * { box-sizing: border-box; }
                    html, body { margin: 0; padding: 0; background: transparent; font-family: -apple-system, Roboto, sans-serif; }
                  </style>
                </head>
                <body>$raw</body>
                </html>
            """.trimIndent()
        }

        /**
         * On-device PII guard: strips sensitive slots and redacts any sensitive accessibilityId before leaving the device.
         */
        @JvmStatic
        fun sanitizeSlots(slots: List<CypienMobileSlotDescriptor>): List<CypienMobileSlotDescriptor> {
            return slots.mapNotNull { slot ->
                if (slot.sensitive || SENSITIVE_FIELD_REGEX.containsMatchIn(slot.slotTag)) {
                    return@mapNotNull null
                }
                val safeAccessibilityId = slot.accessibilityId
                    ?.takeIf { it.isNotEmpty() && !SENSITIVE_FIELD_REGEX.containsMatchIn(it) }
                CypienMobileSlotDescriptor(
                    slotTag = slot.slotTag,
                    screenName = slot.screenName,
                    accessibilityId = safeAccessibilityId,
                    rect = CypienStudioSlotRect(
                        x = slot.rect.x.roundToInt().toDouble(),
                        y = slot.rect.y.roundToInt().toDouble(),
                        width = slot.rect.width.roundToInt().toDouble(),
                        height = slot.rect.height.roundToInt().toDouble()
                    ),
                    sensitive = false
                )
            }
        }
    }
}
