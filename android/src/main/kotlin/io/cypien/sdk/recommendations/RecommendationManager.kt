package io.cypien.sdk.recommendations

import android.content.SharedPreferences
import io.cypien.sdk.experiment.ExperimentV2Manager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * Native JSON product card returned by `/sdk/v1/recommendations/:slotKey` or `/script/products/v1/cards`.
 */
data class CypienProductCard(
    val id: String,
    val sku: String? = null,
    val name: String,
    val url: String? = null,
    val imageUrl: String? = null,
    val price: Double? = null,
    val oldPrice: Double? = null,
    val currency: String? = null,
    val priceLabel: String? = null,
    val category: String? = null,
    val brand: String? = null,
    val inStock: Boolean? = null,
    val rank: Int? = null,
    val score: Double? = null
) {
    fun toMap(): Map<String, Any> = buildMap {
        put("id", id)
        put("name", name)
        sku?.let { put("sku", it) }
        url?.let { put("url", it) }
        imageUrl?.let { put("imageUrl", it) }
        price?.let { put("price", it) }
        oldPrice?.let { put("oldPrice", it) }
        currency?.let { put("currency", it) }
        priceLabel?.let { put("priceLabel", it) }
        category?.let { put("category", it) }
        brand?.let { put("brand", it) }
        inStock?.let { put("inStock", it) }
        rank?.let { put("rank", it) }
        score?.let { put("score", it) }
    }

    companion object {
        @JvmStatic
        fun fromMap(map: Map<String, Any?>): CypienProductCard? {
            val name = map["name"] as? String ?: return null
            val sku = map["sku"] as? String
            val id = (map["id"] as? String) ?: sku ?: java.util.UUID.randomUUID().toString()
            return CypienProductCard(
                id = id,
                sku = sku,
                name = name,
                url = map["url"] as? String,
                imageUrl = map["imageUrl"] as? String,
                price = (map["price"] as? Number)?.toDouble(),
                oldPrice = (map["oldPrice"] as? Number)?.toDouble(),
                currency = map["currency"] as? String,
                priceLabel = map["priceLabel"] as? String,
                category = map["category"] as? String,
                brand = map["brand"] as? String,
                inStock = map["inStock"] as? Boolean,
                rank = (map["rank"] as? Number)?.toInt(),
                score = (map["score"] as? Number)?.toDouble()
            )
        }
    }
}

data class CypienRecommendationResult(
    val slotKey: String,
    val strategy: String? = null,
    val listingUid: String? = null,
    val title: String? = null,
    val cards: List<CypienProductCard> = emptyList()
) {
    fun toMap(): Map<String, Any> = buildMap {
        put("slotKey", slotKey)
        put("cards", cards.map { it.toMap() })
        strategy?.let { put("strategy", it) }
        listingUid?.let { put("listingUid", it) }
        title?.let { put("title", it) }
    }
}

/**
 * Manages native JSON Recommendations (`GET /sdk/v1/recommendations/:slotKey`),
 * local `RECENTLY_VIEWED` SKU tracking (max 50 items, 30-day TTL) + `/script/products/v1/cards`,
 * and canonical `cypien_recommendation_impression` / `cypien_recommendation_click` events.
 */
