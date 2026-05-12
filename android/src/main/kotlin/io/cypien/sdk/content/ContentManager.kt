package io.cypien.sdk.content

import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.processors.ProcessorManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL

/**
 * Manages content fetching for tag-based slots.
 * Android equivalent of iOS `ContentManager`.
 * Mobile mirror of web's description.ts + dynamicImage.ts.
 *
 * Tag system replaces web's XPath-based DOM injection:
 *   - Developer places tag: `textView.cypienTag = "product_description"`
 *   - SDK fetches content and delivers via callback
 *
 * Endpoints:
 *   - Description: `GET {baseURL}/script/description/{sku}/{segment}/{interest}/{category}`
 *   - Image: `POST {baseURL}/script/dynamic-content/dynamic-image/get/v2`
 */
internal class ContentManager(config: CypienConfig) {

    private val baseURL: String
    private val workspaceId = config.workspaceId

    /** Registered content callbacks per tag */
    private val tagCallbacks = mutableMapOf<String, MutableList<(CypienContentResult) -> Unit>>()

    init {
        val url = config.endpointURL
        baseURL = "${url.protocol}://${url.host}" +
            (if (url.port != -1 && url.port != url.defaultPort) ":${url.port}" else "")
    }

    // MARK: - Tag Callback Registration

    /**
     * Register a callback for when content is ready for a specific tag.
     *
     * Usage:
     * ```kotlin
     * CypienSDK.content.onContentReady("product_description") { result ->
     *     when (result) {
     *         is CypienContentResult.Description -> textView.text = result.text
     *         is CypienContentResult.Image -> imageView.load(result.url)
     *         is CypienContentResult.Empty -> textView.visibility = View.GONE
     *         is CypienContentResult.Error -> Log.e("Cypien", result.message)
     *     }
     * }
     * ```
     */
    fun onContentReady(tag: String, callback: (CypienContentResult) -> Unit) {
        tagCallbacks.getOrPut(tag) { mutableListOf() }.add(callback)
    }

    // MARK: - Description Fetch

    /**
     * Fetch a personalized description.
     *
     * Endpoint: `GET /script/description/{sku}/{segment}/{interest}/{category}?lang=X&subInterests=X,Y`
     * Response: `{ "description": "markdown text" }`
     */
    suspend fun fetchDescription(
        sku: String,
        tag: String,
        category: String? = null,
        lang: String? = null
    ) {
        val interest = CypienSDK.interestManager?.effectiveInterest ?: "-1"
        val segment = ProcessorManager.latestSegmentName() ?: "NONE"
        val subInterests = CypienSDK.interestManager?.subInterests ?: emptyList()
        val cat = category ?: "none"

        // SKU sanitization (mirrors web)
        val cleanSku = if (sku.contains(" ")) sku.split(" ").first() else sku

        // Build URL using workspaceBaseURL if available
        val wsBaseURL = CypienSDK.config?.workspaceBaseURL?.toString() ?: baseURL
        val urlBuilder = StringBuilder("$wsBaseURL/script/mobile/description/$cleanSku/$segment/$interest/$cat?workspaceId=$workspaceId")

        // Add optional query params
        if (lang != null && lang.length > 1) {
            urlBuilder.append("&lang=${java.net.URLEncoder.encode(lang, "UTF-8")}")
        }
        if (subInterests.isNotEmpty()) {
            urlBuilder.append("&subInterests=${subInterests.joinToString(",")}")
        }

        try {
            val result = withContext(Dispatchers.IO) {
                val conn = URL(urlBuilder.toString()).openConnection() as HttpURLConnection
                conn.requestMethod = "GET"
                conn.setRequestProperty("Content-Type", "application/json")
                val descApiKey = CypienSDK.config?.apiKey
                if (!descApiKey.isNullOrEmpty()) {
                    conn.setRequestProperty("X-Cypien-Api-Key", descApiKey)
                }
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.useCaches = false

                try {
                    val code = conn.responseCode
                    if (code == 401) {
                        CypienSDK.log("[ContentManager] 🔑 HTTP 401 — invalid API key, skipping")
                        return@withContext CypienContentResult.Empty
                    }
                    if (code != 200) return@withContext CypienContentResult.Empty

                    val body = conn.inputStream.bufferedReader().readText()
                    val json = JSONObject(body)
                    val description = json.optString("description", "")
                    if (description.isNotEmpty()) {
                        // Fire cypien_content_viewed → calc-aggregator key:
                        // event_params.cypien_product_description_interest_id
                        val serverInterest = json.optString("interestId", "").ifEmpty { interest }
                        fireContentViewedEvent(serverInterest, "product_description")
                        CypienSDK.log("[ContentManager] Description fetched for sku=$cleanSku tag=$tag")
                        CypienContentResult.Description(description)
                    } else {
                        CypienContentResult.Empty
                    }
                } finally {
                    conn.disconnect()
                }
            }
            deliverResult(tag, result)
        } catch (e: Exception) {
            deliverResult(tag, CypienContentResult.Error("Network error: ${e.message}"))
        }
    }

