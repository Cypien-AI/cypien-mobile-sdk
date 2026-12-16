package io.cypien.sdk.managers

import android.net.Uri
import io.cypien.sdk.core.*
import io.cypien.sdk.processors.ProcessorManager
import kotlinx.coroutines.launch

/**
 * Parses UTM parameters and deep links, applies workspace override rules.
 * Android mirror of iOS `DeepLinkManager.swift`.
 */
internal object DeepLinkManager {

    private const val UTM_KEY = "cypien_utm_params"

    fun handle(uri: Uri, trackScreen: Boolean = true) {
        CypienSDK.log("[DeepLinkManager] Deep link: $uri")
        val params = extractUTM(uri)
        applySessionSourceHint(params)
        storeUTM(params)
        CypienSDK.experimentV2Manager?.applyDeepLinkOverride(uri)
        checkOverrideRules(uri, trackScreen)
    }

    private fun extractUTM(uri: Uri): Map<String, String?> = mapOf(
        "utm_source"   to uri.getQueryParameter("utm_source"),
        "utm_medium"   to uri.getQueryParameter("utm_medium"),
        "utm_campaign" to uri.getQueryParameter("utm_campaign"),
        "utm_content"  to uri.getQueryParameter("utm_content"),
        "utm_term"     to uri.getQueryParameter("utm_term"),
        "gclid"        to uri.getQueryParameter("gclid"),
        "fbclid"       to uri.getQueryParameter("fbclid")
    )

    private fun applySessionSourceHint(params: Map<String, String?>) {
        val source = when {
            params["gclid"] != null || params["utm_medium"]?.lowercase() == "cpc" -> CypienSessionSource.PAID
            params["utm_source"] != null -> CypienSessionSource.ORGANIC
            else -> CypienSessionSource.DEEP_LINK
        }
        CypienSDK.storage?.memory?.set("cypien_session_source_hint", source.name)
    }

    private fun storeUTM(params: Map<String, String?>) {
        val filtered = params.filterValues { it != null }.mapValues { it.value!! }
        if (filtered.isNotEmpty()) {
            val json = org.json.JSONObject(filtered)
            CypienSDK.storage?.prefs?.setString(UTM_KEY, json.toString())
        }
    }

    fun getStoredUTMParams(): Map<String, String>? {
        val raw = CypienSDK.storage?.prefs?.getString(UTM_KEY) ?: return null
        return try {
            val json = org.json.JSONObject(raw)
            json.keys().asSequence().associateWith { json.getString(it) }
        } catch (_: Exception) { null }
    }

    private fun checkOverrideRules(uri: Uri, trackScreen: Boolean) {
        val path = uri.path ?: return

        // Apply overrides before the first screen reaction so targeting uses them.
        val overrides = CypienSDK.workspaceSettings.overrides
        for (override in overrides) {
            val isHit = when (override.type.uppercase()) {
                "QUERY" -> matchQueryOverride(override.keys, uri)
                "PATH" -> matchPathOverride(override.keys, path)
                "STORAGE" -> matchStorageOverride(override.keys)
                else -> false
            }

            if (!isHit) continue

            // Interest child validation (same as web)
            val overrideInterest = override.interest
            if (!overrideInterest.isNullOrEmpty()) {
                val current = CypienSDK.interestManager?.effectiveInterest
                if (current != null) {
                    val interests = CypienSDK.workspaceSettings.interestHierarchy?.interests ?: emptyList()
                    val isChild = interests.any { it.id == overrideInterest && it.parentId == current }
                    if (!isChild) continue
                } else {
                    continue
                }
            }

            CypienSDK.log("[DeepLinkManager] UTM override hit: uid=${override.uid} type=${override.type}")

            // Apply overrides locally
            if (!overrideInterest.isNullOrEmpty()) {
                CypienSDK.interestManager?.setOverride(overrideInterest, 30)
            }
            val overrideSegment = override.segment
            if (!overrideSegment.isNullOrEmpty()) {
                ProcessorManager.setSegmentOverride(overrideSegment)
            }

            // Server sync (fire-and-forget)
            CypienSDK.sdkScope.launch(kotlinx.coroutines.Dispatchers.IO) {
                syncOverrideToBackend(override.uid)
            }
            break
        }

        if (!trackScreen) return
        val screenMgr = CypienSDK.screenManager
        if (screenMgr != null) {
            val rule = CypienSDK.workspaceSettings.pageSettings.pages
                .firstOrNull { screenMgr.matchPath(path, it.path, it.matchType) }
            if (rule != null) {
                CypienSDK.log("[DeepLinkManager] Matched rule: ${rule.path} → ${rule.type}")
                val params = uri.queryParameterNames.associateWith { uri.getQueryParameter(it) as Any }
                CypienSDK.trackScreen(path, null, params)
            }
        }
    }

    // MARK: - Override matching helpers

    private fun matchQueryOverride(keys: Map<String, String>, uri: Uri): Boolean {
        if (keys.isEmpty()) return false
        return keys.all { (key, pattern) ->
            matchValue(pattern, uri.getQueryParameter(key))
        }
    }

    private fun matchPathOverride(keys: Map<String, String>, path: String): Boolean {
        if (keys.isEmpty()) return false
        val segments = path.split("/").filter { it.isNotEmpty() }
        return keys.all { (key, pattern) ->
            val index = key.toIntOrNull() ?: return@all false
            index < segments.size && matchValue(pattern, segments[index])
        }
    }

    private fun matchStorageOverride(keys: Map<String, String>): Boolean {
        if (keys.isEmpty()) return false
        val prefs = CypienSDK.storage?.prefs ?: return false
        return keys.all { (key, pattern) ->
            matchValue(pattern, prefs.getString(key))
        }
    }

    /** Supports exact match and regex patterns (e.g. "/^foo/i") */
    private fun matchValue(pattern: String, value: String?): Boolean {
        if (value == null) return false
        if (pattern.startsWith("/") && pattern.lastIndexOf("/") > 0) {
            val lastSlash = pattern.lastIndexOf("/")
            val regexStr = pattern.substring(1, lastSlash)
            val flags = pattern.substring(lastSlash + 1)
            try {
                val options = mutableSetOf<RegexOption>()
                if ("i" in flags) options.add(RegexOption.IGNORE_CASE)
                return Regex(regexStr, options).containsMatchIn(value)
            } catch (_: Exception) { /* fall through to exact match */ }
        }
        return value == pattern
    }

    // MARK: - Server sync

    private suspend fun syncOverrideToBackend(overrideUid: String) {
        try {
            val url = "$baseURL/script/utm-overrides"
            val conn = java.net.URL(url).openConnection() as java.net.HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Content-Type", "application/json")
            conn.connectTimeout = 10_000
            conn.readTimeout = 10_000
            conn.doOutput = true

            val body = org.json.JSONObject().apply { put("overrideUid", overrideUid) }
            java.io.OutputStreamWriter(conn.outputStream).use { it.write(body.toString()) }

            val code = conn.responseCode
            conn.disconnect()
            CypienSDK.log("[DeepLinkManager] Override synced uid=$overrideUid (status=$code)")
        } catch (e: Exception) {
            CypienSDK.log("[DeepLinkManager] Override sync error: ${e.message}")
        }
    }

    /** Base URL derived from endpoint */
    private val baseURL: String
        get() {
            val endpoint = CypienSDK.config?.endpointURL ?: return ""
            return "${endpoint.protocol}://${endpoint.host}" +
                (if (endpoint.port != -1 && endpoint.port != endpoint.defaultPort) ":${endpoint.port}" else "")
        }
}
