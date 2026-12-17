package io.cypien.sdk

import android.content.Context
import io.cypien.sdk.recommendations.RecommendationManager
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class RecommendationManagerTest {

    @Test
    fun fetchRecommendationsAndTrackEvents() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("reco_test_${System.nanoTime()}", Context.MODE_PRIVATE)
        var capturedUrl: String? = null
        var capturedApiKey: String? = null
        val emitted = mutableListOf<Pair<String, Map<String, Any>>>()

        val responseJson = """
            {
              "strategy": "SIMILAR_PRODUCTS",
              "listingUid": "lst-100",
              "title": "Similar Picks",
              "cards": [
                {
                  "id": "p-1",
                  "sku": "SKU-101",
                  "name": "Winter Boot",
                  "url": "https://shop.example/p/sku-101",
                  "imageUrl": "https://cdn.example/sku-101.jpg",
                  "price": 1499.9,
                  "currency": "TRY"
                },
                {
                  "id": "p-2",
                  "sku": "SKU-102",
                  "name": "Wool Coat",
                  "url": "https://shop.example/p/sku-102",
                  "imageUrls": ["https://cdn.example/sku-102.jpg"],
                  "price": 2499.0,
                  "currency": "TRY"
                }
              ]
            }
        """.trimIndent()

        val manager = RecommendationManager(
            workspaceId = "66",
            apiKey = "cyp_sdk_reco_key",
            baseURL = "https://gateway.cypien.ai/sdk/v1/collect",
            visitorIdProvider = { "anon-1" },
            eventEmitter = { name, params -> emitted.add(name to params) },
            prefs = prefs,
            dataLoader = { url, apiKey ->
                capturedUrl = url
                capturedApiKey = apiKey
                responseJson
            }
        )

        val result = manager.fetch("pdp_reco_1", sku = "SKU-999", limit = 4)

        assertTrue(capturedUrl!!.contains("/sdk/v1/recommendations/pdp_reco_1"))
        assertTrue(capturedUrl!!.contains("sku=SKU-999"))
        assertTrue(capturedUrl!!.contains("limit=4"))
        assertEquals("cyp_sdk_reco_key", capturedApiKey)
        assertEquals("SIMILAR_PRODUCTS", result.strategy)
        assertEquals("lst-100", result.listingUid)
        assertEquals(2, result.cards.size)
        assertEquals(1, result.cards[0].rank)
        assertEquals("https://cdn.example/sku-102.jpg", result.cards[1].imageUrl)

        manager.trackImpression("pdp_reco_1", result.cards, result.strategy, result.listingUid)
        manager.trackClick("pdp_reco_1", result.cards[1], rank = 2, strategy = result.strategy, listingUid = result.listingUid)

        assertEquals(2, emitted.size)
        assertEquals("cypien_recommendation_impression", emitted[0].first)
        assertEquals("pdp_reco_1", emitted[0].second["cypien_slot_key"])
        assertEquals(2, emitted[0].second["cypien_card_count"])

        assertEquals("cypien_recommendation_click", emitted[1].first)
        assertEquals("SKU-102", emitted[1].second["cypien_custom_product_sku"])
        assertEquals(2, emitted[1].second["cypien_custom_product_rank"])
    }

    @Test
    fun recentlyViewedStoreCapTtlAndProductCardsHydration() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("reco_rv_${System.nanoTime()}", Context.MODE_PRIVATE)
        var currentMs = 1_700_000_000_000L
        var requestedUrl: String? = null

        val cardsJson = """
            {
              "schemaVersion": 1,
              "cards": [
                {
                  "requestedId": "SKU-55",
                  "id": "card-55",
                  "sku": "SKU-55",
                  "name": "Product 55",
                  "url": "https://shop.example/55",
                  "imageUrls": ["https://cdn.example/55.jpg"],
                  "price": 199.0,
                  "currency": "TRY"
                },
                {
                  "requestedId": "SKU-54",
                  "id": "card-54",
                  "sku": "SKU-54",
                  "name": "Product 54",
                  "url": "https://shop.example/54",
                  "imageUrls": ["https://cdn.example/54.jpg"],
                  "price": 299.0,
                  "currency": "TRY"
                }
              ]
            }
        """.trimIndent()

        val manager = RecommendationManager(
            workspaceId = "66",
            apiKey = "key",
            baseURL = "https://gateway.cypien.ai",
            eventEmitter = { _, _ -> },
            prefs = prefs,
            nowMs = { currentMs },
            dataLoader = { url, _ ->
                requestedUrl = url
                cardsJson
            }
        )

        for (i in 1..55) {
            currentMs += 1000L
            manager.recordViewedProduct("SKU-$i")
        }

        val skus = manager.getRecentlyViewedSkus()
        assertEquals(50, skus.size)
        assertEquals("SKU-55", skus.first())
        assertEquals("SKU-6", skus.last())

        val cards = manager.fetchRecentlyViewed(limit = 2)
        assertTrue(requestedUrl!!.contains("/script/products/v1/cards"))
        assertEquals(listOf("SKU-55", "SKU-54"), cards.map { it.sku })
        assertEquals(1, cards.first().rank)

        currentMs += RecommendationManager.RECENTLY_VIEWED_TTL_MS + 10_000L
        assertTrue(manager.getRecentlyViewedSkus().isEmpty())
    }

    @Test
    fun fetchUnwrapsGatewayDataEnvelopeAndItemId() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("reco_wrap_${System.nanoTime()}", Context.MODE_PRIVATE)
        val wrappedJson = """
            {
              "status": "success",
              "data": {
                "workspaceId": 63,
                "slotKey": "loyalty_home_campaigns",
                "attributionId": "rec_63_loyalty_home_campaigns_abc",
                "cards": [
                  {
                    "itemId": "132959",
                    "sku": "8968783-TURKUAZ-XS",
                    "name": "Kısa Sporcu Atleti - 500",
                    "price": 750,
                    "currency": null,
                    "imageUrl": "https://dev-asset.cypien.ai/birtat/catalog/products/8968783-kisa-atlet-500.jpg",
                    "url": "https://dev.birtatcypien.com/urun/test",
                    "category": "Giyim"
                  }
                ]
              }
            }
        """.trimIndent()

        val manager = RecommendationManager(
            workspaceId = "63",
            apiKey = "key",
            baseURL = "https://preprod-user-watch.cypien.ai",
            eventEmitter = { _, _ -> },
            prefs = prefs,
            dataLoader = { _, _ -> wrappedJson }
        )

        val result = manager.fetch("loyalty_home_campaigns", limit = 6)
        assertEquals(1, result.cards.size)
        assertEquals("132959", result.cards[0].id)
        assertEquals("8968783-TURKUAZ-XS", result.cards[0].sku)
        assertEquals("Kısa Sporcu Atleti - 500", result.cards[0].name)
        assertEquals("rec_63_loyalty_home_campaigns_abc", result.listingUid)
    }
}
