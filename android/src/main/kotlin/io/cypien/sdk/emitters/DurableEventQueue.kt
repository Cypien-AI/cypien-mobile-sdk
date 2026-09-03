package io.cypien.sdk.emitters

import io.cypien.sdk.storage.PrefsStorage
import org.json.JSONArray
import org.json.JSONObject

/// Persistent FIFO for events waiting on the Collect V3 response.
internal class DurableEventQueue(
    private val storage: PrefsStorage,
    private val now: () -> Long = { System.currentTimeMillis() }
) {
    companion object {
        const val MAX_EVENTS = 10_000
        const val MAX_BYTES = 10 * 1024 * 1024
        const val MAX_AGE_MS = 7L * 24 * 60 * 60 * 1000
        private const val STORAGE_KEY = "cypien_collect_v3_event_queue"
        // ponytail: one process-wide lock; split by workspace only if throughput matters.
        private val processLock = Any()

        fun key(event: Map<String, Any>): String =
            "${event["event_id"] ?: ""}|${event["occurred_at"] ?: ""}"
    }

    private data class Entry(val queuedAt: Long, val event: Map<String, Any>)

    private var entries: List<Entry> = emptyList()
    var evictionCount: Int = 0
        private set

    init {
        synchronized(processLock) {
            reloadLocked()
            pruneLocked()
            enforceLimitsLocked()
            persistLocked()
        }
    }

    val count: Int
        get() = synchronized(processLock) {
            reloadLocked()
            pruneLocked()
            persistLocked()
            entries.size
        }

    val events: List<Map<String, Any>>
        get() = synchronized(processLock) {
            reloadLocked()
            pruneLocked()
            persistLocked()
            entries.map { it.event }
        }

    fun append(events: List<Map<String, Any>>): Int = synchronized(processLock) {
        reloadLocked()
        pruneLocked()
        val before = evictionCount
        val timestamp = now()
        this.entries += events.map { Entry(timestamp, it.toMap()) }
        enforceLimitsLocked()
        persistLocked()
        evictionCount - before
    }

    fun batch(
        maxEvents: Int = 50,
        maxBytes: Int = 256 * 1024,
        bodyBytes: (List<Map<String, Any>>) -> Int?
    ): List<Map<String, Any>> = synchronized(processLock) {
        reloadLocked()
        pruneLocked()
        persistLocked()
        val result = mutableListOf<Map<String, Any>>()
        for (entry in entries) {
            if (result.size >= maxEvents) break
            val candidate = result + entry.event
            val bytes = bodyBytes(candidate) ?: break
            if (bytes > maxBytes) break
            result += entry.event
        }
        result
    }

    fun remove(events: List<Map<String, Any>>) = synchronized(processLock) {
        reloadLocked()
        val keys = events.map(::key).toSet()
        entries = entries.filterNot { keys.contains(key(it.event)) }
        persistLocked()
    }

    fun clear() = synchronized(processLock) {
        entries = emptyList()
        storage.remove(STORAGE_KEY)
    }

    private fun reloadLocked() {
        entries = load()
    }

    private fun pruneLocked() {
        val cutoff = now() - MAX_AGE_MS
        val originalCount = entries.size
        entries = entries.filter { it.queuedAt > cutoff }
        evictionCount += originalCount - entries.size
    }

    private fun enforceLimitsLocked() {
        while (entries.size > MAX_EVENTS || encodedDataLocked().toString().toByteArray(Charsets.UTF_8).size > MAX_BYTES) {
            if (entries.isEmpty()) break
            entries = entries.drop(1)
            evictionCount++
        }
    }

    private fun persistLocked() {
        storage.setStringAndWait(STORAGE_KEY, encodedDataLocked().toString())
    }

    private fun encodedDataLocked(): JSONArray = JSONArray().apply {
        entries.forEach { entry ->
            put(JSONObject().apply {
                put("queued_at", entry.queuedAt)
                put("event", mapToJson(entry.event))
            })
        }
    }

    private fun load(): List<Entry> {
        val raw = storage.getString(STORAGE_KEY) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                val item = array.optJSONObject(index) ?: return@mapNotNull null
                val event = item.optJSONObject("event") ?: return@mapNotNull null
                Entry(item.optLong("queued_at", 0), jsonToMap(event))
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun jsonToMap(json: JSONObject): Map<String, Any> {
        val result = mutableMapOf<String, Any>()
        val keys = json.keys()
        while (keys.hasNext()) {
            val key = keys.next()
            result[key] = when (val value = json.get(key)) {
                is JSONObject -> jsonToMap(value)
                is JSONArray -> jsonToList(value)
                else -> value
            }
        }
        return result
    }

    private fun jsonToList(array: JSONArray): List<Any?> =
        (0 until array.length()).map { index ->
            when (val value = array.get(index)) {
                is JSONObject -> jsonToMap(value)
                is JSONArray -> jsonToList(value)
                else -> value
            }
        }
}

internal fun mapToJson(map: Map<String, Any>): JSONObject {
    val json = JSONObject()
    map.forEach { (key, value) -> json.put(key, jsonValue(value)) }
    return json
}

@Suppress("UNCHECKED_CAST")
private fun jsonValue(value: Any?): Any? = when (value) {
    is Map<*, *> -> mapToJson(value.mapKeys { it.key.toString() } as Map<String, Any>)
    is List<*> -> JSONArray().apply { value.forEach { put(jsonValue(it)) } }
    else -> value
}
