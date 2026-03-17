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

        // sdkSettings (remote-controlled behavior)
        val sdk = root.optJSONObject("sdkSettings")
        val sdkSettings = if (sdk != null) parseSdkSettings(sdk) else CypienSDKSettings()

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(excludePaths = excludeList, pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(
                screens = screens,
                elements = elements,
                forms = forms,
                networkPatterns = networkPatterns
            ),
            sdkSettings = sdkSettings
        )
    }

    // ── SDK Settings parser ────────────────────────────────────────────────────

    private fun parseSdkSettings(sdk: JSONObject): CypienSDKSettings {
        val trackers = sdk.optJSONObject("enabledTrackers")
        val segment = sdk.optJSONObject("segmentConfig")
        val pattern = sdk.optJSONObject("patternConfig")
        val bounceRisk = sdk.optJSONObject("bounceRiskThresholds")
        val intent = sdk.optJSONObject("intentThresholds")

        return CypienSDKSettings(
            emitMode = sdk.optString("emitMode").takeIf { it.isNotEmpty() },
            emitInterval = if (sdk.has("emitInterval")) sdk.optLong("emitInterval") else null,
            enabledTrackers = CypienTrackerConfig(
                touch = trackers?.optBoolean("touch", true) ?: true,
                scroll = trackers?.optBoolean("scroll", true) ?: true,
                form = trackers?.optBoolean("form", true) ?: true,
                error = trackers?.optBoolean("error", true) ?: true,
                network = trackers?.optBoolean("network", false) ?: false,
                device = trackers?.optBoolean("device", true) ?: true
            ),
            segmentConfig = CypienSegmentConfig(
                detailOrientedMinDuration = segment?.optLong("detailOrientedMinDuration", 120_000L) ?: 120_000L,
                quickScannerMaxPagesPerMin = segment?.optDouble("quickScannerMaxPagesPerMin", 4.0) ?: 4.0,
                decayFactor = segment?.optDouble("decayFactor", 0.85) ?: 0.85,
                minConfidence = segment?.optDouble("minConfidence", 0.3) ?: 0.3
            ),
            patternConfig = CypienPatternConfig(
                decayFactor = pattern?.optDouble("decayFactor", 0.85) ?: 0.85,
                minConfidence = pattern?.optDouble("minConfidence", 0.3) ?: 0.3,
                adaptiveTargetSize = pattern?.optInt("adaptiveTargetSize", 100) ?: 100
            ),
            bounceRiskThresholds = CypienThresholds(
                low = bounceRisk?.optDouble("low", 0.4) ?: 0.4,
                high = bounceRisk?.optDouble("high", 0.7) ?: 0.7
            ),
            intentThresholds = CypienThresholds(
                low = intent?.optDouble("low", 0.3) ?: 0.3,
                high = intent?.optDouble("high", 0.6) ?: 0.6
            ),
            ga4CustomParams = sdk.optJSONArray("ga4CustomParams")?.let { arr ->
                (0 until arr.length()).map { arr.getString(it) }
            } ?: CypienSDKSettings().ga4CustomParams,
            searchParams = sdk.optJSONArray("searchParams")?.let { arr ->
                (0 until arr.length()).map { arr.getString(it) }
            } ?: CypienSDKSettings().searchParams,
            maxTouchMoveEvents = sdk.optInt("maxTouchMoveEvents", 2000),
            processorInterval = sdk.optLong("processorInterval", 30L)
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
