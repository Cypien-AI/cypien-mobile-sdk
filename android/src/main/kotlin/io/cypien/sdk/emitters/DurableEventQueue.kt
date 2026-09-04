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
        // ponytail: one same-process owner; use transactional storage if multi-process support is required.
        private val processLock = Any()
        @Volatile private var sharedInstance: DurableEventQueue? = null

        fun shared(storage: PrefsStorage): DurableEventQueue = synchronized(processLock) {
            sharedInstance ?: DurableEventQueue(storage).also { sharedInstance = it }
        }

        fun key(event: Map<String, Any>): String =
            "${event["event_id"] ?: ""}|${event["occurred_at"] ?: ""}"
    }

    private data class Entry(
        val queuedAt: Long,
        val event: Map<String, Any>,
        val encoded: String,
        val encodedBytes: Int
    )

    private var entries = mutableListOf<Entry>()
    var evictionCount: Int = 0
        private set

    init {
        synchronized(processLock) {
            entries = load().toMutableList()
            if (pruneLocked() || enforceLimitsLocked()) persistLocked()
        }
    }

    val count: Int
        get() = synchronized(processLock) {
            if (pruneLocked()) persistLocked()
            entries.size
        }

    val events: List<Map<String, Any>>
        get() = synchronized(processLock) {
            if (pruneLocked()) persistLocked()
            entries.map { it.event }
        }

    fun append(events: List<Map<String, Any>>): Int = synchronized(processLock) {
        pruneLocked()
        val before = evictionCount
        val timestamp = now()
        this.entries += events.map { entry(timestamp, it) }
        enforceLimitsLocked()
        persistLocked()
        evictionCount - before
    }

    fun batch(
        maxEvents: Int = 50,
        maxBytes: Int = 256 * 1024,
        bodyBytes: (List<Map<String, Any>>) -> Int?
    ): List<Map<String, Any>> = synchronized(processLock) {
        if (pruneLocked()) persistLocked()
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
        val keys = events.map(::key).toSet()
        if (entries.removeAll { keys.contains(key(it.event)) }) persistLocked()
    }

    fun clear() = synchronized(processLock) {
        entries.clear()
        storage.remove(STORAGE_KEY)
    }

    private fun pruneLocked(): Boolean {
        val cutoff = now() - MAX_AGE_MS
        val originalCount = entries.size
        entries.removeAll { it.queuedAt <= cutoff }
        evictionCount += originalCount - entries.size
        return entries.size != originalCount
    }

    private fun enforceLimitsLocked(): Boolean {
        var removeCount = (entries.size - MAX_EVENTS).coerceAtLeast(0)
        var bytes = encodedBytes(removeCount)
        while (bytes > MAX_BYTES && removeCount < entries.size) {
            val remainingCount = entries.size - removeCount
            bytes -= entries[removeCount].encodedBytes
            if (remainingCount > 1) bytes--
            removeCount++
        }
        if (removeCount == 0) return false
        entries.subList(0, removeCount).clear()
        evictionCount += removeCount
        return true
    }

    private fun persistLocked() {
        storage.setString(STORAGE_KEY, entries.joinToString(prefix = "[", postfix = "]") { it.encoded })
    }

    private fun entry(queuedAt: Long, event: Map<String, Any>): Entry {
        val copy = event.toMap()
        val encoded = JSONObject().apply {
            put("queued_at", queuedAt)
            put("event", mapToJson(copy))
        }.toString()
        return Entry(queuedAt, copy, encoded, encoded.toByteArray(Charsets.UTF_8).size)
    }

    private fun encodedBytes(skip: Int): Int {
        val remaining = entries.size - skip
        var bytes = 2 + (remaining - 1).coerceAtLeast(0)
        for (index in skip until entries.size) bytes += entries[index].encodedBytes
        return bytes
    }

    private fun encodedEntry(item: JSONObject, event: Map<String, Any>): Entry {
        val encoded = JSONObject().apply {
            put("queued_at", item.optLong("queued_at", 0))
            put("event", mapToJson(event))
        }.toString()
        return Entry(
            item.optLong("queued_at", 0),
            event,
            encoded,
            encoded.toByteArray(Charsets.UTF_8).size
        )
    }

    private fun load(): List<Entry> {
        val raw = storage.getString(STORAGE_KEY) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).mapNotNull { index ->
                val item = array.optJSONObject(index) ?: return@mapNotNull null
                val event = item.optJSONObject("event") ?: return@mapNotNull null
                encodedEntry(item, jsonToMap(event))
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
