package io.cypien.sdk

import android.content.Context
import io.cypien.sdk.inapp.CypienInAppFrequencyStore
import io.cypien.sdk.inapp.CypienInAppMessage
import io.cypien.sdk.inapp.CypienInAppPresentation
import io.cypien.sdk.inapp.CypienInAppPresenter
import io.cypien.sdk.studio.CypienStudioPairing
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class GenUiInAppAndStudioTest {

    @Test
    fun parseManifestAndScreenMatching() {
        val json = """
            {
              "messages": [
                {
                  "layerUid": "layer_1",
                  "name": "Welcome Popup",
                  "presentation": "popup",
                  "html": "<div>Hi</div>",
                  "screenPattern": "Home*",
                  "maxShowCount": 2,
                  "cooldownHours": 6.0
                },
                {
                  "layer_uid": "layer_2",
                  "title": "Inline Slot",
                  "presentation_mode": "inline_slot",
                  "html": "<div>Slot</div>",
                  "slot_key": "home_hero"
                }
              ]
            }
        """.trimIndent()

        val messages = CypienInAppMessage.parseManifest(json)
        assertEquals(2, messages.size)
        assertEquals(CypienInAppPresentation.POPUP, messages[0].presentation)
        assertEquals("layer_1", messages[0].layerUid)
        assertTrue(messages[0].matchesScreen("HomeScreen"))
        assertFalse(messages[0].matchesScreen("Checkout"))

        assertEquals(CypienInAppPresentation.INLINE_SLOT, messages[1].presentation)
        assertEquals("home_hero", messages[1].slotKey)
        assertTrue(messages[1].matchesScreen("AnyScreen"))
    }

    @Test
    fun frequencyCapEnforcesMaxCountAndCooldown() {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("inapp_freq_${System.nanoTime()}", Context.MODE_PRIVATE)
        var clock = 1_700_000_000L
        val store = CypienInAppFrequencyStore(prefs = prefs, nowSeconds = { clock })

        val msg = CypienInAppMessage(
            layerUid = "promo_1",
            name = "Promo",
            presentation = CypienInAppPresentation.BOTTOM_SHEET,
            html = "<div>Promo</div>",
            maxShowCount = 2,
            cooldownHours = 4.0
        )

        assertTrue(store.canShow(msg))
        store.recordImpression(msg.layerUid)
        assertEquals(1, store.showCount("promo_1"))

        clock += 2 * 3600L
        assertFalse(store.canShow(msg))

        clock += 3 * 3600L
        assertTrue(store.canShow(msg))
        store.recordImpression(msg.layerUid)
        assertEquals(2, store.showCount("promo_1"))

        clock += 24 * 3600L
        assertFalse(store.canShow(msg))

        store.reset()
        assertEquals(0, store.showCount("promo_1"))
        assertTrue(store.canShow(msg))
    }

    @Test
    fun presenterFetchesManifestAndEmitsBridgeEvents() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("inapp_presenter_${System.nanoTime()}", Context.MODE_PRIVATE)
        var capturedUrl: String? = null
        var capturedApiKey: String? = null
        val events = mutableListOf<Pair<String, Map<String, Any>>>()

        val manifestJson = """
            {
              "messages": [
                {
                  "layerUid": "inapp_42",
                  "name": "Flash Deal",
                  "presentation": "banner",
                  "html": "<div>Deal</div>",
                  "slotKey": "banner_1"
                }
              ]
            }
        """.trimIndent()

        val presenter = CypienInAppPresenter(
            workspaceId = "63",
            apiKey = "cyp_android_key",
            baseURL = "https://gateway.cypien.ai/sdk/v1/collect",
            activityProvider = { null },
            eventEmitter = { event, params -> events.add(event to params) },
            prefs = prefs,
            httpFetcher = { url, headers ->
                capturedUrl = url
                capturedApiKey = headers["X-Cypien-Api-Key"]
                200 to manifestJson
            }
        )

        val messages = presenter.refreshManifest()
        assertEquals(1, messages.size)
        assertTrue(capturedUrl!!.contains("/sdk/v1/in-app/manifest"))
        assertEquals("cyp_android_key", capturedApiKey)
        assertEquals("inapp_42", presenter.messageForSlot("banner_1")?.layerUid)

        presenter.handleBridgeAction(messages[0], "deep_link", "cypienloyalty://campaigns/1")
        presenter.handleBridgeClose(messages[0])

        assertEquals("cypien_content_click", events[0].first)
        assertEquals("deep_link", events[0].second["action_type"])
        assertEquals("cypien_content_close", events[1].first)
    }

    @Test
    fun studioPairingDeepLinkParsingAndPolling() = runBlocking {
        assertEquals("tok_abc", CypienStudioPairing.parseSessionToken("cypien-studio?session=tok_abc"))
        assertEquals("tok_xyz", CypienStudioPairing.parseSessionToken("cypien-studio://pair?session=tok_xyz"))
        assertEquals("tok_app", CypienStudioPairing.parseSessionToken("cypienloyalty://cypien-studio?session=tok_app"))
        assertEquals("tok_web", CypienStudioPairing.parseSessionToken("https://app.cypien.ai/cypien-studio?session=tok_web"))
        assertNull(CypienStudioPairing.parseSessionToken("cypienloyalty://campaigns?id=1"))
        assertNull(CypienStudioPairing.parseSessionToken("cypien-studio://pair"))

        var impressions = 0
        val presenter = CypienInAppPresenter(
            workspaceId = "63",
            apiKey = "cyp_key",
            baseURL = "https://gateway.cypien.ai",
            activityProvider = { null },
            eventEmitter = { event, _ -> if (event == "cypien_content_impression") impressions++ }
        )

        var responseCode = 200
        val previewJson = """
            {
              "status": "active",
              "activePreview": {
                "previewId": "prev_99",
                "presentation": "toast",
                "html": "<div>Toast Preview</div>",
                "name": "Live Toast"
              }
            }
        """.trimIndent()

        val studio = CypienStudioPairing(
            workspaceId = "63",
            apiKey = "cyp_key",
            baseURL = "https://gateway.cypien.ai",
            presenter = presenter,
            activityProvider = { null },
            httpExecutor = { _, _, _, _ -> responseCode to previewJson }
        )

        studio.pollOnce("tok_1")
        studio.pollOnce("tok_1")
        assertEquals("prev_99", studio.lastPreviewId)
        assertEquals(1, impressions)

        responseCode = 404
        studio.pollOnce("tok_1")
        assertFalse(studio.isPaired)
        assertNull(studio.sessionToken)
    }

    @Test
    fun inlineSlotLivePreviewRoutesToMountedListenerAndSupportsTargetingSlotKey() = runBlocking {
        val received = mutableListOf<Pair<String, String?>>()
        val presenter = CypienInAppPresenter(
            workspaceId = "63",
            apiKey = "cyp_key",
            baseURL = "https://gateway.cypien.ai",
            activityProvider = { null },
            eventEmitter = { _, _ -> }
        )

        val listener = CypienInAppPresenter.InlinePreviewListener { slotKey, msg ->
            received.add(slotKey to msg?.layerUid)
        }
        presenter.registerInlinePreviewListener("loyalty_home_hero", listener)
        assertTrue(presenter.hasMountedInlineSlot("loyalty_home_hero"))
        assertFalse(presenter.hasMountedInlineSlot("other_slot"))

        val previewJson = """
            {
              "status": "active",
              "activePreview": {
                "previewId": "prev_inline_42",
                "presentation": "inline_slot",
                "html": "<div>Inline Hero</div>",
                "name": "Hero Inline",
                "targeting": {
                  "slotKey": "loyalty_home_hero"
                }
              }
            }
        """.trimIndent()

        val studio = CypienStudioPairing(
            workspaceId = "63",
            apiKey = "cyp_key",
            baseURL = "https://gateway.cypien.ai",
            presenter = presenter,
            activityProvider = { null },
            httpExecutor = { _, _, _, _ -> 200 to previewJson }
        )

        studio.pollOnce("tok_inline")
        org.robolectric.shadows.ShadowLooper.idleMainLooper()

        assertEquals("prev_inline_42", presenter.messageForSlot("loyalty_home_hero")?.layerUid)
        assertEquals("loyalty_home_hero" to "prev_inline_42", received.last())

        // Wildcard inline preview matches any slot
        presenter.presentPreview(
            html = "<div>Wildcard</div>",
            presentation = CypienInAppPresentation.INLINE_SLOT,
            layerUid = "prev_wild"
        )
        org.robolectric.shadows.ShadowLooper.idleMainLooper()
        assertEquals("prev_wild", presenter.messageForSlot("other_slot")?.layerUid)

        presenter.clearInlinePreview("loyalty_home_hero")
        org.robolectric.shadows.ShadowLooper.idleMainLooper()
        assertNull(presenter.messageForSlot("loyalty_home_hero"))

        presenter.unregisterInlinePreviewListener("loyalty_home_hero", listener)
        assertFalse(presenter.hasMountedInlineSlot("loyalty_home_hero"))
    }
}