    // MARK: - Product Image Fetch

    /**
     * Fetch a personalized product image for a product.
     *
     * Endpoint: `GET /script/mobile/image/{sku}/{segment}/{interest}/{category}?workspaceId=X&subInterests=X,Y`
     * Response: `{ "imageUrl": "https://..." }`
     *
     * Mirrors `fetchDescription` but returns an image URL from ProductImageVariant.
     */
    suspend fun fetchProductImage(
        sku: String,
        tag: String,
        category: String? = null,
        lang: String? = null
    ) {
        val interest = CypienSDK.interestManager?.effectiveInterest ?: "-1"
        val segment = ProcessorManager.latestSegmentName() ?: "NONE"
        val subInterests = CypienSDK.interestManager?.subInterests ?: emptyList()
        val cat = category ?: "none"

        val cleanSku = if (sku.contains(" ")) sku.split(" ").first() else sku

        val wsBaseURL = CypienSDK.config?.workspaceBaseURL?.toString() ?: baseURL
        val urlBuilder = StringBuilder("$wsBaseURL/script/mobile/image/$cleanSku/$segment/$interest/$cat?workspaceId=$workspaceId")

        if (lang != null && lang.length > 1) {
            urlBuilder.append("&lang=${java.net.URLEncoder.encode(lang, "UTF-8")}")
        }
        if (subInterests.isNotEmpty()) {
            urlBuilder.append("&subInterests=${subInterests.joinToString(",")}")
        }

        try {
            val result = withContext(Dispatchers.IO) {
                val conn = URL(urlBuilder.toString()).openConnection() as HttpURLConnection
                conn.requestMethod = "GET"
                conn.setRequestProperty("Accept", "application/json")
                val imgApiKey = CypienSDK.config?.apiKey
                if (!imgApiKey.isNullOrEmpty()) {
                    conn.setRequestProperty("X-Cypien-Api-Key", imgApiKey)
                }
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.useCaches = false

                try {
                    val code = conn.responseCode
                    if (code == 401) {
                        CypienSDK.log("[ContentManager] 🔑 HTTP 401 — invalid API key, skipping")
                        return@withContext CypienContentResult.Empty
                    }
                    if (code != 200) return@withContext CypienContentResult.Empty

                    val body = conn.inputStream.bufferedReader().readText()
                    val json = JSONObject(body)
                    val imgUrl = json.optString("imageUrl", "")
                    if (imgUrl.isNotEmpty()) {
                        // Fire cypien_content_viewed → key: cypien_product_image_interest_id
                        val serverInterest = json.optString("interestId", "").ifEmpty { interest }
                        fireContentViewedEvent(serverInterest, "product_image")
                        CypienSDK.log("[ContentManager] Product image fetched for sku=$cleanSku tag=$tag")
                        CypienContentResult.Image(URL(imgUrl), null)
                    } else {
                        CypienContentResult.Empty
                    }
                } finally {
                    conn.disconnect()
                }
            }
            deliverResult(tag, result)
        } catch (e: Exception) {
            deliverResult(tag, CypienContentResult.Error("Network error: ${e.message}"))
        }
    }

    // MARK: - Image Fetch

    /**
     * Fetch a dynamic image for a content slot.
     *
     * Endpoint: `POST /script/mobile/dynamic-image`
     * Body: `{ interest, slotTag, type: "mobile", platform: "android", workspaceId }`
     * Response: `{ imgUrl, hrefLink }`
     */
    suspend fun fetchImage(
        tag: String,
        lang: String? = null
    ) {
        val interest = CypienSDK.interestManager?.effectiveInterest ?: ""

        val bodyJson = JSONObject().apply {
            put("interest", interest)
            put("slotTag", tag)
            put("type", "mobile")
            put("platform", "android")
            put("workspaceId", workspaceId)
            if (lang != null && lang.length > 1) {
                put("lang", lang)
            }
        }

        try {
            val result = withContext(Dispatchers.IO) {
                val wsBaseURL = CypienSDK.config?.workspaceBaseURL?.toString() ?: baseURL
                val conn = URL("$wsBaseURL/script/mobile/dynamic-image")
                    .openConnection() as HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000
                conn.doOutput = true
                conn.useCaches = false

                OutputStreamWriter(conn.outputStream).use { it.write(bodyJson.toString()) }

                try {
                    if (conn.responseCode != 200) return@withContext CypienContentResult.Empty

                    val body = conn.inputStream.bufferedReader().readText()
                    val json = JSONObject(body)
                    val imgUrl = json.optString("imgUrl", "")
                    if (imgUrl.isNotEmpty()) {
                        val hrefLink = json.optString("hrefLink", "").let {
                            if (it.isNotEmpty()) URL(it) else null
                        }
                        CypienSDK.log("[ContentManager] Image fetched for tag=$tag")
                        CypienContentResult.Image(URL(imgUrl), hrefLink)
                    } else {
                        CypienContentResult.Empty
                    }
                } finally {
                    conn.disconnect()
                }
            }
            deliverResult(tag, result)
        } catch (e: Exception) {
            deliverResult(tag, CypienContentResult.Error("Network error: ${e.message}"))
        }
    }

