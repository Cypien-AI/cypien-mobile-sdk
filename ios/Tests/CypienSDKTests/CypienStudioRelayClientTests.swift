import XCTest
@testable import CypienSDK

@MainActor
final class CypienStudioRelayClientTests: XCTestCase {

    // MARK: - Deep Link Parsing

    func testParseDeepLinkValidCustomScheme() {
        let url = URL(string: "cypien://cypien-studio?code=abc123_XYZ-9&ws=63")!
        let parsed = CypienStudioRelayClient.parseDeepLink(url)
        XCTAssertEqual(parsed, CypienStudioPairingLink(pairingCode: "abc123_XYZ-9", workspaceId: 63))
    }

    func testParseDeepLinkValidPathFallback() {
        let url = URL(string: "https://app.example.com/cypien-studio?code=pair_token&ws=101")!
        let parsed = CypienStudioRelayClient.parseDeepLink(url)
        XCTAssertEqual(parsed, CypienStudioPairingLink(pairingCode: "pair_token", workspaceId: 101))
    }

    func testParseDeepLinkRejectsNonStudioUrlsAndInvalidParams() {
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://product/123")!))
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://cypien-studio?ws=63")!))
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://cypien-studio?code=abc&ws=0")!))
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://cypien-studio?code=abc&ws=-5")!))
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://cypien-studio?code=abc&ws=notanumber")!))
        let tooLongCode = String(repeating: "a", count: 257)
        XCTAssertNil(CypienStudioRelayClient.parseDeepLink(URL(string: "cypien://cypien-studio?code=\(tooLongCode)&ws=63")!))
    }

    // MARK: - On-Device PII Sanitization

    func testSanitizeSlotsDropsSensitiveAndRedactsSensitiveAccessibilityId() {
        let slots = [
            CypienMobileSlotDescriptor(
                slotTag: "hero_banner",
                screenName: "Home",
                accessibilityId: "home_hero_container",
                rect: CypienStudioSlotRect(x: 10.4, y: 20.6, width: 375.2, height: 140.8),
                sensitive: false
            ),
            CypienMobileSlotDescriptor(
                slotTag: "checkout_card_input",
                screenName: "Checkout",
                accessibilityId: "card_field",
                rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
                sensitive: false
            ),
            CypienMobileSlotDescriptor(
                slotTag: "user_password_box",
                screenName: "Login",
                rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
                sensitive: false
            ),
            CypienMobileSlotDescriptor(
                slotTag: "custom_flagged_slot",
                screenName: "Profile",
                rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
                sensitive: true
            ),
            CypienMobileSlotDescriptor(
                slotTag: "cart_promo_slot",
                screenName: "Cart",
                accessibilityId: "otp_hidden_hint",
                rect: CypienStudioSlotRect(x: 12.1, y: 300.9, width: 350.0, height: 88.0),
                sensitive: false
            ),
        ]

        let sanitized = CypienStudioRelayClient.sanitizeSlots(slots)
        XCTAssertEqual(sanitized.count, 2)

        XCTAssertEqual(sanitized[0].slotTag, "hero_banner")
        XCTAssertEqual(sanitized[0].accessibilityId, "home_hero_container")
        XCTAssertEqual(sanitized[0].rect, CypienStudioSlotRect(x: 10, y: 21, width: 375, height: 141))

        XCTAssertEqual(sanitized[1].slotTag, "cart_promo_slot")
        XCTAssertNil(sanitized[1].accessibilityId)
        XCTAssertEqual(sanitized[1].rect, CypienStudioSlotRect(x: 12, y: 301, width: 350, height: 88))
    }

    // MARK: - Pairing & CLSP v2 Envelope Handling

