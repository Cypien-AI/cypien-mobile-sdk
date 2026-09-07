package io.cypien.sdk

import io.cypien.sdk.core.CypienBridgeCodec
import io.cypien.sdk.core.CypienEventType
import io.cypien.sdk.core.CypienPathMatchType
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CypienBridgeCodecTest {
    @Test
    fun configAndItemsDecodeAtBridgeSeam() {
        val config = CypienBridgeCodec.config(mapOf(
            "workspaceId" to "42",
            "apiKey" to "key",
            "endpointURL" to "https://example.test/events",
            "emitInterval" to 9,
            "maxCypienGeofences" to 12,
            "workspaceSettings" to mapOf(
                "networkPattern" to "/checkout",
                "pageSettings" to mapOf(
                    "excludePaths" to listOf("admin"),
                    "pages" to listOf(mapOf(
                        "path" to "product", "matchType" to "startsWith", "type" to "detail"
                    ))
                ),
                "conversionSettings" to mapOf(
                    "conversionEvents" to listOf(mapOf(
                        "event" to "add_to_wishlist", "path" to "thanks", "matchType" to "exact"
                    )),
                    "forms" to listOf(mapOf(
                        "type" to "screen_view", "formId" to "lead", "trackFieldDetails" to true
                    ))
                )
            )
        ))!!

        assertEquals("42", config.workspaceId)
        assertEquals(9, config.emitInterval)
        assertEquals(12, config.maxCypienGeofences)
        assertEquals(listOf("admin"), config.workspaceSettings?.pageSettings?.excludePaths)
        assertEquals(CypienPathMatchType.STARTS_WITH, config.workspaceSettings?.pageSettings?.pages?.first()?.matchType)
        assertEquals(CypienEventType.ADD_TO_WISHLIST, config.workspaceSettings?.conversionSettings?.screens?.first()?.type)
        assertEquals("lead", config.workspaceSettings?.conversionSettings?.forms?.first()?.formId)
        assertEquals(CypienEventType.SCREEN_VIEW, config.workspaceSettings?.conversionSettings?.forms?.first()?.type)
        assertEquals("/checkout", config.workspaceSettings?.conversionSettings?.networkPatterns?.first()?.urlPattern)
        assertEquals(CypienEventType.ELEMENT_TAP, CypienEventType.entries.first { it.value == "element_tap" })

        val defaulted = CypienBridgeCodec.config(mapOf("workspaceId" to "42"))!!
        assertEquals("", defaulted.apiKey)
        assertEquals("gateway.cypien.ai", defaulted.endpointURL.host)
        assertNull(CypienBridgeCodec.config(mapOf("workspaceId" to "42", "endpointURL" to "relative")))

        val items = CypienBridgeCodec.items(listOf(mapOf(
            "itemId" to "sku", "itemName" to "Shoe", "price" to 12, "quantity" to 2
        )))
        assertEquals("sku", items.first().itemId)
        assertEquals(12.0, items.first().price)
        assertEquals(2, items.first().quantity)
        assertNull(CypienBridgeCodec.config(emptyMap()))
    }
}
