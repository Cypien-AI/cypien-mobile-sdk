package io.cypien.sdk.core

import java.net.URL

/** Framework-agnostic translation used by the React Native and Flutter adapters. */
object CypienBridgeCodec {
    fun config(map: Map<String, Any?>): CypienConfig? {
        val workspaceId = map["workspaceId"] as? String ?: return null
        val apiKey = map["apiKey"] as? String ?: ""
        return runCatching {
            val common = CypienConfig(
                workspaceId = workspaceId,
                apiKey = apiKey,
                workspaceSettings = dictionary(map["workspaceSettings"])?.let(::workspaceSettings),
                debugMode = map["debugMode"] as? Boolean ?: false,
                emitInterval = (map["emitInterval"] as? Number)?.toLong() ?: 15L,
                autoInterceptNetwork = map["autoInterceptNetwork"] as? Boolean ?: false,
                requireLocationPermissionForTracking =
                    map["requireLocationPermissionForTracking"] as? Boolean ?: false,
                maxCypienGeofences = (map["maxCypienGeofences"] as? Number)?.toInt() ?: 0
            )
            val endpoint = map["endpointURL"] ?: return@runCatching common
            val endpointURL = URL(endpoint as? String ?: return null)
            require(endpointURL.protocol in setOf("http", "https") && endpointURL.host.isNotEmpty())
            common.copy(endpointURL = endpointURL)
        }.getOrNull()
    }

    fun item(map: Map<String, Any?>): CypienItem = CypienItem(
        itemId = map["itemId"] as? String ?: "",
        itemName = map["itemName"] as? String ?: "",
        currency = map["currency"] as? String,
        price = (map["price"] as? Number)?.toDouble(),
        quantity = (map["quantity"] as? Number)?.toInt(),
        itemBrand = map["itemBrand"] as? String,
        itemCategory = map["itemCategory"] as? String,
        index = (map["index"] as? Number)?.toInt(),
        itemListName = map["itemListName"] as? String,
        discount = (map["discount"] as? Number)?.toDouble()
    )

    fun items(value: Any?): List<CypienItem> =
        (value as? List<*>)?.mapNotNull(::dictionary)?.map(::item) ?: emptyList()

    private fun workspaceSettings(map: Map<String, Any?>): CypienWorkspaceSettings {
        val pageSettings = dictionary(map["pageSettings"])
        val pages = dictionaries(pageSettings?.get("pages")).mapNotNull { page ->
            val path = page["path"] as? String ?: return@mapNotNull null
            CypienPageRule(
                path = path,
                matchType = matchType(page["matchType"] as? String),
                type = screenType(page["type"] as? String)
            )
        }

        val conversions = dictionary(map["conversionSettings"])
        val screens = dictionaries(conversions?.get("conversionEvents")).mapNotNull { conversion ->
            val type = eventType(conversion["event"] as? String) ?: return@mapNotNull null
            val path = conversion["path"] as? String ?: return@mapNotNull null
            CypienScreenConversionRule(type, path, matchType(conversion["matchType"] as? String))
        }
        val forms = dictionaries(conversions?.get("forms")).mapNotNull { form ->
            val id = form["formId"] as? String ?: return@mapNotNull null
            val type = eventType(form["type"] as? String) ?: return@mapNotNull null
            CypienFormConversionRule(
                type = type,
                formId = id,
                name = form["name"] as? String,
                trackFieldDetails = form["trackFieldDetails"] as? Boolean ?: false
            )
        }
        val networkPatterns = (map["networkPattern"] as? String)
            ?.takeIf(String::isNotEmpty)
            ?.let { listOf(CypienNetworkConversionRule(urlPattern = it)) }
            ?: emptyList()

        return CypienWorkspaceSettings(
            pageSettings = CypienWorkspacePageSettings(
                excludePaths = (pageSettings?.get("excludePaths") as? List<*>)
                    ?.mapNotNull { it as? String } ?: emptyList(),
                pages = pages
            ),
            conversionSettings = CypienWorkspaceConversionSettings(
                screens = screens,
                forms = forms,
                networkPatterns = networkPatterns
            )
        )
    }

    @Suppress("UNCHECKED_CAST")
    private fun dictionary(value: Any?): Map<String, Any?>? = value as? Map<String, Any?>

    private fun dictionaries(value: Any?): List<Map<String, Any?>> =
        (value as? List<*>)?.mapNotNull(::dictionary) ?: emptyList()

    private fun matchType(raw: String?): CypienPathMatchType = when (raw) {
        "exact" -> CypienPathMatchType.EXACT
        "startsWith" -> CypienPathMatchType.STARTS_WITH
        "endsWith" -> CypienPathMatchType.ENDS_WITH
        "regex" -> CypienPathMatchType.REGEX
        else -> CypienPathMatchType.CONTAINS
    }

    private fun screenType(raw: String?): CypienScreenType =
        CypienScreenType.entries.firstOrNull { it.name.equals(raw, ignoreCase = true) }
            ?: CypienScreenType.OTHER

    private fun eventType(raw: String?): CypienEventType? =
        CypienEventType.entries.firstOrNull { it.value == raw }
}
