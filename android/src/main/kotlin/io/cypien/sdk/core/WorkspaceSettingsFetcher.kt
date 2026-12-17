package io.cypien.sdk.core

import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest
import java.text.ParsePosition
import java.text.SimpleDateFormat
import java.util.Locale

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
    private val prefs: SharedPreferences,
    private val apiKey: String = "",
    private val appId: String = "",
    private val debugMode: Boolean = false,
    private val sdkVersion: String = io.cypien.sdk.webview.CypienWebViewBridge.SDK_VERSION,
    private val appVersion: String = "unknown",
    private val deviceId: String = "",
    private val diagnostics: CypienDiagnostics? = null,
    private val now: () -> Long = System::currentTimeMillis,
    private val endpointLoader: (suspend (String) -> EndpointResult)? = null
) {
    companion object {
        private const val CACHE_DATA_KEY = "cypien_ws_settings_v4_"
        private const val CACHE_TTL_KEY  = "cypien_ws_settings_ttl_v4_"
        private const val CACHE_ETAG_KEY = "cypien_ws_settings_etag_v4_"
        private const val CACHE_TTL_MS   = 3600_000L // 1 hour
        internal const val TELEMETRY_ENABLED_KEY = "cypien_mobile_telemetry_enabled"
        internal const val TELEMETRY_RESOLVED_KEY = "cypien_mobile_telemetry_resolved"
        private val AUTOMATIC_EVENTS = listOf(
            "app_first_open", "session_start", "app_foreground",
            "app_background", "screen_view", "sdk_initialized"
        )
    }

    private val cacheDataKey = CACHE_DATA_KEY + workspaceId
    private val cacheTTLKey = CACHE_TTL_KEY + workspaceId
    private val cacheETagKey = CACHE_ETAG_KEY + workspaceId

    internal class Load(
        val initial: CypienWorkspaceSettings,
        val telemetryResolved: Boolean,
        private val refreshOperation: (suspend () -> CypienWorkspaceSettings?)?,
        private val installFreshSettings: (CypienWorkspaceSettings) -> Unit
    ) {
        suspend fun refresh(): CypienWorkspaceSettings? {
            val fresh = refreshOperation?.invoke() ?: return null
            installFreshSettings(fresh)
            return fresh
        }
    }

    internal sealed interface EndpointResult {
        data class Success(val settings: CypienWorkspaceSettings, val raw: String, val etag: String? = null) : EndpointResult
        data object NotModified : EndpointResult
        data object Unauthorized : EndpointResult
        data object Unavailable : EndpointResult
    }

    // Strip path/query from endpointURL to get base host
    private val baseURL: String = run {
        val url = URL(endpointURL)
        "${url.protocol}://${url.host}${if (url.port != -1) ":${url.port}" else ""}"
    }

    // ── Lifecycle ─────────────────────────────────────────────────────────────

    /** Resolves immediate settings and hides whether a remote refresh is required. */
    fun load(
        manualSettings: CypienWorkspaceSettings?,
        installFreshSettings: (CypienWorkspaceSettings) -> Unit = {}
    ): Load {
        if (manualSettings != null) {
            CypienSDK.log("[WorkspaceSettingsFetcher] Using manually supplied workspace settings")
            return Load(manualSettings, true, null, installFreshSettings)
        }

        val cached = cachedSettings()
        val initial = cached ?: CypienWorkspaceSettings.empty
        if (cached != null && isCacheFresh && !isExpired(cached)) {
            CypienSDK.log("[WorkspaceSettingsFetcher] Using fresh cached workspace settings")
            return Load(initial, true, null, installFreshSettings)
        }

        CypienSDK.log("[WorkspaceSettingsFetcher] Cache stale/empty — scheduling refresh")
        return Load(initial, cached != null, { fetch() }, installFreshSettings)
    }

    // ── Cached (synchronous, instant) ─────────────────────────────────────────

    /** Returns last successfully fetched settings, or null if never fetched. */
    fun cachedSettings(): CypienWorkspaceSettings? {
        val json = prefs.getString(cacheDataKey, null) ?: return null
        return runCatching { parseResponse(JSONObject(json)) }.getOrNull()
    }

    val isCacheFresh: Boolean
        get() {
            if (debugMode) return false
            val ts = prefs.getLong(cacheTTLKey, 0L)
            return ts > 0 && (now() - ts) < CACHE_TTL_MS
        }

    // ── Remote fetch ──────────────────────────────────────────────────────────

    /** Fetches fresh settings from the backend.
     * Primary: GET /sdk/v1/config (with ETag / If-None-Match).
     * Fallbacks: /script/workspace/mobile-settings -> /script/workspace/conversion-settings. */
    suspend fun fetch(): CypienWorkspaceSettings? = withContext(Dispatchers.IO) {
        when (val primary = loadEndpoint("/sdk/v1/config")) {
            is EndpointResult.Success -> {
                if (!accepts(primary.settings)) return@withContext null
                return@withContext persist(primary)
            }
            EndpointResult.NotModified -> {
                prefs.edit().putLong(cacheTTLKey, now()).apply()
                return@withContext cachedSettings()
            }
            EndpointResult.Unauthorized -> return@withContext null
            EndpointResult.Unavailable -> Unit
        }

        when (val mobile = loadEndpoint("/script/workspace/mobile-settings")) {
            is EndpointResult.Success -> {
                if (!accepts(mobile.settings)) return@withContext null
                return@withContext persist(mobile)
            }
            EndpointResult.NotModified -> {
                prefs.edit().putLong(cacheTTLKey, now()).apply()
                return@withContext cachedSettings()
            }
            EndpointResult.Unauthorized -> return@withContext null
            EndpointResult.Unavailable -> Unit
        }

        when (val fallback = loadEndpoint("/script/workspace/conversion-settings")) {
            is EndpointResult.Success -> if (accepts(fallback.settings)) persist(fallback) else null
            EndpointResult.NotModified -> {
                prefs.edit().putLong(cacheTTLKey, now()).apply()
                cachedSettings()
            }
            EndpointResult.Unauthorized, EndpointResult.Unavailable -> null
        }
    }

    private suspend fun loadEndpoint(path: String): EndpointResult =
        endpointLoader?.invoke(path) ?: fetchFromEndpoint(path)

    internal fun buildEndpointUrl(path: String): String {
        if (path != "/sdk/v1/config") {
            return "$baseURL${path}?workspaceId=${URLEncoder.encode(workspaceId, "UTF-8")}"
        }
        val params = mutableListOf<String>()
        if (sdkVersion.isNotEmpty()) params += "sdkVersion=${URLEncoder.encode(sdkVersion, "UTF-8")}"
        if (appVersion.isNotEmpty()) params += "appVersion=${URLEncoder.encode(appVersion, "UTF-8")}"
        if (deviceId.isNotEmpty()) params += "deviceId=${URLEncoder.encode(deviceId, "UTF-8")}"
        return if (params.isEmpty()) "$baseURL$path" else "$baseURL$path?${params.joinToString("&")}"
    }

    private fun fetchFromEndpoint(path: String): EndpointResult {
        val url = buildEndpointUrl(path)
        val conn = try {
            (URL(url).openConnection() as HttpURLConnection).apply {
                requestMethod  = "GET"
                setRequestProperty("Accept", "application/json")
                if (apiKey.isNotEmpty()) {
                    setRequestProperty("X-Cypien-Api-Key", apiKey)
                }
                if (appId.isNotEmpty()) {
                    setRequestProperty("X-Cypien-App-Id", appId)
                }
                if (path == "/sdk/v1/config") {
                    prefs.getString(cacheETagKey, null)?.takeIf { it.isNotEmpty() }?.let {
                        setRequestProperty("If-None-Match", it)
                    }
                }
                connectTimeout = 10_000
                readTimeout    = 10_000
            }
        } catch (_: Exception) {
            return EndpointResult.Unavailable
        }

        return try {
            when (conn.responseCode) {
                304 -> EndpointResult.NotModified
                401 -> {
                    CypienSDK.log("[WorkspaceSettingsFetcher] 🔑 HTTP 401 — invalid API key, stopping fallback")
                    EndpointResult.Unauthorized
                }
                200 -> {
                    val body = conn.inputStream.bufferedReader().readText()
                    val etag = conn.getHeaderField("ETag")
                    EndpointResult.Success(parseResponse(JSONObject(body)), body, etag)
                }
                else -> {
                    diagnostics?.report(
                        module = "config",
                        severity = CypienDiagnosticSeverity.WARN,
                        errorCode = "CONFIG_HTTP_${conn.responseCode}",
                        message = "Config fetch failed for $path with HTTP ${conn.responseCode}"
                    )
                    EndpointResult.Unavailable
                }
            }
        } catch (err: Exception) {
            diagnostics?.report(
                module = "config",
                severity = CypienDiagnosticSeverity.ERROR,
                errorCode = "CONFIG_FETCH_ERROR",
                message = "Config fetch/decode failed for $path: ${err.message ?: err.javaClass.simpleName}"
            )
            EndpointResult.Unavailable
        } finally {
            conn.disconnect()
        }
    }

    private fun persist(result: EndpointResult.Success): CypienWorkspaceSettings {
        val editor = prefs.edit()
            .putString(cacheDataKey, result.raw)
            .putLong(cacheTTLKey, now())
            .putBoolean(TELEMETRY_ENABLED_KEY, result.settings.mobileSettings.telemetryEnabled)
            .putBoolean(TELEMETRY_RESOLVED_KEY, true)
        if (!result.etag.isNullOrEmpty()) {
            editor.putString(cacheETagKey, result.etag)
        }
        editor.apply()
        return result.settings
    }

    private fun isExpired(settings: CypienWorkspaceSettings): Boolean =
        settings.mobileSettings.expiresAt?.let { it <= now() } ?: false

    private fun accepts(settings: CypienWorkspaceSettings): Boolean {
        val incoming = settings.mobileSettings
        if (incoming.revision == 0) {
            return (cachedSettings()?.mobileSettings?.revision ?: 0) == 0
        }
        if (incoming.expiresAt == null || isExpired(settings)) return false
        val active = cachedSettings()?.mobileSettings ?: return true
        if (active.revision == 0) return true
        if (incoming.revision < active.revision) return false
        return incoming.revision != active.revision || incoming.checksum == active.checksum
    }

    // ── DTO parser — mirrors IScriptConstants (prebuild/interface.ts) ─────────

    internal fun parseResponse(response: JSONObject): CypienWorkspaceSettings {
        val status = response.optString("status")
        val root = when {
            status == "success" -> response.optJSONObject("data") ?: error("Missing mobile settings data")
            status.isNotEmpty() -> error("Mobile settings response was not successful")
            else -> response
        }
        root.optJSONObject("mobileSettings")?.let(::validateMobileSettings)
        return parseDTO(root)
    }

    private fun validateMobileSettings(settings: JSONObject) {
        val revision = settings.optInt("revision", 0)
        val checksum = settings.optString("checksum")
        val expiresAt = settings.optString("expiresAt")
        if (
            revision <= 0 || checksum.isEmpty() || parseExpiry(expiresAt) == null ||
            !settings.has("telemetryEnabled") || settings.get("telemetryEnabled") !is Boolean ||
            !settings.has("locationEnabled") || settings.get("locationEnabled") !is Boolean
        ) error("Incomplete mobile telemetry settings")
        val events = settings.optJSONObject("automaticEvents") ?: error("Incomplete mobile telemetry settings")
        if (AUTOMATIC_EVENTS.any { !events.has(it) || events.get(it) !is Boolean }) {
            error("Incomplete mobile telemetry settings")
        }
        if (checksum != checksum(settings)) error("Invalid mobile telemetry checksum")
    }

    private fun checksum(settings: JSONObject): String {
        val events = settings.getJSONObject("automaticEvents")
        val canonical = "{\"telemetryEnabled\":${settings.getBoolean("telemetryEnabled")},\"locationEnabled\":${settings.getBoolean("locationEnabled")},\"automaticEvents\":{${AUTOMATIC_EVENTS.joinToString(",") { "\"$it\":${events.getBoolean(it)}" }}}}"
        return MessageDigest.getInstance("SHA-256")
            .digest(canonical.toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it.toInt() and 0xff) }
    }

    private fun parseExpiry(value: String): Long? = listOf(
        "yyyy-MM-dd'T'HH:mm:ss.SSSX",
        "yyyy-MM-dd'T'HH:mm:ssX"
    ).asSequence().mapNotNull { pattern ->
        val position = ParsePosition(0)
        SimpleDateFormat(pattern, Locale.US).apply { isLenient = false }
            .parse(value, position)
          ?.time
          ?.takeIf { position.index == value.length }
    }.firstOrNull()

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
                val evt = enumByValueOrNull<CypienEventType>(obj.optString("type"))
                    ?: return@mapNotNull null
                CypienScreenConversionRule(type = evt, path = obj.optString("url"))
            }

        // conversionSettings.buttons → elements
        val elements: List<CypienElementConversionRule> =
            cs?.optJSONArray("buttons").toList().mapNotNull { obj ->
                val evt = enumByValueOrNull<CypienEventType>(obj.optString("type"))
                    ?: return@mapNotNull null
                val id  = obj.optString("xPath").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                CypienElementConversionRule(type = evt, elementId = id)
            }

        // conversionSettings.forms → forms
        val forms: List<CypienFormConversionRule> =
            cs?.optJSONArray("forms").toList().mapNotNull { obj ->
                val evt = enumByValueOrNull<CypienEventType>(obj.optString("type"))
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
                    ?.let { enumByValueOrNull<CypienEventType>(it) }
                CypienNetworkConversionRule(type = evt, urlPattern = obj.optString("query"))
            }

        // sdkSettings (remote-controlled behavior)
        val sdk = root.optJSONObject("sdkSettings")
        val sdkSettings = if (sdk != null) parseSdkSettings(sdk) else CypienSDKSettings()

        val mobile = root.optJSONObject("mobileSettings")
        val mobileSettings = mobile?.let {
            val events = it.getJSONObject("automaticEvents")
            CypienMobileTelemetrySettings(
                revision = it.getInt("revision"),
                checksum = it.getString("checksum"),
                expiresAt = parseExpiry(it.getString("expiresAt")),
                telemetryEnabled = it.getBoolean("telemetryEnabled"),
                locationEnabled = it.getBoolean("locationEnabled"),
                automaticEvents = AUTOMATIC_EVENTS.associateWith { event -> events.getBoolean(event) }
            )
        } ?: CypienMobileTelemetrySettings()

        val geoZones = (root.optJSONArray("geoZones") ?: root.optJSONArray("zones"))
            .toList()
            .mapNotNull { zone ->
                val zoneId = zone.optString("zone_id").ifEmpty { zone.optString("zoneId") }
                    .takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                val name = zone.optString("name").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                if (!zone.optString("type").equals("circle", ignoreCase = true)) return@mapNotNull null
                val latitude = zone.optionalDouble("latitude") ?: return@mapNotNull null
                val longitude = zone.optionalDouble("longitude") ?: return@mapNotNull null
                val radius = zone.optionalDouble("radius_m") ?: return@mapNotNull null
                val transitions = zone.optJSONArray("triggers")?.let { triggers ->
                    (0 until triggers.length()).mapNotNull { index ->
                        enumValues<CypienGeoTransition>().firstOrNull {
                            it.name.equals(triggers.optString(index), ignoreCase = true)
                        }
                    }.toSet()
                } ?: setOf(CypienGeoTransition.ENTER, CypienGeoTransition.EXIT)
                runCatching {
                    CypienGeoZone(
                        zoneId = zoneId,
                        name = name,
                        latitude = latitude,
                        longitude = longitude,
                        radiusMeters = radius,
                        priority = zone.optInt("priority", 0),
                        transitions = transitions,
                        enabled = if (zone.has("enabled")) zone.optBoolean("enabled") else true
                    )
                }.getOrNull()
            }

        // ── contentSettings (Phase 2) ────────────────────────────────────────
        val cs2 = root.optJSONObject("contentSettings")
        val mobileContent = CypienMobileContentSettings(
            descriptionEnabled = cs2?.optBoolean("descriptionEnabled", false) ?: false,
            slots = cs2?.optJSONObject("slots")?.let { slotsObj ->
                slotsObj.keys().asSequence().associate { key ->
                    val s = slotsObj.getJSONObject(key)
                    key to CypienContentSlotConfig(
                        type = s.optString("type"),
                        screenTypes = s.optJSONArray("screenTypes").toList().map { it.toString() }.let {
                            // toList returns JSONObjects, but screenTypes are strings
                            s.optJSONArray("screenTypes")?.let { arr ->
                                (0 until arr.length()).map { arr.getString(it) }
                            } ?: emptyList()
                        },
                        autoFetch = s.optBoolean("autoFetch", true)
                    )
                }
            } ?: emptyMap()
        )

        // ── interestHierarchy (Phase 2) ──────────────────────────────────────
        val ih = root.optJSONObject("interestHierarchy")
        val hierarchy: CypienInterestHierarchy? = ih?.let { h ->
            CypienInterestHierarchy(
                interests = h.optJSONArray("interests").toList().map { n ->
                    CypienInterestNode(
                        id = n.optString("id"), secondId = n.optString("secondId").takeIf { it.isNotEmpty() },
                        name = n.optString("name"), parentId = n.optString("parentId").takeIf { it.isNotEmpty() },
                        priority = n.optInt("priority", 0)
                    )
                },
                tracking = h.optJSONObject("tracking")?.let { t ->
                    t.keys().asSequence().associate { it to t.optBoolean(it) }
                } ?: emptyMap(),
                defaults = h.optJSONObject("defaults")?.let { d ->
                    d.keys().asSequence().associate { it to d.optString(it).takeIf { v -> v.isNotEmpty() && v != "null" } }
                } ?: emptyMap()
            )
        }

        // ── interestDetectRules (Phase 2) ────────────────────────────────────
        val detectRules = root.optJSONArray("interestDetectRules").toList().map { r ->
            CypienInterestDetectRule(
                source = r.optString("source"), userType = r.optString("userType"),
                trigger = r.optString("trigger"), interestId = r.optString("interestId"),
                interestName = r.optString("interestName")
            )
        }

        // ── abTests (Phase 3) ────────────────────────────────────────────────
        val tests = root.optJSONArray("abTests").toList().map { t ->
            CypienABTestConfig(
                uid = t.optString("uid"), name = t.optString("name"), type = t.optString("type"),
                days = t.optInt("days", 30), fromInterest = t.optString("fromInterest", ""),
                toInterest = t.optString("toInterest", ""), fromSegment = t.optString("fromSegment", ""),
                toSegment = t.optString("toSegment", ""),
                productSku = t.optJSONArray("productSku")?.let { arr ->
                    (0 until arr.length()).map { arr.getString(it) }
                } ?: emptyList(),
                percent = t.optDouble("percent", 50.0)
            )
        }

        // ── dynamicContents (Phase 3) ────────────────────────────────────────
        val dynContents = root.optJSONArray("dynamicContents").toList().mapNotNull { d ->
            val action = d.optString("action").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val tag = d.optString("slotTag").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val cond = d.optJSONObject("conditions")
            val cont = d.optJSONObject("content")
            CypienDynamicContentRule(
                uid = d.optString("uid"), action = action, slotTag = tag,
                conditions = cond?.let { c ->
                    CypienDynamicConditions(
                        screenContains = c.optString("screenContains").takeIf { it.isNotEmpty() },
                        screenEquals = c.optString("screenEquals").takeIf { it.isNotEmpty() },
                        sessionTimeGte = if (c.has("sessionTimeGte")) c.optDouble("sessionTimeGte") else null,
                        sessionTimeLte = if (c.has("sessionTimeLte")) c.optDouble("sessionTimeLte") else null,
                        scrollDepthGte = if (c.has("scrollDepthGte")) c.optDouble("scrollDepthGte") else null,
                        inactivityMs = if (c.has("inactivityMs")) c.optDouble("inactivityMs") else null,
                        rageTapCount = if (c.has("rageTapCount")) c.optInt("rageTapCount") else null
                    )
                },
                content = cont?.let { c ->
                    CypienDynamicContentPayload(
                        type = c.optString("type"), url = c.optString("url").takeIf { it.isNotEmpty() },
                        text = c.optString("text").takeIf { it.isNotEmpty() },
                        link = c.optString("link").takeIf { it.isNotEmpty() }
                    )
                },
                interestId = d.optString("interestId").takeIf { it.isNotEmpty() },
                segmentId = d.optString("segmentId").takeIf { it.isNotEmpty() },
                abTestId = d.optString("abTestId").takeIf { it.isNotEmpty() }
            )
        }

        val dynListings = root.optJSONArray("dynamicListings").toList().mapNotNull { listing ->
            val html = listing.optString("code").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            val conditions = listing.optJSONObject("conditions")
            val page = conditions?.optJSONObject("page")
            val audience = conditions?.optJSONObject("audience")
            CypienDynamicListing(
                uid = listing.optString("uid"),
                html = html,
                templateType = listing.optString("templateType").takeIf { it.isNotEmpty() },
                pageTitle = listing.optString("pageTitle").takeIf { it.isNotEmpty() },
                segmentId = listing.optString("segmentId").takeIf { it.isNotEmpty() },
                audience = audience?.let { a ->
                    CypienDynamicListingAudience(
                        segmentIds = a.optJSONArray("segmentIds")?.let { ids ->
                            (0 until ids.length()).map { ids.get(it).toString() }
                        } ?: emptyList(),
                        mode = a.optString("mode", "include"),
                        allSegments = a.optBoolean("allSegments", false)
                    )
                },
                conditions = page?.let { p ->
                    CypienDynamicConditions(
                        screenContains = p.optString("contains").takeIf { it.isNotEmpty() },
                        screenEquals = p.optString("equals").takeIf { it.isNotEmpty() }
                    )
                },
                isMobileEnabled = conditions?.optJSONObject("device")?.optBoolean("mobile", true) ?: true
            )
        }

        // ── dynamicImages (Phase 3) ──────────────────────────────────────────
        val dynImages = root.optJSONArray("dynamicImages").toList().mapNotNull { d ->
            val tag = d.optString("slotTag").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
            CypienDynamicImageRule(
                id = d.optInt("id"), name = d.optString("name"), slotTag = tag,
                screenPattern = d.optString("screenPattern", ""),
                abTestIds = d.optJSONArray("abTestIds")?.let { arr ->
                    (0 until arr.length()).map { arr.getString(it) }
                } ?: emptyList()
            )
        }

        // ── overrides (Phase 4) ──────────────────────────────────────────────
        val overrideRules = root.optJSONArray("overrides").toList().map { o ->
            CypienUTMOverrideRule(
                uid = o.optString("uid"),
                segment = o.optString("segment").takeIf { it.isNotEmpty() },
                interest = o.optString("interest").takeIf { it.isNotEmpty() },
                type = o.optString("type"),
                keys = o.optJSONObject("keys")?.let { k ->
                    k.keys().asSequence().associate { it to k.optString(it) }
                } ?: emptyMap()
            )
        }

        // ── triggers (Phase 4) ───────────────────────────────────────────────
        val triggerConfigs = root.optJSONArray("triggers").toList().mapNotNull { t ->
            val cont = t.optJSONObject("content") ?: return@mapNotNull null
            CypienTriggerConfig(
                uid = t.optString("uid"), type = t.optString("type"),
                conditions = t.optJSONArray("conditions").toList().map { c ->
                    CypienTriggerCondition(
                        type = c.optString("type"),
                        gte = if (c.has("gte")) c.optDouble("gte") else null,
                        lte = if (c.has("lte")) c.optDouble("lte") else null,
                        pattern = c.optString("pattern").takeIf { it.isNotEmpty() }
                    )
                },
                content = CypienTriggerContent(
                    title = cont.optString("title").takeIf { it.isNotEmpty() },
                    body = cont.optString("body").takeIf { it.isNotEmpty() },
                    imageUrl = cont.optString("imageUrl").takeIf { it.isNotEmpty() },
                    ctaText = cont.optString("ctaText").takeIf { it.isNotEmpty() },
                    ctaLink = cont.optString("ctaLink").takeIf { it.isNotEmpty() }
                ),
                maxShowCount = t.optInt("maxShowCount", 1),
                cooldownHours = t.optInt("cooldownHours", 24)
            )
        }

        // ── moduleSettings ───────────────────────────────────────────────────
        val modSettings = root.optJSONObject("moduleSettings")?.let { m ->
            m.keys().asSequence().associate { it to m.optBoolean(it) }
        } ?: emptyMap()

        // ── cypienProductUrls — mirrors web's cypienProductUrls ──────────────
        val cypienProductUrls = root.optJSONArray("cypienProductUrls")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it) }.filter { it.isNotEmpty() }
        } ?: root.optJSONArray("productUrls")?.let { arr ->
            (0 until arr.length()).map { arr.optString(it) }.filter { it.isNotEmpty() }
        } ?: emptyList()

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(excludePaths = excludeList, pages = pages),
            conversionSettings = CypienWorkspaceConversionSettings(
                screens = screens, elements = elements, forms = forms, networkPatterns = networkPatterns
            ),
            sdkSettings = sdkSettings,
            mobileSettings = mobileSettings,
            contentSettings = mobileContent,
            interestHierarchy = hierarchy,
            interestDetectRules = detectRules,
            abTests = tests,
            dynamicContents = dynContents,
            dynamicListings = dynListings,
            dynamicImages = dynImages,
            overrides = overrideRules,
            triggers = triggerConfigs,
            moduleSettings = modSettings,
            cypienProductUrls = cypienProductUrls,
            workspaceSpace = root.optString("workspaceSpace").takeIf { it.isNotEmpty() && it != "null" },
            geoZones = geoZones,
            remoteConfig = parseRemoteConfig(root)
        )
    }

    private fun parseRemoteConfig(root: JSONObject): CypienRemoteConfig {
        val rc = root.optJSONObject("remoteConfig")
        val mods = rc?.optJSONObject("modules")
        val effectiveEnabled = when {
            root.has("effectiveEnabled") && !root.isNull("effectiveEnabled") -> root.optBoolean("effectiveEnabled", true)
            rc != null && rc.has("effectiveEnabled") && !rc.isNull("effectiveEnabled") -> rc.optBoolean("effectiveEnabled", true)
            else -> true
        }
        fun JSONObject?.stringList(key: String): List<String> {
            val arr = this?.optJSONArray(key) ?: return emptyList()
            return (0 until arr.length()).mapNotNull { arr.optString(it).takeIf { s -> s.isNotEmpty() } }
        }
        val overrideRaw = rc?.optString("webViewBridgeOverrideJs")?.takeIf { it.isNotEmpty() && it != "null" }
        return CypienRemoteConfig(
            sdkEnabled = rc?.optBoolean("sdkEnabled", true) ?: true,
            effectiveEnabled = effectiveEnabled,
            modules = CypienRemoteModulesConfig(
                tracking = mods?.optBoolean("tracking", true) ?: true,
                experiments = mods?.optBoolean("experiments", true) ?: true,
                recommendations = mods?.optBoolean("recommendations", true) ?: true,
                inAppGenUi = mods?.optBoolean("inAppGenUi", true) ?: true,
                studioPairing = mods?.optBoolean("studioPairing", true) ?: true
            ),
            disabledSdkVersions = rc.stringList("disabledSdkVersions"),
            disabledAppVersions = rc.stringList("disabledAppVersions"),
            flushIntervalSec = rc?.optDouble("flushIntervalSec", 15.0)?.takeUnless { it.isNaN() } ?: 15.0,
            maxBatchSize = rc?.optInt("maxBatchSize", 50) ?: 50,
            sampleRate = rc?.optDouble("sampleRate", 1.0)?.takeUnless { it.isNaN() } ?: 1.0,
            inAppCooldownSec = rc?.optDouble("inAppCooldownSec", 0.0)?.takeUnless { it.isNaN() } ?: 0.0,
            debugDeviceIds = rc.stringList("debugDeviceIds"),
            webViewBridgeOverrideJs = overrideRaw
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

    private fun JSONObject.optionalDouble(key: String): Double? =
        if (!has(key) || isNull(key)) null else optDouble(key).takeUnless(Double::isNaN)

    private inline fun <reified T : Enum<T>> enumByValueOrNull(value: String): T? =
        enumValues<T>().firstOrNull {
            it.name.equals(value.uppercase().replace("-", "_"), ignoreCase = true)
        }
}