class RecommendationManager(
    private val workspaceId: String,
    private val apiKey: String = "",
    baseURL: String,
    private val visitorIdProvider: () -> String? = { null },
    private val eventEmitter: (String, Map<String, Any>) -> Unit,
    private val prefs: SharedPreferences? = null,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    private val dataLoader: (suspend (url: String, apiKey: String) -> String?)? = null
) {

    companion object {
        const val RECOMMENDATIONS_BASE_PATH = "/sdk/v1/recommendations/"
        const val PRODUCT_CARDS_PATH = "/script/products/v1/cards"
        const val IMPRESSION_EVENT_NAME = "cypien_recommendation_impression"
        const val CLICK_EVENT_NAME = "cypien_recommendation_click"
        const val MAX_RECENTLY_VIEWED_COUNT = 50
        const val MAX_CARD_LOOKUP_IDS = 30
        const val RECENTLY_VIEWED_TTL_MS = 30L * 24L * 60L * 60L * 1000L
    }

    private data class ViewedEntry(val sku: String, val viewedAtMs: Long)

    private val origin = ExperimentV2Manager.deriveOrigin(baseURL)
    private val lock = Any()
    private val recentlyViewedKey get() = "cypien_recently_viewed_v1_$workspaceId"

    fun recommendationsUrl(slotKey: String, sku: String? = null, limit: Int? = null): String {
        val encodedSlot = URLEncoder.encode(slotKey, "UTF-8").replace("+", "%20")
        val params = mutableListOf("platform=android")
        if (workspaceId.isNotEmpty()) {
            params.add("workspaceId=${URLEncoder.encode(workspaceId, "UTF-8")}")
        }
        if (!sku.isNullOrEmpty()) {
            params.add("sku=${URLEncoder.encode(sku, "UTF-8")}")
        }
        if (limit != null && limit > 0) {
            params.add("limit=$limit")
        }
        visitorIdProvider()?.takeIf { it.isNotEmpty() }?.let {
            params.add("anonymousId=${URLEncoder.encode(it, "UTF-8")}")
        }
        return "$origin$RECOMMENDATIONS_BASE_PATH$encodedSlot?${params.joinToString("&")}"
    }

    fun productCardsUrl(ids: List<String>): String {
        val params = mutableListOf(
            "ids=${URLEncoder.encode(ids.joinToString(","), "UTF-8")}"
        )
        if (workspaceId.isNotEmpty()) {
            params.add("workspaceId=${URLEncoder.encode(workspaceId, "UTF-8")}")
        }
        return "$origin$PRODUCT_CARDS_PATH?${params.joinToString("&")}"
    }

    suspend fun fetch(
        slotKey: String,
        sku: String? = null,
        limit: Int? = null
    ): CypienRecommendationResult {
        if (slotKey.isEmpty()) return CypienRecommendationResult(slotKey)
        val url = recommendationsUrl(slotKey, sku, limit)
        val body = loadText(url) ?: return CypienRecommendationResult(slotKey)
        return try {
            val root = JSONObject(body)
            val payload = root.optJSONObject("data") ?: root
            val strategy = payload.optString("strategy", "").ifEmpty { null }
            val listingUid = payload.optString("listingUid", "")
                .ifEmpty { payload.optString("attributionId", "") }
                .ifEmpty { null }
            val title = payload.optString("title", "").ifEmpty { null }
            val rawArray = payload.optJSONArray("cards")
                ?: payload.optJSONArray("items")
                ?: payload.optJSONArray("products")
                ?: JSONArray()
            var cards = parseCardsArray(rawArray)

            if (cards.isEmpty() && strategy.equals("RECENTLY_VIEWED", ignoreCase = true)) {
                cards = fetchRecentlyViewed(limit ?: 10)
            }
            if (limit != null && limit > 0 && cards.size > limit) {
                cards = cards.take(limit)
            }
            CypienRecommendationResult(
                slotKey = slotKey,
                strategy = strategy,
                listingUid = listingUid,
                title = title,
                cards = cards
            )
        } catch (_: Exception) {
            CypienRecommendationResult(slotKey)
        }
    }

    // MARK: - Local RECENTLY_VIEWED Store (max 50, 30d TTL)

    fun recordViewedProduct(sku: String) {
        val trimmed = sku.trim()
        if (trimmed.isEmpty()) return
        val now = nowMs()
        synchronized(lock) {
            val entries = loadPrunedEntriesUnlocked(now).filterNot { it.sku == trimmed }.toMutableList()
            entries.add(0, ViewedEntry(trimmed, now))
            val capped = if (entries.size > MAX_RECENTLY_VIEWED_COUNT) {
                entries.subList(0, MAX_RECENTLY_VIEWED_COUNT)
            } else {
                entries
            }
            saveEntriesUnlocked(capped)
        }
    }

    fun getRecentlyViewedSkus(limit: Int = MAX_RECENTLY_VIEWED_COUNT): List<String> {
        val now = nowMs()
        return synchronized(lock) {
            val entries = loadPrunedEntriesUnlocked(now)
            saveEntriesUnlocked(entries)
            entries.take(limit.coerceAtLeast(0)).map { it.sku }
        }
    }

    suspend fun fetchRecentlyViewed(limit: Int = 10): List<CypienProductCard> {
        val effectiveLimit = limit.coerceIn(1, MAX_CARD_LOOKUP_IDS)
        val skus = getRecentlyViewedSkus(effectiveLimit)
        if (skus.isEmpty()) return emptyList()

        val url = productCardsUrl(skus)
        val body = loadText(url) ?: return emptyList()
        return try {
            val root = JSONObject(body)
            val payload = root.optJSONObject("data") ?: root
            val cardsArr = payload.optJSONArray("cards") ?: return emptyList()
            val byKey = mutableMapOf<String, CypienProductCard>()
            for (i in 0 until cardsArr.length()) {
                val obj = cardsArr.optJSONObject(i) ?: continue
                val parsed = parseCardObject(obj, defaultRank = null) ?: continue
                val lookupKey = obj.optString("requestedId", "").ifEmpty { parsed.sku ?: parsed.id }
                byKey[lookupKey] = parsed
            }
            skus.mapIndexedNotNull { index, sku ->
                byKey[sku]?.copy(sku = byKey[sku]?.sku ?: sku, rank = index + 1)
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    // MARK: - Telemetry Events

    fun trackImpression(
        slotKey: String,
        cards: List<CypienProductCard>,
        strategy: String? = null,
        listingUid: String? = null
    ) {
        val params = mutableMapOf<String, Any>(
            "module_type" to "DYNAMIC_LISTING",
            "cypien_slot_key" to slotKey,
            "cypien_card_count" to cards.size,
            "cypien_product_skus" to cards.map { it.sku ?: it.id }
        )
        if (!strategy.isNullOrEmpty()) params["cypien_recommendation_strategy"] = strategy
        if (!listingUid.isNullOrEmpty()) params["cypien_custom_listing_uid"] = listingUid
        eventEmitter(IMPRESSION_EVENT_NAME, params)
    }

    fun trackClick(
        slotKey: String,
        card: CypienProductCard,
        rank: Int? = null,
        strategy: String? = null,
        listingUid: String? = null
    ) {
        val params = mutableMapOf<String, Any>(
            "module_type" to "DYNAMIC_LISTING",
            "cypien_slot_key" to slotKey,
            "cypien_custom_product_id" to card.id,
            "cypien_clicked_at" to nowMs()
        )
        val resolvedSku = card.sku ?: card.id.takeIf { it.isNotEmpty() }
        if (resolvedSku != null) params["cypien_custom_product_sku"] = resolvedSku
        (rank ?: card.rank)?.let { params["cypien_custom_product_rank"] = it }
        if (!card.url.isNullOrEmpty()) params["cypien_custom_product_url"] = card.url
        if (!strategy.isNullOrEmpty()) params["cypien_recommendation_strategy"] = strategy
        if (!listingUid.isNullOrEmpty()) params["cypien_custom_listing_uid"] = listingUid
        eventEmitter(CLICK_EVENT_NAME, params)
    }

    fun reset() {
        synchronized(lock) {
            prefs?.edit()?.remove(recentlyViewedKey)?.apply()
        }
    }

    // MARK: - Private Helpers

    private fun parseCardsArray(arr: JSONArray): List<CypienProductCard> {
        val out = mutableListOf<CypienProductCard>()
        for (i in 0 until arr.length()) {
            val obj = arr.optJSONObject(i) ?: continue
            parseCardObject(obj, defaultRank = i + 1)?.let { out.add(it) }
        }
        return out
    }

    private fun parseCardObject(obj: JSONObject, defaultRank: Int?): CypienProductCard? {
        val name = obj.optString("name", "").ifEmpty { obj.optString("title", "") }
        val sku = obj.optString("sku", "").ifEmpty { obj.optString("requestedId", "").ifEmpty { null } }
        val id = obj.optString("id", "")
            .ifEmpty { obj.optString("itemId", "") }
            .ifEmpty { sku ?: return null }
        val imageUrl = obj.optString("imageUrl", "").ifEmpty {
            val imgs = obj.optJSONArray("imageUrls")
            if (imgs != null && imgs.length() > 0) imgs.optString(0, "").ifEmpty { null } else null
        }
        return CypienProductCard(
            id = id,
            sku = sku,
            name = name,
            url = obj.optString("url", "").ifEmpty { null },
            imageUrl = imageUrl,
            price = if (obj.has("price") && !obj.isNull("price")) obj.optDouble("price") else null,
            oldPrice = if (obj.has("oldPrice") && !obj.isNull("oldPrice")) obj.optDouble("oldPrice") else null,
            currency = obj.optString("currency", "").ifEmpty { null },
            priceLabel = obj.optString("priceLabel", "").ifEmpty { null },
            category = obj.optString("category", "").ifEmpty { null },
            brand = obj.optString("brand", "").ifEmpty { null },
            inStock = if (obj.has("inStock") && !obj.isNull("inStock")) obj.optBoolean("inStock") else null,
            rank = if (obj.has("rank") && !obj.isNull("rank")) obj.optInt("rank") else defaultRank,
            score = if (obj.has("score") && !obj.isNull("score")) obj.optDouble("score") else null
        )
    }

    private fun loadPrunedEntriesUnlocked(now: Long): List<ViewedEntry> {
        val raw = prefs?.getString(recentlyViewedKey, null) ?: return emptyList()
        val cutoff = now - RECENTLY_VIEWED_TTL_MS
        return try {
            val arr = JSONArray(raw)
            val result = mutableListOf<ViewedEntry>()
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val sku = obj.optString("sku", "")
                val ts = obj.optLong("viewedAt", 0L)
                if (sku.isNotEmpty() && ts >= cutoff) {
                    result.add(ViewedEntry(sku, ts))
                }
            }
            result
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveEntriesUnlocked(entries: List<ViewedEntry>) {
        val p = prefs ?: return
        if (entries.isEmpty()) {
            p.edit().remove(recentlyViewedKey).apply()
            return
        }
        val arr = JSONArray()
        for (e in entries) {
            arr.put(JSONObject().put("sku", e.sku).put("viewedAt", e.viewedAtMs))
        }
        p.edit().putString(recentlyViewedKey, arr.toString()).apply()
    }

    private suspend fun loadText(url: String): String? {
        if (dataLoader != null) {
            return dataLoader.invoke(url, apiKey)
        }
        return withContext(Dispatchers.IO) {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    setRequestProperty("Accept", "application/json")
                    if (apiKey.isNotEmpty()) setRequestProperty("X-Cypien-Api-Key", apiKey)
                }
                if (conn.responseCode !in 200..299) return@withContext null
                conn.inputStream.bufferedReader().use { it.readText() }
            } catch (_: Exception) {
                null
            } finally {
                conn?.disconnect()
            }
        }
    }
}