    func testPairAndHandleStageDiscoverPreviewApplyClearAndSessionClosed() async throws {
        var recordedRequests: [(path: String, auth: String?, body: [String: Any])] = []

        let client = CypienStudioRelayClient(
            requestExecutor: { request in
                let path = request.url?.path ?? ""
                let auth = request.value(forHTTPHeaderField: "Authorization")
                let bodyObj: [String: Any]
                if let body = request.httpBody,
                   let parsed = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    bodyObj = parsed
                } else {
                    bodyObj = [:]
                }
                await MainActor.run {
                    recordedRequests.append((path: path, auth: auth, body: bodyObj))
                }

                let responseUrl = request.url ?? URL(string: "https://dev-gateway.cypien.ai")!
                let http = HTTPURLResponse(url: responseUrl, statusCode: 200, httpVersion: nil, headerFields: nil)!

                if path.hasSuffix("/studio-relay/sessions/claim") {
                    let claimPayload = """
                    {"sessionId":"sess_0123456789abcdef0123456789abcdef","workspaceId":63,"agentToken":"tok_secret_123","expiresInSeconds":1800}
                    """.data(using: .utf8)!
                    return (claimPayload, http)
                }

                return ("{\"ok\":true}".data(using: .utf8)!, http)
            },
            enableSSEStream: false
        )

        client.setCurrentScreen("Home")
        client.screenshotProvider = {
            (dataUrl: "data:image/jpeg;base64,iOSLiveMirrorMock", width: 390, height: 844)
        }
        client.registerSlot(CypienMobileSlotDescriptor(
            slotTag: "hero_banner",
            screenName: "Home",
            rect: CypienStudioSlotRect(x: 0, y: 100, width: 390, height: 140)
        ))
        client.registerSlot(CypienMobileSlotDescriptor(
            slotTag: "cvv_input",
            screenName: "Checkout",
            rect: CypienStudioSlotRect(x: 0, y: 200, width: 100, height: 40)
        ))

        let sessionId = try await client.pair(
            from: URL(string: "cypien://cypien-studio?code=pair_code_1&ws=63")!,
            gatewayBaseUrl: URL(string: "https://dev-gateway.cypien.ai")!,
            bundleId: "io.cypien.testapp"
        )

        XCTAssertEqual(sessionId, "sess_0123456789abcdef0123456789abcdef")
        XCTAssertEqual(client.status, .connected(sessionId: sessionId))
        XCTAssertEqual(recordedRequests.count, 1)
        XCTAssertEqual(recordedRequests[0].path, "/studio-relay/sessions/claim")
        XCTAssertEqual(recordedRequests[0].body["pairingCode"] as? String, "pair_code_1")
        XCTAssertEqual(recordedRequests[0].body["workspaceId"] as? Int, 63)
        XCTAssertEqual(recordedRequests[0].body["bundleId"] as? String, "io.cypien.testapp")

