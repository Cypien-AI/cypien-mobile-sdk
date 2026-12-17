import XCTest
@testable import CypienSDK

final class GenUiInAppAndStudioTests: XCTestCase {

    private var testSuiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        testSuiteName = "io.cypien.sdk.test.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: testSuiteName)
    }

    override func tearDown() {
        if let name = testSuiteName {
            UserDefaults.standard.removePersistentDomain(forName: name)
        }
        testDefaults = nil
        testSuiteName = nil
        super.tearDown()
    }

    // MARK: - CypienInAppModels

    func testPresentationDecodingSnakeAndCamelCase() throws {
        let json = """
        ["popup", "bottomSheet", "bottom_sheet", "banner", "toast", "inlineSlot", "inline_slot"]
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([CypienInAppPresentation].self, from: json)
        XCTAssertEqual(decoded, [
            .popup, .bottomSheet, .bottomSheet, .banner, .toast, .inlineSlot, .inlineSlot
        ])
    }

    func testManifestDecodingCamelAndSnakeCase() throws {
        let json = """
        {
          "messages": [
            {
              "layerUid": "layer_1",
              "name": "Welcome Popup",
              "presentation": "popup",
              "html": "<div>Hello</div>",
              "screenPattern": "Home*",
              "maxShowCount": 2,
              "cooldownHours": 12.5
            },
            {
              "layer_uid": "layer_2",
              "title": "Inline Banner",
              "presentation_mode": "inline_slot",
              "html": "<div>Slot</div>",
              "slot_key": "home_hero",
              "max_show_count": 5,
              "cooldown_hours": 1
            }
          ]
        }
        """.data(using: .utf8)!

        let manifest = try JSONDecoder().decode(CypienInAppManifest.self, from: json)
        XCTAssertEqual(manifest.messages.count, 2)

        let first = manifest.messages[0]
        XCTAssertEqual(first.layerUid, "layer_1")
        XCTAssertEqual(first.name, "Welcome Popup")
        XCTAssertEqual(first.presentation, .popup)
        XCTAssertEqual(first.screenPattern, "Home*")
        XCTAssertEqual(first.maxShowCount, 2)
        XCTAssertEqual(first.cooldownHours, 12.5)
        XCTAssertTrue(first.matchesScreen("HomeScreen"))
        XCTAssertFalse(first.matchesScreen("Checkout"))

        let second = manifest.messages[1]
        XCTAssertEqual(second.layerUid, "layer_2")
        XCTAssertEqual(second.name, "Inline Banner")
        XCTAssertEqual(second.presentation, .inlineSlot)
        XCTAssertEqual(second.slotKey, "home_hero")
        XCTAssertEqual(second.maxShowCount, 5)
        XCTAssertEqual(second.cooldownHours, 1.0)
        XCTAssertTrue(second.matchesScreen("AnyScreen"))
    }

    // MARK: - Frequency Cap Store

    func testFrequencyCapMaxShowCountAndCooldown() {
        var currentTime: TimeInterval = 1_700_000_000
        let store = CypienInAppFrequencyStore(defaults: testDefaults, now: { currentTime })

        let message = CypienInAppMessage(
            layerUid: "promo_1",
            name: "Promo",
            presentation: .popup,
            html: "<div>Promo</div>",
            maxShowCount: 2,
            cooldownHours: 4.0
        )

        XCTAssertTrue(store.canShow(message))
        store.recordImpression(layerUid: message.layerUid)
        XCTAssertEqual(store.showCount(for: "promo_1"), 1)

        // Within 4h cooldown -> blocked
        currentTime += 3600 * 2
        XCTAssertFalse(store.canShow(message))

        // After 4h cooldown -> allowed (2nd impression)
        currentTime += 3600 * 2.1
        XCTAssertTrue(store.canShow(message))
        store.recordImpression(layerUid: message.layerUid)
        XCTAssertEqual(store.showCount(for: "promo_1"), 2)

        // Reached maxShowCount (2) even after cooldown -> blocked
        currentTime += 3600 * 24
        XCTAssertFalse(store.canShow(message))

        // Reset clears caps
        store.reset()
        XCTAssertEqual(store.showCount(for: "promo_1"), 0)
        XCTAssertTrue(store.canShow(message))
    }

    // MARK: - JS Bridge Message Parsing

    func testGenUiBridgeEventParsing() {
        XCTAssertEqual(CypienGenUiBridgeEvent.parse(["command": "close"]), .close)
        XCTAssertEqual(
            CypienGenUiBridgeEvent.parse(["command": "action", "type": "deep_link", "value": "myapp://promo/42"]),
            .action(type: "deep_link", value: "myapp://promo/42")
        )
        XCTAssertEqual(
            CypienGenUiBridgeEvent.parse(["command": "resize", "height": 260]),
            .resize(height: 260)
        )
        XCTAssertEqual(
            CypienGenUiBridgeEvent.parse("{\"command\":\"action\",\"type\":\"coupon\",\"value\":\"SAVE20\"}"),
            .action(type: "coupon", value: "SAVE20")
        )
        XCTAssertNil(CypienGenUiBridgeEvent.parse(["command": "resize", "height": -10]))
        XCTAssertNil(CypienGenUiBridgeEvent.parse(["command": "unknown"]))
    }

    // MARK: - Presenter Manifest Fetch & Bridge Telemetry

    func testPresenterManifestFetchAndBridgeTelemetry() async {
        var capturedRequest: URLRequest?
        var trackedEvents: [(String, [String: Any])] = []
        var openedURLs: [URL] = []

        let manifestJSON = """
        {
          "messages": [
            {
              "layerUid": "inapp_99",
              "name": "Flash Offer",
              "presentation": "banner",
              "html": "<div>Offer</div>",
              "slotKey": "top_slot"
            }
          ]
        }
        """.data(using: .utf8)!

        let presenter = CypienInAppPresenter(
            workspaceId: "63",
            apiKey: "cyp_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai/sdk/v1/collect")!,
            eventEmitter: { event, params in
                trackedEvents.append((event, params))
            },
            frequencyStore: CypienInAppFrequencyStore(defaults: testDefaults),
            urlOpener: { url in
                openedURLs.append(url)
            },
            dataLoader: { request in
                capturedRequest = request
                return (manifestJSON, 200)
            }
        )

        let messages = await presenter.refreshManifest()
        XCTAssertEqual(messages.count, 1)
        XCTAssertEqual(capturedRequest?.url?.path, "/sdk/v1/in-app/manifest")
        XCTAssertEqual(capturedRequest?.value(forHTTPHeaderField: "X-Cypien-Api-Key"), "cyp_test_key")
        XCTAssertEqual(presenter.message(forSlotKey: "top_slot")?.layerUid, "inapp_99")

        // Bridge action with deep_link emits click and opens URL
        presenter.handleBridgeEvent(.action(type: "deep_link", value: "cypienloyalty://campaigns/1"), for: messages[0])
        presenter.handleBridgeEvent(.close, for: messages[0])

        XCTAssertEqual(trackedEvents.count, 2)
        XCTAssertEqual(trackedEvents[0].0, "cypien_content_click")
        XCTAssertEqual(trackedEvents[0].1["action_type"] as? String, "deep_link")
        XCTAssertEqual(trackedEvents[1].0, "cypien_content_close")
        XCTAssertEqual(openedURLs.first?.absoluteString, "cypienloyalty://campaigns/1")
    }

    // MARK: - Studio Pairing Deep Link & Polling

    func testStudioPairingDeepLinkParsing() {
        XCTAssertEqual(
            CypienStudioPairing.parseSessionToken(from: URL(string: "cypien-studio?session=tok_abc123")!),
            "tok_abc123"
        )
        XCTAssertEqual(
            CypienStudioPairing.parseSessionToken(from: URL(string: "cypien-studio://pair?session=tok_xyz")!),
            "tok_xyz"
        )
        XCTAssertEqual(
            CypienStudioPairing.parseSessionToken(from: URL(string: "cypienloyalty://cypien-studio?session=tok_custom")!),
            "tok_custom"
        )
        XCTAssertEqual(
            CypienStudioPairing.parseSessionToken(from: URL(string: "https://app.cypien.ai/cypien-studio?session=tok_web")!),
            "tok_web"
        )
        XCTAssertNil(
            CypienStudioPairing.parseSessionToken(from: URL(string: "cypienloyalty://campaigns?id=1")!)
        )
        XCTAssertNil(
            CypienStudioPairing.parseSessionToken(from: URL(string: "cypien-studio://pair")!)
        )
    }

    func testStudioPollingDeduplicatesPreviewAndUnpairsOn404() async {
        var impressionCount = 0
        let presenter = CypienInAppPresenter(
            workspaceId: "63",
            apiKey: "cyp_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            eventEmitter: { event, _ in
                if event == "cypien_content_impression" {
                    impressionCount += 1
                }
            },
            frequencyStore: CypienInAppFrequencyStore(defaults: testDefaults)
        )

        var responseCode = 200
        let previewJSON = """
        {
          "status": "active",
          "activePreview": {
            "previewId": "prev_1",
            "presentation": "bottom_sheet",
            "html": "<div>Live Preview</div>",
            "name": "Live Sheet"
          }
        }
        """.data(using: .utf8)!

        let studio = CypienStudioPairing(
            workspaceId: "63",
            apiKey: "cyp_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            presenter: presenter,
            requestExecutor: { _ in (previewJSON, responseCode) }
        )

        // Poll twice with same previewId -> should present only once
        await studio.pollOnce(token: "tok_1")
        await studio.pollOnce(token: "tok_1")
        XCTAssertEqual(studio.lastPreviewId, "prev_1")
        XCTAssertEqual(impressionCount, 1)

        // 404 unpairs
        responseCode = 404
        await studio.pollOnce(token: "tok_1")
        XCTAssertFalse(studio.isPaired)
        XCTAssertNil(studio.sessionToken)
    }

    func testStudioInlineSlotPreviewDecodesTargetingSlotKeyAndRoutesInline() async throws {
        let previewJSON = """
        {
          "status": "active",
          "activePreview": {
            "previewId": "prev_inline_1",
            "presentation": "inline_slot",
            "html": "<div>Inline Hero</div>",
            "name": "Hero Inline",
            "targeting": {
              "slotKey": "loyalty_home_hero"
            }
          }
        }
        """.data(using: .utf8)!

        let decoded = try JSONDecoder().decode(CypienStudioSessionResponse.self, from: previewJSON)
        XCTAssertEqual(decoded.activePreview?.presentation, .inlineSlot)
        XCTAssertEqual(decoded.activePreview?.slotKey, "loyalty_home_hero")

        let presenter = CypienInAppPresenter(
            workspaceId: "63",
            apiKey: "cyp_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            eventEmitter: { _, _ in },
            frequencyStore: CypienInAppFrequencyStore(defaults: testDefaults)
        )

        presenter.registerInlineSlot("loyalty_home_hero")
        XCTAssertTrue(presenter.hasMountedInlineSlot(for: "loyalty_home_hero"))
        XCTAssertFalse(presenter.hasMountedInlineSlot(for: "other_slot"))

        let studio = CypienStudioPairing(
            workspaceId: "63",
            apiKey: "cyp_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            presenter: presenter,
            requestExecutor: { _ in (previewJSON, 200) }
        )

        await studio.pollOnce(token: "tok_inline")
        XCTAssertEqual(presenter.message(forSlotKey: "loyalty_home_hero")?.layerUid, "prev_inline_1")
        XCTAssertEqual(presenter.activeInlinePreviewsSnapshot()["loyalty_home_hero"]?.html, "<div>Inline Hero</div>")

        // Wildcard preview matches any slot
        presenter.presentPreview(html: "<div>Wildcard</div>", presentation: .inlineSlot, layerUid: "prev_wild")
        XCTAssertEqual(presenter.message(forSlotKey: "other_slot")?.layerUid, "prev_wild")

        // Clearing removes preview
        presenter.clearInlinePreview(forSlotKey: "loyalty_home_hero")
        XCTAssertNil(presenter.message(forSlotKey: "loyalty_home_hero"))

        presenter.unregisterInlineSlot("loyalty_home_hero")
        XCTAssertFalse(presenter.hasMountedInlineSlot(for: "loyalty_home_hero"))
    }
}
