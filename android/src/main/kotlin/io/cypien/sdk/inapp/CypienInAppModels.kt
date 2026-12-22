package io.cypien.sdk.inapp

import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/**
 * Supported GenUI in-app presentation modes.
 */
enum class CypienInAppPresentation(val wireValue: String) {
    POPUP("popup"),
    BOTTOM_SHEET("bottom_sheet"),
    BANNER("banner"),
    TOAST("toast"),
    INLINE_SLOT("inline_slot");

    companion object {
        @JvmStatic
        fun fromRaw(raw: String?): CypienInAppPresentation {
            val normalized = raw?.trim()?.lowercase()?.replace("-", "_") ?: return POPUP
            return when (normalized) {
                "popup", "modal", "dialog" -> POPUP
                "bottom_sheet", "bottomsheet", "sheet" -> BOTTOM_SHEET
                "banner", "top_banner" -> BANNER
                "toast", "snackbar" -> TOAST
                "inline_slot", "inlineslot", "inline", "slot" -> INLINE_SLOT
                else -> POPUP
            }
        }
    }
}

/**
 * GenUI in-app message served by `/sdk/v1/in-app/manifest` or pushed live from Studio.
 */
data class CypienInAppMessage @JvmOverloads constructor(
    val layerUid: String,
    val name: String,
    val presentation: CypienInAppPresentation,
    val html: String,
    val slotKey: String? = null,
    val screenPattern: String? = null,
    val maxShowCount: Int? = null,
    val cooldownHours: Double? = null
) {
    fun matchesScreen(screenName: String): Boolean {
        val pattern = screenPattern?.trim()
        if (pattern.isNullOrEmpty() || pattern == "*") return true
        if (pattern.equals(screenName, ignoreCase = true)) return true
        if (pattern.contains("*")) {
            val regexPattern = pattern.split("*").joinToString(".*") { Regex.escape(it) }
            val regex = Regex("^$regexPattern$", RegexOption.IGNORE_CASE)
            return regex.matches(screenName)
        }
        return screenName.contains(pattern, ignoreCase = true)
    }

    companion object {
        @JvmStatic
        fun fromJson(obj: JSONObject): CypienInAppMessage {
            val uid = obj.optString("layerUid")
                .ifEmpty { obj.optString("layer_uid") }
                .ifEmpty { obj.optString("uid") }
                .ifEmpty { obj.optString("id") }
                .ifEmpty { UUID.randomUUID().toString() }
            val name = obj.optString("name")
                .ifEmpty { obj.optString("title") }
                .ifEmpty { uid }
            val presentationRaw = obj.optString("presentation")
                .ifEmpty { obj.optString("presentation_mode") }
            val html = obj.optString("html", "")
            val slotKey = obj.optString("slotKey")
                .ifEmpty { obj.optString("slot_key") }
                .ifEmpty { null }
            val screenPattern = obj.optString("screenPattern")
                .ifEmpty { obj.optString("screen_pattern") }
                .ifEmpty { null }
            val maxShowCount = when {
                obj.has("maxShowCount") && !obj.isNull("maxShowCount") -> obj.optInt("maxShowCount")
                obj.has("max_show_count") && !obj.isNull("max_show_count") -> obj.optInt("max_show_count")
                else -> null
            }
            val cooldownHours = when {
                obj.has("cooldownHours") && !obj.isNull("cooldownHours") -> obj.optDouble("cooldownHours")
                obj.has("cooldown_hours") && !obj.isNull("cooldown_hours") -> obj.optDouble("cooldown_hours")
                else -> null
            }
            return CypienInAppMessage(
                layerUid = uid,
                name = name,
                presentation = CypienInAppPresentation.fromRaw(presentationRaw),
                html = html,
                slotKey = slotKey,
                screenPattern = screenPattern,
                maxShowCount = maxShowCount,
                cooldownHours = cooldownHours
            )
        }

        @JvmStatic
        fun parseManifest(jsonString: String): List<CypienInAppMessage> {
            val trimmed = jsonString.trim()
            if (trimmed.isEmpty()) return emptyList()
            val array: JSONArray = if (trimmed.startsWith("[")) {
                JSONArray(trimmed)
            } else {
                val root = JSONObject(trimmed)
                val payload = root.optJSONObject("data") ?: root
                payload.optJSONArray("messages")
                    ?: payload.optJSONArray("layers")
                    ?: payload.optJSONArray("items")
                    ?: JSONArray()
            }
            val out = ArrayList<CypienInAppMessage>(array.length())
            for (i in 0 until array.length()) {
                val item = array.optJSONObject(i) ?: continue
                out.add(fromJson(item))
            }
            return out
        }
    }
}

/**
 * Persists per-layer impression counts and cooldown timestamps in `io.cypien.sdk` SharedPreferences.
 */
class CypienInAppFrequencyStore(
    private val prefs: SharedPreferences? = null,
    private val nowSeconds: () -> Long = { System.currentTimeMillis() / 1000L }
) {
    private val inMemory = HashMap<String, Pair<Int, Long>>()

    @Synchronized
    fun canShow(message: CypienInAppMessage): Boolean {
        val record = readRecord(message.layerUid) ?: return true
        val (count, lastShownAt) = record

        val maxCount = message.maxShowCount
        if (maxCount != null && maxCount > 0 && count >= maxCount) {
            return false
        }

        val cooldownHours = message.cooldownHours
        if (cooldownHours != null && cooldownHours > 0.0) {
            val elapsed = nowSeconds() - lastShownAt
            val required = (cooldownHours * 3600.0).toLong()
            if (elapsed < required) {
                return false
            }
        }
        return true
    }

    @Synchronized
    fun recordImpression(layerUid: String) {
        val current = readRecord(layerUid)
        val nextCount = (current?.first ?: 0) + 1
        val now = nowSeconds()
        writeRecord(layerUid, nextCount, now)
    }

    @Synchronized
    fun showCount(layerUid: String): Int = readRecord(layerUid)?.first ?: 0

    @Synchronized
    fun lastShownAt(layerUid: String): Long? = readRecord(layerUid)?.second

    @Synchronized
    fun reset() {
        inMemory.clear()
        val p = prefs ?: return
        val editor = p.edit()
        for (key in p.all.keys) {
            if (key.startsWith(KEY_PREFIX)) {
                editor.remove(key)
            }
        }
        editor.apply()
    }

    private fun readRecord(layerUid: String): Pair<Int, Long>? {
        val p = prefs
        if (p == null) {
            return inMemory[layerUid]
        }
        val raw = p.getString(KEY_PREFIX + layerUid, null) ?: return null
        val parts = raw.split(":")
        if (parts.size != 2) return null
        val count = parts[0].toIntOrNull() ?: return null
        val ts = parts[1].toLongOrNull() ?: return null
        return count to ts
    }

    private fun writeRecord(layerUid: String, count: Int, ts: Long) {
        val p = prefs
        if (p == null) {
            inMemory[layerUid] = count to ts
            return
        }
        p.edit().putString(KEY_PREFIX + layerUid, "$count:$ts").apply()
    }

    companion object {
        private const val KEY_PREFIX = "cypien_inapp_freq_v1_"
    }
}
