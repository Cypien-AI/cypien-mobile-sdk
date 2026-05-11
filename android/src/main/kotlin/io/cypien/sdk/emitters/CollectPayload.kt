package io.cypien.sdk.emitters

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * GA4-style event payload sent to `POST /script/collect`.
 * Wire format mirrors `CollectEvent` in `cypien-cro-client-script/src/trackers/collectTracker.ts`.
 *
 * Android counterpart of iOS `CollectPayload.swift`.
 */
internal data class CollectEvent(
    val eventId: String,
    val name: String,
    val timestampMicros: String,
    val params: Map<String, Any?>,
    val userProperties: Map<String, Any?>?
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("eventId", eventId)
        put("name", name)
        put("timestampMicros", timestampMicros)
        put("params", JsonCodec.mapToJson(params))
        userProperties?.let { put("userProperties", JsonCodec.mapToJson(it)) }
    }

    companion object {
        fun fromJson(obj: JSONObject): CollectEvent {
            val params = JsonCodec.jsonToMap(obj.optJSONObject("params") ?: JSONObject())
            val up = obj.optJSONObject("userProperties")?.let { JsonCodec.jsonToMap(it) }
            return CollectEvent(
                eventId = obj.getString("eventId"),
                name = obj.getString("name"),
                timestampMicros = obj.getString("timestampMicros"),
                params = params,
                userProperties = up
            )
        }
    }
}

/**
 * Batch envelope POSTed to `/script/collect`. Backend DTO: `CollectBatchDto`.
 */
internal data class CollectBatch(
    val workspaceId: Int,
    val clientId: String,
    val userId: String?,
    val events: List<CollectEvent>
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("workspaceId", workspaceId)
        put("clientId", clientId)
        userId?.let { put("userId", it) }
        val arr = JSONArray()
        events.forEach { arr.put(it.toJson()) }
        put("events", arr)
    }
}

/**
 * Recursive Map ↔ JSON conversion that preserves heterogeneous types
 * (Bool / Int / Long / Double / String / null / Map / List).
 */
internal object JsonCodec {

    fun mapToJson(map: Map<String, Any?>): JSONObject {
        val json = JSONObject()
        for ((k, v) in map) json.put(k, toJsonValue(v))
        return json
    }

    @Suppress("UNCHECKED_CAST")
    fun toJsonValue(v: Any?): Any {
        return when (v) {
            null            -> JSONObject.NULL
            is Map<*, *>    -> mapToJson(v as Map<String, Any?>)
            is List<*>      -> JSONArray().also { arr -> v.forEach { arr.put(toJsonValue(it)) } }
            is Array<*>     -> JSONArray().also { arr -> v.forEach { arr.put(toJsonValue(it)) } }
            is Boolean,
            is Int, is Long, is Short, is Byte,
            is Float, is Double,
            is String -> v
            else      -> v.toString()
        }
    }

    fun jsonToMap(obj: JSONObject): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            out[k] = fromJsonValue(obj.opt(k))
        }
        return out
    }

    private fun fromJsonValue(v: Any?): Any? = when (v) {
        null, JSONObject.NULL -> null
        is JSONObject         -> jsonToMap(v)
        is JSONArray          -> (0 until v.length()).map { fromJsonValue(v.opt(it)) }
        else                  -> v
    }
}

internal fun newEventId(): String = UUID.randomUUID().toString()
