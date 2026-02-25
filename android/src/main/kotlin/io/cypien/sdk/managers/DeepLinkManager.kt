package io.cypien.sdk.managers

import android.net.Uri
import io.cypien.sdk.core.*

/**
 * Parses UTM parameters and deep links, applies workspace override rules.
 * Android mirror of iOS `DeepLinkManager.swift`.
 */
internal object DeepLinkManager {

    private const val UTM_KEY = "cypien_utm_params"

    fun handle(uri: Uri) {
        CypienSDK.log("[DeepLinkManager] Deep link: $uri")
        val params = extractUTM(uri)
        applySessionSourceHint(params)
        storeUTM(params)
        checkOverrideRules(uri)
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

    private fun checkOverrideRules(uri: Uri) {
        val path = uri.path ?: return
        val screenMgr = CypienSDK.screenManager ?: return
        val rule = CypienSDK.config?.workspaceSettings?.pageSettings?.pages
            ?.firstOrNull { screenMgr.matchPath(path, it.path, it.matchType) } ?: return

        CypienSDK.log("[DeepLinkManager] Matched rule: ${rule.path} → ${rule.type}")
        val params = uri.queryParameterNames.associateWith { uri.getQueryParameter(it) as Any }
        CypienSDK.trackScreen(path, null, params)
    }
}