    // MARK: - Auto Fetch

    /**
     * Auto-fetch content for slots matching the given screen type.
     * Called internally when trackScreen() is invoked.
     */
    suspend fun autoFetchContent(forScreenType: String) {
        val slots = CypienSDK.workspaceSettings.contentSettings.slots

        for ((tag, slotConfig) in slots) {
            if (!slotConfig.autoFetch) continue
            if (slotConfig.screenTypes.isNotEmpty() && !slotConfig.screenTypes.contains(forScreenType.lowercase())) continue
            if (!tagCallbacks.containsKey(tag)) continue // Only fetch if someone is listening

            when (slotConfig.type.lowercase()) {
                "description" -> { /* Needs SKU — developer must call fetchDescription manually */ }
                "product_image" -> { /* Needs SKU — developer must call fetchProductImage manually */ }
                "dynamic_image" -> fetchImage(tag)
            }
        }
    }

    // MARK: - Module Interest Signal (calc-aggregator showing-interest fallback chain)

    /**
     * Resolves the effective interest ID for a module by walking UP the interest hierarchy
     * from the raw interest until finding a node with `tracking[id] == true`. Falls back to
     * `interestHierarchy.defaults[module]` when no tracked ancestor is found.
     *
     * Mirror of web `workspaceSettingsManager.resolveModuleInterest`.
     */
    internal fun resolveModuleInterest(interestId: String, module: String): String? {
        val hierarchy = CypienSDK.workspaceSettings.interestHierarchy ?: return null
        val interests = hierarchy.interests
        val tracking = hierarchy.tracking
        val defaults = hierarchy.defaults

        var currentNode = interests.firstOrNull { node ->
            (node.secondId != null && node.secondId == interestId) || node.id == interestId
        }
        while (currentNode != null) {
            val sid = currentNode.secondId
            val iid = currentNode.id
            if ((sid != null && tracking[sid] == true) || tracking[iid] == true) {
                return sid ?: iid
            }
            val parentId = currentNode.parentId
            currentNode = if (parentId != null) interests.firstOrNull { it.id == parentId } else null
        }
        val defaultId = defaults[module]
        return if (!defaultId.isNullOrEmpty()) defaultId else null
    }

    /**
     * Fires `cypien_content_viewed` with module-specific interest params that calc-aggregator
     * reads in its showing-interest fallback chain:
     *  - cypien_product_description_interest_id
     *  - cypien_category_description_interest_id
     *  - cypien_product_title_interest_id
     *  - cypien_product_subtitle_interest_id
     *  - cypien_product_image_interest_id
     */
    internal fun fireContentViewedEvent(interestId: String, module: String) {
        if (interestId.isEmpty() || interestId == "-1") return
        val resolvedId = resolveModuleInterest(interestId, module) ?: return
        val interestName = CypienSDK.workspaceSettings.interestHierarchy?.interests?.firstOrNull { node ->
            (node.secondId != null && node.secondId == resolvedId) || node.id == resolvedId
        }?.name ?: resolvedId

        val params = mutableMapOf<String, Any>(
            "cypien_content_module" to module,
            "cypien_${module}_interest_id" to resolvedId,
            "cypien_${module}_interest" to interestName
        )
        val ws = CypienSDK.workspaceSettings.workspaceSpace ?: CypienSDK.config?.workspaceId
        if (!ws.isNullOrEmpty()) params["cypien_workspace"] = ws
        ProcessorManager.latestSegmentName()
            ?.takeIf { it.isNotEmpty() }
            ?.let { params["cypien_segment"] = it }

        CypienSDK.track("cypien_content_viewed", params)
    }

    // MARK: - Private

    private fun deliverResult(tag: String, result: CypienContentResult) {
        tagCallbacks[tag]?.forEach { it(result) }
    }

    fun reset() {
        tagCallbacks.clear()
    }
}
