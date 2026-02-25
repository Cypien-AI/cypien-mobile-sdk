package io.cypien.sdk.core

import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Fetches and caches [CypienWorkspaceSettings] from the Cypien backend.
 *
 * Android mirror of iOS `WorkspaceSettingsFetcher.swift`.
 *
 * Endpoint: GET {baseURL}/script/workspace/conversion-settings?workspace_id=...
 * Cache: SharedPreferences, TTL 1 hour. Cached value used immediately on next launch
 * while a fresh fetch runs in background (stale-while-revalidate).
 */
internal class WorkspaceSettingsFetcher(
    private val workspaceId: String,
    endpointURL: String,
    private val prefs: SharedPreferences
) {
    companion object {
        private const val CACHE_DATA_KEY = "cypien_ws_settings_v1"
        private const val CACHE_TTL_KEY  = "cypien_ws_settings_ttl_v1"
        private const val CACHE_TTL_MS   = 3600_000L // 1 hour
    }

    // Strip path/query from endpointURL to get base host
    private val baseURL: String = run {
        val url = URL(endpointURL)
        "${url.protocol}://${url.host}${if (url.port != -1) ":${url.port}" else ""}"
    }

    // ── Cached (synchronous, instant) ─────────────────────────────────────────

    /** Returns last successfully fetched settings, or null if never fetched. */
    fun cachedSettings(): CypienWorkspaceSettings? {
        val json = prefs.getString(CACHE_DATA_KEY, null) ?: return null
        return runCatching { parseDTO(JSONObject(json)) }.getOrNull()
    }

    val isCacheFresh: Boolean
        get() {
            val ts = prefs.getLong(CACHE_TTL_KEY, 0L)
            return ts > 0 && (System.currentTimeMillis() - ts) < CACHE_TTL_MS
        }

    // ── Remote fetch ──────────────────────────────────────────────────────────

    /** Fetches fresh settings from the backend. Persists result to cache on success. */
    suspend fun fetch(): CypienWorkspaceSettings? = withContext(Dispatchers.IO) {
        val url = "$baseURL/script/workspace/conversion-settings?workspace_id=$workspaceId"
        runCatching {
            val conn = URL(url).openConnection() as HttpURLConnection
            conn.apply {
                requestMethod  = "GET"
                setRequestProperty("Accept", "application/json")
                connectTimeout = 10_000
                readTimeout    = 10_000
            }
            if (conn.responseCode != 200) { conn.disconnect(); return@runCatching null }
            val body = conn.inputStream.bufferedReader().readText()
            conn.disconnect()
            val dto = JSONObject(body)
            val settings = parseDTO(dto)
            prefs.edit()
                .putString(CACHE_DATA_KEY, body)
                .putLong(CACHE_TTL_KEY, System.currentTimeMillis())
                .apply()
            settings
        }.getOrNull()
    }

    // ── DTO parser — mirrors IScriptConstants (prebuild/interface.ts) ─────────

    private fun parseDTO(root: JSONObject): CypienWorkspaceSettings {
        val ps   = root.optJSONObject("pageSettings")
        val cs   = root.optJSONObject("conversionSettings")

        // pageSettings
        val excludeList: List<String> = ps?.optString("excludePaths", "")
            ?.split(",")
            ?.map { it.trim() }
            ?.filter { it.isNotEmpty() }
            ?: emptyList()

        val pages: List<CypienPageRule> = ps?.optJSONArray("pages").toList().mapNotNull { obj ->
            val screenType = enumByValueOrNull<CypienScreenType>(obj.optString("type"))
                ?: return@mapNotNull null
            val match = enumByValueOrNull<CypienPathMatchType>(obj.optString("match"))
                ?: CypienPathMatchType.CONTAINS
            CypienPageRule(path = obj.optString("path"), matchType = match, type = screenType)
        }

        // conversionSettings.pages → screens
        val screens: List<CypienScreenConversionRule> =
            cs?.optJSONArray("pages").toList().mapNotNull { obj ->
                val evt = enumByValueOrNull<CypienGA4EventType>(obj.optString("type"))
                    ?: return@mapNotNull null
                CypienScreenConversionRule(type = evt, path = obj.optString("url"))
            }

        // conversionSettings.buttons → elements
        val elements: List<CypienElementConversionRule> =
            cs?.optJSONArray("buttons").toList().mapNotNull { obj ->
                val evt = enumByValueOrNull<CypienGA4EventType>(obj.optString("type"))
                    ?: return@mapNotNull null
                val id  = obj.optString("xPath").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                CypienElementConversionRule(type = evt, elementId = id)
            }

        // conversionSettings.forms → forms
        val forms: List<CypienFormConversionRule> =
            cs?.optJSONArray("forms").toList().mapNotNull { obj ->
                val evt = enumByValueOrNull<CypienGA4EventType>(obj.optString("type"))
                    ?: return@mapNotNull null
                val fid = obj.optString("xPath").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                val trackFields = obj.optJSONObject("extraData")
                    ?.optBoolean("trackFieldDetails", false) ?: false
                CypienFormConversionRule(
                    type = evt, formId = fid,
                    name = obj.optString("name").takeIf { it.isNotEmpty() },
                    trackFieldDetails = trackFields
                )
            }

        // conversionSettings.fetchs → networkPatterns
        val networkPatterns: List<CypienNetworkConversionRule> =
            cs?.optJSONArray("fetchs").toList().map { obj ->
                val evt = obj.optString("type").takeIf { it.isNotEmpty() }
                    ?.let { enumByValueOrNull<CypienGA4EventType>(it) }
                CypienNetworkConversionRule(type = evt, urlPattern = obj.optString("query"))
            }

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(excludePaths = excludeList, pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(
                screens = screens,
                elements = elements,
                forms = forms,
                networkPatterns = networkPatterns
            )
        )
    }

    // ── Helpers ────────────────────────────────────────────────────────────────

    private fun JSONArray?.toList(): List<JSONObject> {
        if (this == null) return emptyList()
        return (0 until length()).mapNotNull { optJSONObject(it) }
    }

    private inline fun <reified T : Enum<T>> enumByValueOrNull(value: String): T? =
        enumValues<T>().firstOrNull {
            it.name.equals(value.uppercase().replace("-", "_"), ignoreCase = true)
        }
}
