package io.cypien.sdk.core

import io.cypien.sdk.webview.CypienWebViewBridge
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

enum class CypienDiagnosticSeverity(val wireValue: String) {
    INFO("info"),
    WARN("warn"),
    ERROR("error");

    companion object {
        @JvmStatic
        fun fromWireValue(raw: String?): CypienDiagnosticSeverity = when (raw?.trim()?.lowercase()) {
            "info" -> INFO
            "warn", "warning" -> WARN
            else -> ERROR
        }
    }
}

data class CypienDiagnosticReport(
    val module: String,
    val severity: CypienDiagnosticSeverity,
    val errorCode: String,
    val message: String,
    val sdkVersion: String,
    val appVersion: String,
    val osVersion: String,
    val deviceId: String,
    val screenName: String? = null
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("module", module)
        put("severity", severity.wireValue)
        put("errorCode", errorCode)
        put("message", message)
        put("sdkVersion", sdkVersion)
        put("appVersion", appVersion)
        put("osVersion", osVersion)
        put("deviceId", deviceId)
        if (!screenName.isNullOrEmpty()) {
            put("screenName", screenName)
        }
    }
}

/**
 * Crash-proof, PII-free, rate-limited (max 10 reports / minute per device) remote diagnostics reporter.
 * Fire-and-forget `POST /sdk/v1/diagnostics` for internal SDK errors, timeouts, and WebView failures.
 */
class CypienDiagnostics(
    baseURL: String,
    private val apiKey: String = "",
    private val appId: String = "",
    private val sdkVersion: String = CypienWebViewBridge.SDK_VERSION,
    private val appVersion: String = "unknown",
    private val osVersion: String = "unknown",
    private val deviceIdProvider: () -> String = { "" },
    private val screenNameProvider: () -> String? = { null },
    private val enabledProvider: () -> Boolean = { true },
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val sender: ((url: String, headers: Map<String, String>, body: String) -> Unit)? = null
) {
    companion object {
        const val ENDPOINT_PATH = "/sdk/v1/diagnostics"
        const val MAX_REPORTS_PER_MINUTE = 10
        const val WINDOW_MS = 60_000L
        const val MAX_MESSAGE_LENGTH = 500
    }

    private val resolvedBaseURL: String = run {
        try {
            val u = URL(baseURL)
            val port = if (u.port != -1) ":${u.port}" else ""
            "${u.protocol}://${u.host}$port"
        } catch (_: Throwable) {
            baseURL.trimEnd('/')
        }
    }

    private val rateLock = Any()
    private val recentTimestamps = ArrayDeque<Long>()
    private val executor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "cypien-diagnostics").apply { isDaemon = true }
    }

    /**
     * Attempts to send a throttled, PII-free diagnostic report.
     * Returns `true` if accepted within the rate limit and dispatched; `false` if throttled or disabled.
     */
    @JvmOverloads
    fun report(
        module: String,
        severity: CypienDiagnosticSeverity = CypienDiagnosticSeverity.ERROR,
        errorCode: String,
        message: String,
        screenName: String? = null
    ): Boolean {
        return try {
            if (!enabledProvider()) return false
            if (!tryAcquireRateLimitSlot()) return false

            val sanitizedModule = sanitize(module, 64).ifEmpty { "sdk" }
            val sanitizedCode = sanitize(errorCode, 64).ifEmpty { "UNKNOWN" }
            val sanitizedMessage = sanitize(message, MAX_MESSAGE_LENGTH)
            val resolvedScreen = (screenName ?: screenNameProvider())
                ?.let { sanitize(it, 128) }
                ?.takeIf { it.isNotEmpty() }

            val report = CypienDiagnosticReport(
                module = sanitizedModule,
                severity = severity,
                errorCode = sanitizedCode,
                message = sanitizedMessage,
                sdkVersion = sdkVersion,
                appVersion = appVersion,
                osVersion = osVersion,
                deviceId = deviceIdProvider(),
                screenName = resolvedScreen
            )

            val url = "$resolvedBaseURL$ENDPOINT_PATH"
            val headers = LinkedHashMap<String, String>().apply {
                put("Content-Type", "application/json")
                put("X-Cypien-Client", "mobile_sdk")
                if (apiKey.isNotEmpty()) put("X-Cypien-Api-Key", apiKey)
                if (appId.isNotEmpty()) put("X-Cypien-App-Id", appId)
            }
            val body = report.toJson().toString()

            if (sender != null) {
                sender.invoke(url, headers, body)
                return true
            }

            executor.execute {
                postFireAndForget(url, headers, body)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun tryAcquireRateLimitSlot(): Boolean = synchronized(rateLock) {
        val current = nowMs()
        val cutoff = current - WINDOW_MS
        while (recentTimestamps.isNotEmpty() && recentTimestamps.first() <= cutoff) {
            recentTimestamps.removeFirst()
        }
        if (recentTimestamps.size >= MAX_REPORTS_PER_MINUTE) {
            return false
        }
        recentTimestamps.addLast(current)
        true
    }

    private fun postFireAndForget(url: String, headers: Map<String, String>, body: String) {
        var conn: HttpURLConnection? = null
        try {
            conn = (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 5_000
                readTimeout = 5_000
                doOutput = true
                for ((k, v) in headers) setRequestProperty(k, v)
            }
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            conn.responseCode
        } catch (_: Throwable) {
            // Crash-proof fire-and-forget
        } finally {
            try {
                conn?.disconnect()
            } catch (_: Throwable) {
            }
        }
    }

    private fun sanitize(value: String, maxLength: Int): String {
        val cleaned = value.replace('\r', ' ').replace('\n', ' ').trim()
        return if (cleaned.length <= maxLength) cleaned else cleaned.substring(0, maxLength)
    }
}