        // 1. stage.discover -> posts sanitized stage.discovered
        let discoverHandled = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-discover-1",
            sessionId: sessionId,
            from: "dashboard",
            method: "stage.discover"
        ))
        XCTAssertTrue(discoverHandled)
        XCTAssertEqual(recordedRequests.count, 2)
        XCTAssertEqual(recordedRequests[1].path, "/studio-relay/sessions/\(sessionId)/agent-messages")
        XCTAssertEqual(recordedRequests[1].auth, "Bearer tok_secret_123")
        XCTAssertEqual(recordedRequests[1].body["method"] as? String, "stage.discovered")
        XCTAssertEqual(recordedRequests[1].body["id"] as? String, "req-discover-1")
        let discoveredParams = recordedRequests[1].body["params"] as? [String: Any]
        let discoveredItems = discoveredParams?["items"] as? [[String: Any]]
        XCTAssertEqual(discoveredItems?.count, 1)
        XCTAssertEqual(discoveredItems?.first?["kind"] as? String, "mobile-slot")
        XCTAssertEqual(discoveredItems?.first?["id"] as? String, "hero_banner")
        XCTAssertEqual(discoveredParams?["screenshotDataUrl"] as? String, "data:image/jpeg;base64,iOSLiveMirrorMock")
        let discoveredViewport = discoveredParams?["viewport"] as? [String: Any]
        XCTAssertEqual(discoveredViewport?["width"] as? Int, 390)
        XCTAssertEqual(discoveredViewport?["height"] as? Int, 844)

        // 2. preview.apply WITHOUT sig -> REJECTED (Zero-Trust)
        let unsignedApply = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-apply-unsigned",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    ["key": "p1", "slotTag": "hero_banner", "html": "<div>Injected</div>"]
                ]
            ],
            sig: nil
        ))
        XCTAssertFalse(unsignedApply)
        XCTAssertTrue(client.activePreviews.isEmpty)
        XCTAssertEqual(recordedRequests.count, 2)

        // 3. preview.apply WITH sig -> APPLIED (inline + popup) and replies preview.applied
        let signedApply = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-apply-signed",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "inline_1",
                        "slotTag": "hero_banner",
                        "presentation": "inline_slot",
                        "html": "<div style='color:blue'>Live Hero</div>"
                    ],
                    [
                        "key": "popup_1",
                        "kind": "popup",
                        "title": "Flash Sale",
                        "html": "<div>20% Off</div>"
                    ]
                ]
            ],
            sig: "hmac_valid_sig_abc"
        ))
        XCTAssertTrue(signedApply)
        XCTAssertEqual(client.activePreviews.count, 2)
        XCTAssertEqual(client.inlinePreviewsBySlot["hero_banner"]?.html, "<div style='color:blue'>Live Hero</div>")
        XCTAssertEqual(client.overlayPreview?.id, "popup_1")
        XCTAssertEqual(client.overlayPreview?.presentation, .popup)
        XCTAssertEqual(recordedRequests.count, 3)
        XCTAssertEqual(recordedRequests[2].body["method"] as? String, "preview.applied")
        XCTAssertEqual(recordedRequests[2].body["id"] as? String, "req-apply-signed")

        // 4. preview.clear WITHOUT sig -> REJECTED
        let unsignedClear = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-clear-unsigned",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.clear",
            sig: ""
        ))
        XCTAssertFalse(unsignedClear)
        XCTAssertEqual(client.activePreviews.count, 2)

        // 5. preview.clear WITH sig -> CLEARS previews
        let signedClear = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-clear-signed",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.clear",
            sig: "hmac_valid_sig_clear"
        ))
        XCTAssertTrue(signedClear)
        XCTAssertTrue(client.activePreviews.isEmpty)
        XCTAssertTrue(client.inlinePreviewsBySlot.isEmpty)
        XCTAssertNil(client.overlayPreview)

        // 6. session.closed -> disconnects cleanly
        let closedHandled = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-close",
            sessionId: sessionId,
            from: "dashboard",
            method: "session.closed"
        ))
        XCTAssertTrue(closedHandled)
        XCTAssertEqual(client.status, .disconnected)
        XCTAssertNil(client.activeSessionId)
    }

    func testPreviewApplyInlineSlotPrefersTopMountedSlotAndFallsBackOnlyWhenZeroSlots() async throws {
        var logs: [String] = []
        let client = CypienStudioRelayClient(
            requestExecutor: { request in
                let responseUrl = request.url ?? URL(string: "https://dev-gateway.cypien.ai")!
                let http = HTTPURLResponse(url: responseUrl, statusCode: 200, httpVersion: nil, headerFields: nil)!
                if request.url?.path.hasSuffix("/studio-relay/sessions/claim") == true {
                    let claimPayload = """
                    {"sessionId":"sess_fallback_test","workspaceId":63,"agentToken":"tok_fb","expiresInSeconds":1800}
                    """.data(using: .utf8)!
                    return (claimPayload, http)
                }
                return ("{\"ok\":true}".data(using: .utf8)!, http)
            },
            enableSSEStream: false
        )
        client.onLog = { logs.append($0) }
        client.setCurrentScreen("EcomHome")
        client.registerSlot(CypienMobileSlotDescriptor(
            slotTag: "cart_promo_slot",
            screenName: "EcomHome",
            rect: CypienStudioSlotRect(x: 0, y: 420, width: 390, height: 120)
        ))
        client.registerSlot(CypienMobileSlotDescriptor(
            slotTag: "hero_banner",
            screenName: "EcomHome",
            rect: CypienStudioSlotRect(x: 0, y: 110, width: 390, height: 140)
        ))

        let sessionId = try await client.pair(
            from: URL(string: "cypien://cypien-studio?code=pair_fb&ws=63")!,
            gatewayBaseUrl: URL(string: "https://dev-gateway.cypien.ai")!
        )

        // 1. Apply inline_slot targeting an unmounted slot while EcomHome has mounted slots
        //    -> routes inline into top-most mounted slot (hero_banner, smallest rect.y) and clears overlayPreview
        let routedToTopSlot = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-unmounted-fallback-inline",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "banner_other_screen",
                        "slotTag": "loyalty_hero_banner",
                        "presentation": "inline_slot",
                        "html": "<div>Gold Kampanya</div>"
                    ]
                ]
            ],
            sig: "hmac_sig_1"
        ))
        XCTAssertTrue(routedToTopSlot)
        XCTAssertEqual(client.inlinePreviewsBySlot["hero_banner"]?.id, "banner_other_screen")
        XCTAssertNil(client.overlayPreview)

        // 2. Apply inline_slot with nil slotTag -> routes inline into top-most mounted slot (hero_banner)
        let nilTagRouted = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-nil-slot-tag",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "love_envelope_inline",
                        "presentation": "inline_slot",
                        "html": "<div>Aşk Zarfını Seç</div>"
                    ]
                ]
            ],
            sig: "hmac_sig_2"
        ))
        XCTAssertTrue(nilTagRouted)
        XCTAssertEqual(client.inlinePreviewsBySlot["hero_banner"]?.id, "love_envelope_inline")
        XCTAssertNil(client.overlayPreview)

        // 3. Banner & Toast presentations route to overlayPreview (floating native overlays)
        let bannerHandled = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-banner",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "top_banner_1",
                        "presentation": "banner",
                        "html": "<div>Ücretsiz Kargo</div>"
                    ]
                ]
            ],
            sig: "hmac_sig_3"
        ))
        XCTAssertTrue(bannerHandled)
        XCTAssertEqual(client.overlayPreview?.id, "top_banner_1")
        XCTAssertEqual(client.overlayPreview?.presentation, .banner)

        // 4. Exact mounted slotTag -> renders in that exact slot and clears previous overlayPreview
        let exactSlotHandled = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-exact-slot",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "cart_promo_item",
                        "slotTag": "cart_promo_slot",
                        "presentation": "inline_slot",
                        "html": "<div>Sepet Kampanyası</div>"
                    ]
                ]
            ],
            sig: "hmac_sig_4"
        ))
        XCTAssertTrue(exactSlotHandled)
        XCTAssertEqual(client.inlinePreviewsBySlot["cart_promo_slot"]?.id, "cart_promo_item")
        XCTAssertNil(client.overlayPreview)

        // 5. Dismiss inline preview removes only that slot
        client.dismissInlinePreview(for: "cart_promo_slot")
        XCTAssertNil(client.inlinePreviewsBySlot["cart_promo_slot"])

        // 6. Zero mounted slots (e.g. Config/Events screen) -> falls back to overlayPreview
        client.unregisterSlot("hero_banner")
        client.unregisterSlot("cart_promo_slot")
        client.setCurrentScreen("Config")
        let zeroSlotsHandled = await client.handleInboundEnvelope(CypienClspEnvelope(
            v: 2,
            id: "req-zero-slots",
            sessionId: sessionId,
            from: "dashboard",
            method: "preview.apply",
            params: [
                "items": [
                    [
                        "key": "fallback_overlay_inline",
                        "slotTag": "hero_banner",
                        "presentation": "inline_slot",
                        "html": "<div>Fallback</div>"
                    ]
                ]
            ],
            sig: "hmac_sig_5"
        ))
        XCTAssertTrue(zeroSlotsHandled)
        XCTAssertEqual(client.overlayPreview?.id, "fallback_overlay_inline")

        // 7. onLog captured protocol activity
        XCTAssertTrue(logs.contains(where: { $0.contains("preview.apply alındı") }))
    }

    func testWrapHtmlForMobileInjectsViewportMetaWhenMissing() {
        let snippetWrapped = CypienStudioHtmlWebView.wrapHtmlForMobile("<div>Merhaba</div>")
        XCTAssertTrue(snippetWrapped.contains("name=\"viewport\""))
        XCTAssertTrue(snippetWrapped.contains("<div>Merhaba</div>"))

        let docWithoutViewport = "<!doctype html><html><head><title>Promo</title></head><body><h1>Hi</h1></body></html>"
        let docWrapped = CypienStudioHtmlWebView.wrapHtmlForMobile(docWithoutViewport)
        XCTAssertTrue(docWrapped.contains("name=\"viewport\""))

        let docWithViewport = "<!doctype html><html><head><meta name=\"viewport\" content=\"width=device-width\"></head><body><h1>Ok</h1></body></html>"
        XCTAssertEqual(CypienStudioHtmlWebView.wrapHtmlForMobile(docWithViewport), docWithViewport)
    }
}
