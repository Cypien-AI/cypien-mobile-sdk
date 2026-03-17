package io.cypien.sdk.emitters

import android.content.Context
import androidx.work.*
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.EmitMode
import io.cypien.sdk.storage.StorageProvider
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * 3-tier emit strategy — Android mirror of iOS `Emitter.swift`.
 *
 * Tier 1 — immediate:  [emitImmediate] — fire-and-forget on background thread
 * Tier 2/3 — buffered: [enqueue] → flushed every [config.emitInterval] seconds
 *
 * Supports 3 emit modes via [EmitMode]:
 * - DUAL: Send to both Firebase GA4 and Cypien backend (default)
 * - GA4_ONLY: Send only to Firebase GA4 (auto-fallback to BACKEND_ONLY if Firebase unavailable)
 * - BACKEND_ONLY: Send only to Cypien backend
 */
internal class Emitter(
    private val ctx: Context,
    private val config: CypienConfig,
    private val storage: StorageProvider
) {
    private val buffer = CopyOnWriteArrayList<Map<String, Any>>()
    private val executor = Executors.newSingleThreadScheduledExecutor()
    private var timerFuture: ScheduledFuture<*>? = null

    /** Resolved emit mode — GA4_ONLY falls back to BACKEND_ONLY if Firebase unavailable */
    private val resolvedMode: EmitMode by lazy {
        when (config.emitMode) {
            EmitMode.GA4_ONLY -> {
                if (GA4Bridge.isAvailable()) {
                    log("EmitMode: GA4_ONLY — Firebase available")
                    EmitMode.GA4_ONLY
                } else {
                    log("EmitMode: GA4_ONLY requested but Firebase unavailable — falling back to BACKEND_ONLY")
                    EmitMode.BACKEND_ONLY
                }
            }
            else -> {
                log("EmitMode: ${config.emitMode}")
                config.emitMode
            }
        }
    }

    private val shouldSendGA4 get() = resolvedMode == EmitMode.DUAL || resolvedMode == EmitMode.GA4_ONLY
    private val shouldSendBackend get() = resolvedMode == EmitMode.DUAL || resolvedMode == EmitMode.BACKEND_ONLY

    // MARK: - Timer

    fun startPeriodicEmit() {
        timerFuture?.cancel(false)
        timerFuture = executor.scheduleWithFixedDelay(
            ::flushBuffer,
            config.emitInterval,
            config.emitInterval,
            TimeUnit.SECONDS
        )
    }

    fun stopPeriodicEmit() { timerFuture?.cancel(false) }

    // MARK: - Enqueue

    fun enqueue(event: Map<String, Any>) {
        buffer.add(event)
        log("Enqueued: ${event["event"]}")
    }

    // MARK: - Tier 1: Immediate

    fun emitImmediate(events: List<Map<String, Any>>) {
        val toSend = mutableListOf<Map<String, Any>>().apply {
            addAll(events)
            addAll(buffer)
        }
        buffer.clear()
        executor.submit { send(toSend) }
    }

    // MARK: - Tier 2/3: Periodic flush

    fun flushBuffer() {
        if (buffer.isEmpty()) return
        val toSend = buffer.toList()
        buffer.clear()
        send(toSend)
    }

    // MARK: - Background flush via WorkManager

    fun flushBackground() {
        if (buffer.isEmpty()) return
        val toSend = buffer.toList()
        buffer.clear()

        // GA4
        if (shouldSendGA4) {
            try { GA4Bridge.logEvents(toSend) } catch (_: Exception) {}
        }

        // Backend
        if (shouldSendBackend) {
            val bodyJson = buildBodyJson(toSend).toString()
            val data = workDataOf(
                EmitWorker.KEY_BODY    to bodyJson,
                EmitWorker.KEY_URL     to config.endpointURL.toString(),
                EmitWorker.KEY_API_KEY to config.apiKey
            )
            val request = OneTimeWorkRequestBuilder<EmitWorker>()
                .setInputData(data)
                .setConstraints(Constraints.Builder()
                    .setRequiredNetworkType(NetworkType.CONNECTED)
                    .build())
                .build()
            WorkManager.getInstance(ctx).enqueue(request)
            log("Background WorkManager emit: ${toSend.size} event(s)")
        } else {
            log("Background: ${toSend.size} event(s) sent to GA4 only")
        }
    }

    // MARK: - HTTP send (synchronous, runs on executor)

    private fun send(events: List<Map<String, Any>>, onComplete: (() -> Unit)? = null) {
        if (events.isEmpty()) { onComplete?.invoke(); return }

        // GA4
        if (shouldSendGA4) {
            try { GA4Bridge.logEvents(events) } catch (_: Exception) {}
        }

        // Backend
        if (shouldSendBackend) {
            try {
                val url = java.net.URL(config.endpointURL.toString())
                val conn = url.openConnection() as HttpURLConnection
                conn.apply {
                    requestMethod = "POST"
                    setRequestProperty("Content-Type", "application/json")
                    setRequestProperty("X-Cypien-Api-Key", config.apiKey)
                    setRequestProperty("User-Agent", "CypienSDK-Android/1.0")
                    doOutput = true
                    connectTimeout = 10_000
                    readTimeout    = 10_000
                }

                val body = buildBodyJson(events).toString()
                OutputStreamWriter(conn.outputStream).use { it.write(body) }

                val code = conn.responseCode
                if (code in 200..299) {
                    log("Sent ${events.size} event(s) → HTTP $code")
                } else {
                    log("Send failed HTTP $code — re-queuing")
                    requeue(events)
                }
                conn.disconnect()
            } catch (e: Exception) {
                log("Send error: ${e.message} — re-queuing")
                requeue(events)
            }
        } else {
            log("${events.size} event(s) sent to GA4 only")
        }

        onComplete?.invoke()
    }

    private fun buildBodyJson(events: List<Map<String, Any>>): JSONObject {
        val eventsArray = JSONArray()
        events.forEach { eventsArray.put(mapToJson(it)) }
        return JSONObject().apply {
            put("events",       eventsArray)
            put("sent_at",      System.currentTimeMillis())
            put("workspace_id", config.workspaceId)
            put("api_key",      config.apiKey)
            put("device",       mapToJson(io.cypien.sdk.trackers.DeviceTracker.payloadDict(ctx)))
            put("mobile",       true)
        }
    }

    private fun requeue(events: List<Map<String, Any>>) {
        buffer.addAll(0, events)
    }

    private fun mapToJson(map: Map<String, Any>): JSONObject {
        val json = JSONObject()
        map.forEach { (k, v) ->
            when (v) {
                is Map<*, *>  -> json.put(k, mapToJson(@Suppress("UNCHECKED_CAST")(v as Map<String, Any>)))
                is List<*>    -> {
                    val arr = JSONArray()
                    v.forEach { item ->
                        if (item is Map<*, *>) arr.put(mapToJson(@Suppress("UNCHECKED_CAST")(item as Map<String, Any>)))
                        else arr.put(item)
                    }
                    json.put(k, arr)
                }
                else          -> json.put(k, v)
            }
        }
        return json
    }

    private fun log(msg: String) = io.cypien.sdk.core.CypienSDK.log("[Emitter] $msg")
}

// MARK: - WorkManager Worker (background delivery)

internal class EmitWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {

    companion object {
        const val KEY_BODY    = "body"
        const val KEY_URL     = "url"
        const val KEY_API_KEY = "api_key"
    }

    override fun doWork(): Result {
        val body   = inputData.getString(KEY_BODY)    ?: return Result.failure()
        val urlStr = inputData.getString(KEY_URL)     ?: return Result.failure()
        val apiKey = inputData.getString(KEY_API_KEY) ?: return Result.failure()

        return try {
            val url  = java.net.URL(urlStr)
            val conn = url.openConnection() as HttpURLConnection
            conn.apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("X-Cypien-Api-Key", apiKey)
                setRequestProperty("User-Agent", "CypienSDK-Android/1.0")
                doOutput = true
            }
            OutputStreamWriter(conn.outputStream).use { it.write(body) }
            if (conn.responseCode in 200..299) Result.success() else Result.retry()
        } catch (_: Exception) { Result.retry() }
    }
}
