package io.cypien.sdk.emitters

import android.content.Context
import androidx.work.*
import io.cypien.sdk.core.CypienConfig
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/**
 * 3-tier backend emit strategy — Android mirror of iOS `Emitter.swift`.
 *
 * Tier 1 — immediate:  [emitImmediate] — fire-and-forget on background thread
 * Tier 2/3 — buffered: [enqueue] → flushed every [config.emitInterval] seconds
 */
internal class Emitter(
    private val ctx: Context,
    private val config: CypienConfig
) {
    private val buffer = CopyOnWriteArrayList<Map<String, Any>>()
    private val executor = Executors.newSingleThreadScheduledExecutor()
    private var timerFuture: ScheduledFuture<*>? = null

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
    }

    // MARK: - HTTP send (synchronous, runs on executor)

    private fun send(events: List<Map<String, Any>>, onComplete: (() -> Unit)? = null) {
        if (events.isEmpty()) { onComplete?.invoke(); return }

        try {
            val url = java.net.URL(config.endpointURL.toString())
            val conn = url.openConnection() as HttpURLConnection
            conn.apply {
                requestMethod = "POST"
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("X-Cypien-Api-Key", config.apiKey)
                setRequestProperty("X-Cypien-Client", "mobile_sdk")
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

        onComplete?.invoke()
    }

    internal fun buildBodyJson(events: List<Map<String, Any>>): JSONObject {
        val device = io.cypien.sdk.trackers.DeviceTracker.payloadDict(ctx)
        val eventsArray = JSONArray()
        events.forEach { event ->
            canonicalEvent(event, device)?.let { eventsArray.put(mapToJson(it)) }
        }
        return JSONObject().apply {
            put("protocolVersion", 3)
            put("batchId", java.util.UUID.randomUUID().toString())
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
        val properties = event["properties"] ?: return null
        return mapOf(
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
                setRequestProperty("X-Cypien-Client", "mobile_sdk")
                setRequestProperty("User-Agent", "CypienSDK-Android/1.0")
                doOutput = true
            }
            OutputStreamWriter(conn.outputStream).use { it.write(body) }
            if (conn.responseCode in 200..299) Result.success() else Result.retry()
        } catch (_: Exception) { Result.retry() }
    }
}
