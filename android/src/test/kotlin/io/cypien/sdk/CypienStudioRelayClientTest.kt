package io.cypien.sdk

import io.cypien.sdk.studio.CypienClspEnvelope
import io.cypien.sdk.studio.CypienMobileSlotDescriptor
import io.cypien.sdk.studio.CypienStudioPairingLink
import io.cypien.sdk.studio.CypienStudioPreviewPresentation
import io.cypien.sdk.studio.CypienStudioRelayClient
import io.cypien.sdk.studio.CypienStudioRelayStatus
import io.cypien.sdk.studio.CypienStudioSlotRect
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class CypienStudioRelayClientTest {

    // ── Deep Link Parsing ──────────────────────────────────────────────────

    @Test
    fun parseDeepLink_validCustomScheme() {
        val parsed = CypienStudioRelayClient.parseDeepLink(
            "cypien://cypien-studio?code=abc123_XYZ-9&ws=63"
        )
        assertEquals(CypienStudioPairingLink("abc123_XYZ-9", 63), parsed)
    }

    @Test
    fun parseDeepLink_validPathFallback() {
        val parsed = CypienStudioRelayClient.parseDeepLink(
            "https://app.example.com/cypien-studio?code=pair_token&ws=101"
        )
        assertEquals(CypienStudioPairingLink("pair_token", 101), parsed)
    }

    @Test
    fun parseDeepLink_rejectsNonStudioUrlsAndInvalidParams() {
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://product/123"))
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://cypien-studio?ws=63"))
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://cypien-studio?code=abc&ws=0"))
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://cypien-studio?code=abc&ws=-5"))
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://cypien-studio?code=abc&ws=notanumber"))
        val tooLongCode = "a".repeat(257)
        assertNull(CypienStudioRelayClient.parseDeepLink("cypien://cypien-studio?code=$tooLongCode&ws=63"))
    }

    // ── On-Device PII Sanitization ─────────────────────────────────────────

    @Test
    fun sanitizeSlots_dropsSensitiveAndRedactsSensitiveAccessibilityId() {
        val slots = listOf(
            CypienMobileSlotDescriptor(
                slotTag = "hero_banner",
                screenName = "Home",
                accessibilityId = "home_hero_container",
                rect = CypienStudioSlotRect(10.4, 20.6, 375.2, 140.8),
                sensitive = false
            ),
            CypienMobileSlotDescriptor(
                slotTag = "checkout_card_input",
                screenName = "Checkout",
                accessibilityId = "card_field",
                rect = CypienStudioSlotRect(0.0, 0.0, 200.0, 40.0),
                sensitive = false
            ),
            CypienMobileSlotDescriptor(
                slotTag = "user_password_box",
                screenName = "Login",
                rect = CypienStudioSlotRect(0.0, 0.0, 200.0, 40.0),
                sensitive = false
            ),
            CypienMobileSlotDescriptor(
                slotTag = "custom_flagged_slot",
                screenName = "Profile",
                rect = CypienStudioSlotRect(0.0, 0.0, 200.0, 40.0),
                sensitive = true
            ),
            CypienMobileSlotDescriptor(
                slotTag = "cart_promo_slot",
                screenName = "Cart",
                accessibilityId = "otp_hidden_hint",
                rect = CypienStudioSlotRect(12.1, 300.9, 350.0, 88.0),
                sensitive = false
            )
        )

        val sanitized = CypienStudioRelayClient.sanitizeSlots(slots)
        assertEquals(2, sanitized.size)

        assertEquals("hero_banner", sanitized[0].slotTag)
        assertEquals("home_hero_container", sanitized[0].accessibilityId)
        assertEquals(CypienStudioSlotRect(10.0, 21.0, 375.0, 141.0), sanitized[0].rect)

        assertEquals("cart_promo_slot", sanitized[1].slotTag)
        assertNull(sanitized[1].accessibilityId)
        assertEquals(CypienStudioSlotRect(12.0, 301.0, 350.0, 88.0), sanitized[1].rect)
    }

    // ── Pairing & CLSP v2 Envelope Handling ────────────────────────────────

    @Test
    fun pairAndHandleStageDiscoverPreviewApplyClearAndSessionClosed() = runTest {
        data class RecordedRequest(
            val method: String,
            val url: String,
            val auth: String?,
            val body: JSONObject
        )

        val recorded = mutableListOf<RecordedRequest>()

        val client = CypienStudioRelayClient(
            httpExecutor = { method, url, headers, body ->
                recorded.add(
                    RecordedRequest(
                        method = method,
                        url = url,
                        auth = headers["Authorization"],
                        body = if (!body.isNullOrEmpty()) JSONObject(body) else JSONObject()
                    )
                )
                if (url.endsWith("/studio-relay/sessions/claim")) {
                    200 to """{"sessionId":"sess_0123456789abcdef0123456789abcdef","workspaceId":63,"agentToken":"tok_secret_123","expiresInSeconds":1800}"""
                } else {
                    200 to """{"ok":true}"""
                }
            },
            enableSseStream = false
        )

        client.setCurrentScreen("Home")
        client.screenshotProvider = {
            io.cypien.sdk.studio.LiveMirrorSnapshot(
                screenshotDataUrl = "data:image/jpeg;base64,AndroidLiveMirrorMock",
                width = 390,
                height = 844
            )
        }
        client.registerSlot(
            CypienMobileSlotDescriptor(
                slotTag = "hero_banner",
                screenName = "Home",
                rect = CypienStudioSlotRect(0.0, 100.0, 390.0, 140.0)
            )
        )
        client.registerSlot(
            CypienMobileSlotDescriptor(
                slotTag = "cvv_input",
                screenName = "Checkout",
                rect = CypienStudioSlotRect(0.0, 200.0, 100.0, 40.0)
            )
        )

        val sessionId = client.pair(
            rawUrl = "cypien://cypien-studio?code=pair_code_1&ws=63",
            gatewayBaseUrl = "https://dev-gateway.cypien.ai",
            bundleId = "io.cypien.testapp"
        )

        assertEquals("sess_0123456789abcdef0123456789abcdef", sessionId)
        assertEquals(CypienStudioRelayStatus.Connected(sessionId), client.status)
        assertEquals(1, recorded.size)
        assertTrue(recorded[0].url.endsWith("/studio-relay/sessions/claim"))
        assertEquals("pair_code_1", recorded[0].body.getString("pairingCode"))
        assertEquals(63, recorded[0].body.getInt("workspaceId"))
        assertEquals("io.cypien.testapp", recorded[0].body.getString("bundleId"))
        assertEquals("android", recorded[0].body.getJSONObject("deviceInfo").getString("platform"))

        // 1. stage.discover -> posts sanitized stage.discovered
        val discoverHandled = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-discover-1",
                sessionId = sessionId,
                from = "dashboard",
                method = "stage.discover"
            )
        )
        assertTrue(discoverHandled)
        assertEquals(2, recorded.size)
        assertTrue(recorded[1].url.endsWith("/studio-relay/sessions/$sessionId/agent-messages"))
        assertEquals("Bearer tok_secret_123", recorded[1].auth)
        assertEquals("stage.discovered", recorded[1].body.getString("method"))
        assertEquals("req-discover-1", recorded[1].body.getString("id"))
        val discoveredParams = recorded[1].body.getJSONObject("params")
        val discoveredItems = discoveredParams.getJSONArray("items")
        assertEquals(1, discoveredItems.length())
        assertEquals("mobile-slot", discoveredItems.getJSONObject(0).getString("kind"))
        assertEquals("hero_banner", discoveredItems.getJSONObject(0).getString("id"))
        assertEquals("data:image/jpeg;base64,AndroidLiveMirrorMock", discoveredParams.getString("screenshotDataUrl"))
        assertEquals(390, discoveredParams.getJSONObject("viewport").getInt("width"))
        assertEquals(844, discoveredParams.getJSONObject("viewport").getInt("height"))

        // 2. preview.apply WITHOUT sig -> REJECTED (Zero-Trust)
        val unsignedApply = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-apply-unsigned",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "p1")
                            .put("slotTag", "hero_banner")
                            .put("html", "<div>Injected</div>")
                    )
                ),
                sig = null
            )
        )
        assertFalse(unsignedApply)
        assertTrue(client.activePreviews.isEmpty())
        assertEquals(2, recorded.size)

        // 3. preview.apply WITH sig -> APPLIED (inline + popup) and replies preview.applied
        val signedApply = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-apply-signed",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray()
                        .put(
                            JSONObject()
                                .put("key", "inline_1")
                                .put("slotTag", "hero_banner")
                                .put("presentation", "inline_slot")
                                .put("html", "<div style='color:blue'>Live Hero</div>")
                        )
                        .put(
                            JSONObject()
                                .put("key", "popup_1")
                                .put("kind", "popup")
                                .put("title", "Flash Sale")
                                .put("html", "<div>20% Off</div>")
                        )
                ),
                sig = "hmac_valid_sig_abc"
            )
        )
        assertTrue(signedApply)
        assertEquals(2, client.activePreviews.size)
        assertEquals(
            "<div style='color:blue'>Live Hero</div>",
            client.inlinePreviewsBySlot["hero_banner"]?.html
        )
        assertEquals("popup_1", client.overlayPreview?.id)
        assertEquals(CypienStudioPreviewPresentation.POPUP, client.overlayPreview?.presentation)
        assertEquals(3, recorded.size)
        assertEquals("preview.applied", recorded[2].body.getString("method"))
        assertEquals("req-apply-signed", recorded[2].body.getString("id"))

        // 4. preview.clear WITHOUT sig -> REJECTED
        val unsignedClear = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-clear-unsigned",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.clear",
                sig = ""
            )
        )
        assertFalse(unsignedClear)
        assertEquals(2, client.activePreviews.size)

        // 5. preview.clear WITH sig -> CLEARS previews
        val signedClear = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-clear-signed",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.clear",
                sig = "hmac_valid_sig_clear"
            )
        )
        assertTrue(signedClear)
        assertTrue(client.activePreviews.isEmpty())
        assertTrue(client.inlinePreviewsBySlot.isEmpty())
        assertNull(client.overlayPreview)

        // 6. session.closed -> disconnects cleanly
        val closedHandled = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-close",
                sessionId = sessionId,
                from = "dashboard",
                method = "session.closed"
            )
        )
        assertTrue(closedHandled)
        assertEquals(CypienStudioRelayStatus.Disconnected, client.status)
        assertNull(client.activeSessionId)
    }

    @Test
    fun pair_retriesTransientNetworkDropAndDoesNotRetryHttp4xx() = runTest {
        var attempts = 0
        val client = CypienStudioRelayClient(
            httpExecutor = { _, _, _, _ ->
                attempts += 1
                if (attempts == 1) {
                    throw java.io.IOException("Socket closed after background resume")
                }
                200 to """{"sessionId":"sess_retry_ok","workspaceId":63,"agentToken":"tok_retry","expiresInSeconds":1800}"""
            },
            enableSseStream = false
        )

        val sid = client.pair(
            rawUrl = "cypien://cypien-studio?code=code_retry&ws=63",
            gatewayBaseUrl = "https://dev-gateway.cypien.ai"
        )
        assertEquals("sess_retry_ok", sid)
        assertEquals(2, attempts)

        // HTTP 400 must NEVER be retried
        var http400Attempts = 0
        val failingClient = CypienStudioRelayClient(
            httpExecutor = { _, _, _, _ ->
                http400Attempts += 1
                400 to """{"message":"expired"}"""
            },
            enableSseStream = false
        )
        var threw = false
        try {
            failingClient.pair(
                rawUrl = "cypien://cypien-studio?code=expired&ws=63",
                gatewayBaseUrl = "https://dev-gateway.cypien.ai"
            )
        } catch (_: Throwable) {
            threw = true
        }
        assertTrue(threw)
        assertEquals(1, http400Attempts)
    }

    @Test
    fun previewApply_inlineSlotPrefersTopMountedSlotAndFallsBackOnlyWhenZeroSlots() = runTest {
        val logs = mutableListOf<String>()
        val client = CypienStudioRelayClient(
            httpExecutor = { _, url, _, _ ->
                if (url.endsWith("/studio-relay/sessions/claim")) {
                    200 to """{"sessionId":"sess_fb_android","workspaceId":63,"agentToken":"tok_fb","expiresInSeconds":1800}"""
                } else {
                    200 to """{"ok":true}"""
                }
            },
            enableSseStream = false
        ).apply {
            onLog = { logs.add(it) }
            setCurrentScreen("EcomHome")
            registerSlot(
                CypienMobileSlotDescriptor(
                    slotTag = "cart_promo_slot",
                    screenName = "EcomHome",
                    rect = CypienStudioSlotRect(0.0, 420.0, 390.0, 120.0)
                )
            )
            registerSlot(
                CypienMobileSlotDescriptor(
                    slotTag = "hero_banner",
                    screenName = "EcomHome",
                    rect = CypienStudioSlotRect(0.0, 110.0, 390.0, 140.0)
                )
            )
        }

        val sessionId = client.pair(
            rawUrl = "cypien://cypien-studio?code=fb_code&ws=63",
            gatewayBaseUrl = "https://dev-gateway.cypien.ai"
        )

        // 1. Unmounted slotTag while EcomHome has mounted slots -> routes inline to top-most mounted slot (hero_banner) & clears overlay
        val routedToTop = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-unmounted",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "loyalty_banner_1")
                            .put("slotTag", "loyalty_hero_banner")
                            .put("presentation", "inline_slot")
                            .put("html", "<div>2x Puan</div>")
                    )
                ),
                sig = "sig_1"
            )
        )
        assertTrue(routedToTop)
        assertEquals("loyalty_banner_1", client.inlinePreviewsBySlot["hero_banner"]?.id)
        assertNull(client.overlayPreview)

        // 2. Banner routes to overlayPreview
        val bannerHandled = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-banner",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "top_banner_1")
                            .put("presentation", "banner")
                            .put("html", "<div>Ücretsiz Kargo</div>")
                    )
                ),
                sig = "sig_2"
            )
        )
        assertTrue(bannerHandled)
        assertEquals("top_banner_1", client.overlayPreview?.id)
        assertEquals(CypienStudioPreviewPresentation.BANNER, client.overlayPreview?.presentation)

        // 3. Exact mounted slotTag -> renders inline in that slot AND clears previous overlay
        val mountedHandled = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-mounted",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "cart_promo_1")
                            .put("slotTag", "cart_promo_slot")
                            .put("presentation", "inline_slot")
                            .put("html", "<div>Sepet Kampanyası</div>")
                    )
                ),
                sig = "sig_3"
            )
        )
        assertTrue(mountedHandled)
        assertEquals("cart_promo_1", client.inlinePreviewsBySlot["cart_promo_slot"]?.id)
        assertNull(client.overlayPreview)

        // 4. Dismiss inline preview removes only that slot
        client.dismissInlinePreview("cart_promo_slot")
        assertNull(client.inlinePreviewsBySlot["cart_promo_slot"])

        // 5. Zero mounted slots -> falls back to overlayPreview
        client.unregisterSlot("hero_banner")
        client.unregisterSlot("cart_promo_slot")
        client.setCurrentScreen("Config")
        val zeroSlotsHandled = client.handleInboundEnvelope(
            CypienClspEnvelope(
                v = 2,
                id = "req-zero-slots",
                sessionId = sessionId,
                from = "dashboard",
                method = "preview.apply",
                params = JSONObject().put(
                    "items",
                    JSONArray().put(
                        JSONObject()
                            .put("key", "fallback_overlay_1")
                            .put("slotTag", "hero_banner")
                            .put("presentation", "inline_slot")
                            .put("html", "<div>Fallback</div>")
                    )
                ),
                sig = "sig_4"
            )
        )
        assertTrue(zeroSlotsHandled)
        assertEquals("fallback_overlay_1", client.overlayPreview?.id)
        assertTrue(logs.any { it.contains("preview.apply alındı") })
    }

    @Test
    fun wrapHtmlForMobile_injectsViewportMetaWhenMissing() {
        val snippetWrapped = CypienStudioRelayClient.wrapHtmlForMobile("<div>Merhaba</div>")
        assertTrue(snippetWrapped.contains("""name="viewport""""))
        assertTrue(snippetWrapped.contains("<div>Merhaba</div>"))

        val docWithoutViewport = "<!doctype html><html><head><title>Promo</title></head><body><h1>Hi</h1></body></html>"
        val docWrapped = CypienStudioRelayClient.wrapHtmlForMobile(docWithoutViewport)
        assertTrue(docWrapped.contains("""name="viewport""""))

        val docWithViewport = """<!doctype html><html><head><meta name="viewport" content="width=device-width"></head><body><h1>Ok</h1></body></html>"""
        assertEquals(docWithViewport, CypienStudioRelayClient.wrapHtmlForMobile(docWithViewport))
    }
}
