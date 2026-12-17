package io.cypien.sdk.emitters

import android.content.Context
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.PropertySanitizer
import io.cypien.sdk.core.WorkspaceSettingsFetcher
import io.cypien.sdk.storage.StorageProvider
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.Random
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** Durable, bounded Collect V3 delivery for Android. */
internal class Emitter(
    private val ctx: Context,
    private val config: CypienConfig,
    queueOverride: DurableEventQueue? = null,
    retryAttemptStart: Int = 0,
    private val telemetryEnabled: () -> Boolean = { true },
    private val flushIntervalSecProvider: () -> Long = { config.emitInterval },
    private val maxBatchSizeProvider: () -> Int = { 50 },
    private val diagnostics: io.cypien.sdk.core.CypienDiagnostics? = null
) {
    private val queue = queueOverride ?: DurableEventQueue.shared(StorageProvider(ctx).prefs)
    private val executor = Executors.newSingleThreadScheduledExecutor()
    private var timerFuture: ScheduledFuture<*>? = null
    private var retryAttempt = retryAttemptStart
    private var retryFuture: ScheduledFuture<*>? = null
    @Volatile private var flushFuture: Future<*>? = null
    @Volatile private var activeConnection: HttpURLConnection? = null

    init {
        if (queue.evictionCount > 0) log("Evicted ${queue.evictionCount} expired/capacity event(s) while loading")
    }

    fun startPeriodicEmit() {
        timerFuture?.cancel(false)
        val intervalSec = flushIntervalSecProvider().coerceAtLeast(1L)
        timerFuture = executor.scheduleWithFixedDelay(
            ::flushBuffer,
            intervalSec,
            intervalSec,
            TimeUnit.SECONDS
        )
    }

    fun stopPeriodicEmit() {
        timerFuture?.cancel(false)
        retryFuture?.cancel(false)
        retryFuture = null
        flushFuture?.cancel(true)
        activeConnection?.disconnect()
    }

    fun enqueue(event: Map<String, Any>) {
        if (!telemetryEnabled()) return
        val canonical = canonicalEvent(event, io.cypien.sdk.trackers.DeviceTracker.payloadDict(ctx))
        if (canonical == null) {
            log("Dropped invalid event before persistence")
            return
        }
        val evicted = queue.append(listOf(canonical))
        if (evicted > 0) log("Evicted $evicted queued event(s)")
        log("Enqueued: ${canonical["event_name"]}")
    }

    fun emitImmediate(events: List<Map<String, Any>>) {
        if (!telemetryEnabled()) return
        val device = io.cypien.sdk.trackers.DeviceTracker.payloadDict(ctx)
        val canonical = events.mapNotNull { canonicalEvent(it, device) }
        val evicted = queue.append(canonical)
        if (evicted > 0) log("Evicted $evicted queued event(s)")
        flushBuffer()
    }

    fun flushBuffer() {
        if (!telemetryEnabled()) return
        flushFuture = executor.submit { sendQueued() }
    }

    /** Enqueues a process-safe worker; the worker reloads this same persisted queue. */
    fun flushBackground() {
        if (!telemetryEnabled()) return
        if (queue.count == 0) return
        val data = workDataOf(
            EmitWorker.KEY_URL to config.endpointURL.toString(),
            EmitWorker.KEY_API_KEY to config.apiKey
        )
        val request = OneTimeWorkRequestBuilder<EmitWorker>()
            .setInputData(data)
            .setInitialDelay(RetryPolicy.delayMillis(1), TimeUnit.MILLISECONDS)
            .setConstraints(Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .build())
            .build()
        WorkManager.getInstance(ctx).enqueueUniqueWork(
            EmitWorker.UNIQUE_NAME,
            ExistingWorkPolicy.KEEP,
            request
        )
        log("Background WorkManager delivery scheduled")
    }

    fun clearQueue() { queue.clear() }

    /** Synchronous worker entry point; one call drains batches until a retry is needed. */
    internal fun flushNow(): FlushResult {
        if (!telemetryEnabled()) return FlushResult.Empty
        var sentAny = false
        while (telemetryEnabled()) {
            val events = nextBatch() ?: run {
                val oversized = queue.events.firstOrNull()
                if (oversized != null) {
                    queue.remove(listOf(oversized))
                    log("Removed queued event that exceeds the 256 KiB batch limit")
                    return@run emptyList()
                }
                return if (sentAny) FlushResult.Sent else FlushResult.Empty
            }
            if (events.isEmpty()) continue
            when (val result = sendBatch(events)) {
                BatchResult.Sent -> {
                    sentAny = true
                    retryAttempt = 0
                }
                is BatchResult.Retry -> {
                    retryAttempt++
                    return FlushResult.Retry(
                        result.delayMillis ?: RetryPolicy.delayMillis(retryAttempt),
                        retryAttempt
                    )
                }
            }
        }
        return if (sentAny) FlushResult.Sent else FlushResult.Empty
    }

    internal fun applyResponse(
        responseBody: String,
        events: List<Map<String, Any>>,
        batchId: String
    ): Boolean {
        return try {
            val body = JSONObject(responseBody)
            if (body.optString("batchId") != batchId) return false
            val results = body.optJSONArray("results") ?: return false
            if (results.length() != events.size) return false

            val eventById = events.associateBy { it["event_id"]?.toString() ?: "" }
            if (eventById.size != events.size) return false
            val seen = mutableSetOf<String>()
            val removable = mutableListOf<Map<String, Any>>()
            val counts = mutableMapOf("accepted" to 0, "duplicate" to 0, "rejected" to 0, "retryable" to 0)

            for (index in 0 until results.length()) {
                val result = results.optJSONObject(index) ?: return false
                val eventId = result.optString("eventId", "")
                val status = result.optString("status", "")
                if (!eventById.containsKey(eventId) || !seen.add(eventId) || !counts.containsKey(status)) return false
                counts[status] = counts.getValue(status) + 1
                if (status != "retryable") removable += eventById.getValue(eventId)
            }

            val responseCounts = listOf("accepted", "duplicate", "rejected", "retryable").map {
                if (!body.has(it)) return false
                body.optInt(it, -1)
            }
            val expectedCounts = listOf(
                counts.getValue("accepted"), counts.getValue("duplicate"),
                counts.getValue("rejected"), counts.getValue("retryable")
            )
            if (responseCounts != expectedCounts || responseCounts.sum() != events.size) return false
            if (!body.has("serverTimeMicros")) return false

            queue.remove(removable)
            if (counts.getValue("rejected") > 0) {
                log("Removed ${counts.getValue("rejected")} permanently rejected event(s)")
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    internal fun queuedEventCount(): Int = queue.count

    private fun sendQueued() {
        if (!telemetryEnabled()) return
        when (val result = flushNow()) {
            FlushResult.Empty, FlushResult.Sent -> Unit
            is FlushResult.Retry -> if (telemetryEnabled()) scheduleRetry(result.delayMillis)
        }
    }

    private fun scheduleRetry(delayMillis: Long) {
        retryFuture?.cancel(false)
        retryFuture = executor.schedule(::sendQueued, delayMillis.coerceIn(1, RetryPolicy.MAX_DELAY_MS), TimeUnit.MILLISECONDS)
    }

    private fun nextBatch(): List<Map<String, Any>>? {
        val maxEvents = maxBatchSizeProvider().coerceAtLeast(1)
        val events = queue.batch(maxEvents = maxEvents) { candidate ->
            buildBodyJson(candidate).toString().toByteArray(Charsets.UTF_8).size
        }
        return events.takeIf { it.isNotEmpty() }
    }

    private fun sendBatch(events: List<Map<String, Any>>): BatchResult {
        val body = buildBodyJson(events)
        val connection = try {
            (URL(config.endpointURL.toString()).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                if (config.apiKey.isNotEmpty()) {
                    setRequestProperty("X-Cypien-Api-Key", config.apiKey)
                }
                ctx.packageName?.takeIf { it.isNotEmpty() }?.let {
                    setRequestProperty("X-Cypien-App-Id", it)
                }
                setRequestProperty("X-Cypien-Client", "mobile_sdk")
                setRequestProperty("User-Agent", "CypienSDK-Android/2.0.0")
                doOutput = true
                connectTimeout = 10_000
                readTimeout = 10_000
            }
        } catch (error: Exception) {
            log("Send setup error: ${error.message} — retaining queued events")
            diagnostics?.report(
                module = "emitter",
                severity = io.cypien.sdk.core.CypienDiagnosticSeverity.ERROR,
                errorCode = "COLLECT_SETUP_ERROR",
                message = "Collect setup error: ${error.message ?: error.javaClass.simpleName}"
            )
            return BatchResult.Retry(null)
        }
        activeConnection = connection

        return try {
            if (!telemetryEnabled()) return BatchResult.Retry(null)
            connection.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val code = connection.responseCode
            val responseBody = (if (code in 200..299) connection.inputStream else connection.errorStream)
                ?.bufferedReader()?.use { it.readText() }
            if (code in 200..299 && responseBody != null && applyResponse(responseBody, events, body.getString("batchId"))) {
                log("Sent ${events.size} event(s) → HTTP $code")
                BatchResult.Sent
            } else {
                log("Send failed HTTP $code — retaining queued events")
                BatchResult.Retry(retryAfter(connection))
            }
        } catch (error: Exception) {
            if (telemetryEnabled()) log("Send error: ${error.message} — retaining queued events")
            BatchResult.Retry(null)
        } finally {
            connection.disconnect()
            if (activeConnection === connection) activeConnection = null
        }
    }

    internal fun buildBodyJson(events: List<Map<String, Any>>): JSONObject {
        val device = io.cypien.sdk.trackers.DeviceTracker.payloadDict(ctx)
        val canonicalEvents = events.mapNotNull { canonicalEvent(it, device) }
        val first = canonicalEvents.firstOrNull() ?: emptyMap()
        val batchId = java.util.UUID.randomUUID().toString()
        val requestId = java.util.UUID.randomUUID().toString()
        val sentAt = System.currentTimeMillis()

        val platform = first["platform"]?.toString() ?: "android"
        val anonymousId = first["anonymous_id"]?.toString() ?: ""
        val appVersion = first["app_version"]?.toString() ?: device["app_version"]?.toString() ?: "unknown"
        val appBuild = first["app_build"]?.toString() ?: device["build_number"]?.toString() ?: "unknown"
        val sdkVersion = first["sdk_version"]?.toString() ?: "2.0.0"
        val osVersion = first["os_version"]?.toString() ?: device["os_version"]?.toString() ?: "unknown"
        val deviceModel = first["device_model"]?.toString() ?: device["device_model"]?.toString() ?: "unknown"
        val sessionId = first["session_id"]?.toString() ?: ""

        val sessionContext = JSONObject().apply {
            put("platform", platform)
            put("session_id", sessionId)
            put("client_id", anonymousId)
            put("anonymous_id", anonymousId)
            put("app_version", appVersion)
            put("app_build", appBuild)
            put("sdk_version", sdkVersion)
            put("os_version", osVersion)
            put("device_model", deviceModel)
            first["session_number"]?.let { put("session_number", it) }
        }

        val eventsArray = JSONArray()
        canonicalEvents.forEach { ev ->
            val params = mutableMapOf<String, Any>()
            @Suppress("UNCHECKED_CAST")
            (ev["properties"] as? Map<String, Any>)?.let { params.putAll(it) }
            params["session_id"] = ev["session_id"] ?: ""
            params["app_version"] = ev["app_version"] ?: appVersion
            params["app_build"] = ev["app_build"] ?: appBuild
            params["sdk_version"] = ev["sdk_version"] ?: sdkVersion
            ev["os_version"]?.let { params["os_version"] = it }
            ev["device_model"]?.let { params["device_model"] = it }
            ev["session_number"]?.let { params["session_number"] = it }
            ev["engagement_time_msec"]?.let { params["engagement_time_msec"] = it }
            ev["screen_name"]?.let { if (!params.containsKey("screen_name")) params["screen_name"] = it }
            ev["screen_class"]?.let { if (!params.containsKey("screen_class")) params["screen_class"] = it }

            val timestampMicros = ev["timestamp_micros"]?.toString()?.takeIf { it.isNotEmpty() }
                ?: (sentAt * 1000L).toString()

            val wire = JSONObject().apply {
                put("eventId", ev["event_id"]?.toString() ?: "")
                put("name", ev["event_name"]?.toString() ?: "")
                put("timestampMicros", timestampMicros)
                put("params", mapToJson(PropertySanitizer.sanitize(params)))
                @Suppress("UNCHECKED_CAST")
                (ev["user_properties"] as? Map<String, Any>)?.takeIf { it.isNotEmpty() }?.let {
                    put("userProperties", mapToJson(PropertySanitizer.sanitize(it)))
                }
            }
            eventsArray.put(wire)
        }

        return JSONObject().apply {
            put("batchId", batchId)
            val wsInt = config.workspaceId.toIntOrNull()
            if (wsInt != null) {
                put("workspaceId", wsInt)
            } else if (config.workspaceId.isNotEmpty()) {
                put("workspaceId", config.workspaceId)
            }
            put("clientId", anonymousId)
            put("anonymousId", anonymousId)
            first["user_id"]?.toString()?.takeIf { it.isNotEmpty() }?.let { put("userId", it) }
            put("platform", platform)
            put("appVersion", appVersion)
            put("appBuild", appBuild)
            put("sdkVersion", sdkVersion)
            put("osVersion", osVersion)
            put("deviceModel", deviceModel)
            put("request_id", requestId)
            put("sent_at", sentAt)
            put("sessionContext", sessionContext)
            put("events", eventsArray)
        }
    }

    private fun canonicalEvent(
        event: Map<String, Any>,
        device: Map<String, Any>
    ): Map<String, Any>? {
        val eventId = event["event_id"] ?: return null
        val eventName = event["event_name"] ?: return null
        val occurredAt = event["occurred_at"] ?: return null
        val sessionId = event["session_id"] ?: return null
        val anonymousId = event["anonymous_id"] ?: return null
        val platform = event["platform"] ?: return null
        val appVersion = event["app_version"] ?: device["app_version"] ?: return null
        val appBuild = event["app_build"] ?: device["build_number"] ?: return null
        val sdkVersion = event["sdk_version"] ?: return null
        val properties = (event["properties"] as? Map<*, *>)?.let(PropertySanitizer::sanitize) ?: return null
        val canonical = mutableMapOf<String, Any>(
            "event_id" to eventId,
            "event_name" to eventName,
            "occurred_at" to occurredAt,
            "session_id" to sessionId,
            "anonymous_id" to anonymousId,
            "platform" to platform,
            "app_version" to appVersion,
            "app_build" to appBuild,
            "sdk_version" to sdkVersion,
            "properties" to properties
        )
        event["user_id"]?.let { canonical["user_id"] = it }
        event["timestamp_micros"]?.let { canonical["timestamp_micros"] = it }
        (event["os_version"] ?: device["os_version"])?.let { canonical["os_version"] = it }
        (event["device_model"] ?: device["device_model"])?.let { canonical["device_model"] = it }
        event["screen_name"]?.let { canonical["screen_name"] = it }
        event["screen_class"]?.let { canonical["screen_class"] = it }
        event["session_number"]?.let { canonical["session_number"] = it }
        event["engagement_time_msec"]?.let { canonical["engagement_time_msec"] = it }
        (event["user_properties"] as? Map<*, *>)?.let {
            canonical["user_properties"] = PropertySanitizer.sanitize(it)
        }
        return canonical
    }

    private fun retryAfter(connection: HttpURLConnection): Long? {
        val value = connection.getHeaderField("Retry-After")?.trim() ?: return null
        value.toLongOrNull()?.takeIf { it >= 0 }?.let {
            return (it * 1000).coerceIn(1000, RetryPolicy.MAX_DELAY_MS)
        }
        val formatter = SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss zzz", Locale.US)
        val date = formatter.parse(value) ?: return null
        return (date.time - System.currentTimeMillis()).coerceIn(1000, RetryPolicy.MAX_DELAY_MS)
    }

    private fun log(msg: String) = io.cypien.sdk.core.CypienSDK.log("[Emitter] $msg")

    internal sealed class FlushResult {
        object Empty : FlushResult()
        object Sent : FlushResult()
        data class Retry(val delayMillis: Long, val attempt: Int) : FlushResult()
    }

    private sealed class BatchResult {
        object Sent : BatchResult()
        data class Retry(val delayMillis: Long?) : BatchResult()
    }
}

internal object RetryPolicy {
    const val MAX_DELAY_MS = 5 * 60 * 1000L

    fun delayMillis(attempt: Int, random: Double = Random().nextDouble()): Long {
        val exponent = (attempt - 1).coerceIn(0, 9)
        val base = (1000L shl exponent).coerceAtMost(MAX_DELAY_MS)
        return if (base == 1000L) 1000L else (1000 + ((base - 1000) * random.coerceIn(0.0, 1.0))).toLong()
    }
}

// MARK: - WorkManager Worker (background delivery)

internal class EmitWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {
    companion object {
        const val UNIQUE_NAME = "io.cypien.sdk.collect-v3-delivery"
        const val KEY_URL = "url"
        const val KEY_API_KEY = "api_key"
        const val KEY_ATTEMPT = "attempt"
    }

    override fun doWork(): Result {
        val url = inputData.getString(KEY_URL) ?: return Result.failure()
        val apiKey = inputData.getString(KEY_API_KEY) ?: return Result.failure()
        val attempt = inputData.getInt(KEY_ATTEMPT, 0)
        val emitter = Emitter(
            applicationContext,
            CypienConfig(workspaceId = "background", apiKey = apiKey, endpointURL = URL(url)),
            retryAttemptStart = attempt,
            telemetryEnabled = {
                val telemetry = applicationContext.getSharedPreferences(CypienSDK.TELEMETRY_PREFS_NAME, Context.MODE_PRIVATE)
                val privacy = applicationContext.getSharedPreferences(CypienSDK.STORAGE_PREFS_NAME, Context.MODE_PRIVATE)
                telemetry.getBoolean(WorkspaceSettingsFetcher.TELEMETRY_RESOLVED_KEY, false) &&
                    telemetry.getBoolean(WorkspaceSettingsFetcher.TELEMETRY_ENABLED_KEY, false) &&
                    telemetry.getBoolean(CypienSDK.TRACKING_CONSENT_KEY, false) &&
                    privacy.getString(CypienSDK.OPT_OUT_KEY, "false") != "true"
            }
        )
        return when (val result = emitter.flushNow()) {
            Emitter.FlushResult.Empty, Emitter.FlushResult.Sent -> Result.success()
            is Emitter.FlushResult.Retry -> {
                val request = OneTimeWorkRequestBuilder<EmitWorker>()
                    .setInputData(workDataOf(
                        KEY_URL to url,
                        KEY_API_KEY to apiKey,
                        KEY_ATTEMPT to result.attempt
                    ))
                    .setInitialDelay(result.delayMillis.coerceIn(1, RetryPolicy.MAX_DELAY_MS), TimeUnit.MILLISECONDS)
                    .setConstraints(Constraints.Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .build())
                    .build()
                WorkManager.getInstance(applicationContext).enqueueUniqueWork(
                    UNIQUE_NAME,
                    ExistingWorkPolicy.REPLACE,
                    request
                )
                Result.success()
            }
        }
    }
}
