import XCTest
@testable import CypienSDK

final class RecommendationManagerTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "io.cypien.sdk.tests.reco.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    func testFetchRecommendationsAndTrackEvents() async {
        var capturedURL: URL?
        var capturedApiKey: String?
        var emittedEvents: [(String, [String: Any])] = []

        let responseJSON = """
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
        """.data(using: .utf8)!

        let manager = RecommendationManager(
            workspaceId: "66",
            apiKey: "cyp_sdk_reco_key",
            baseURL: URL(string: "https://gateway.cypien.ai/sdk/v1/collect")!,
            visitorIdProvider: { "anon-1" },
            eventEmitter: { name, params in emittedEvents.append((name, params)) },
            defaults: defaults,
            dataLoader: { url, apiKey in
                capturedURL = url
                capturedApiKey = apiKey
                return responseJSON
            }
        )

        let result = await manager.fetch(slotKey: "pdp_reco_1", sku: "SKU-999", limit: 4)

        XCTAssertEqual(capturedURL?.path, "/sdk/v1/recommendations/pdp_reco_1")
        XCTAssertTrue(capturedURL?.query?.contains("sku=SKU-999") == true)
        XCTAssertTrue(capturedURL?.query?.contains("limit=4") == true)
        XCTAssertEqual(capturedApiKey, "cyp_sdk_reco_key")
        XCTAssertEqual(result.strategy, "SIMILAR_PRODUCTS")
        XCTAssertEqual(result.listingUid, "lst-100")
        XCTAssertEqual(result.cards.count, 2)
        XCTAssertEqual(result.cards[0].rank, 1)
        XCTAssertEqual(result.cards[1].imageUrl, "https://cdn.example/sku-102.jpg")

        manager.trackImpression(slotKey: "pdp_reco_1", cards: result.cards, strategy: result.strategy, listingUid: result.listingUid)
        manager.trackClick(slotKey: "pdp_reco_1", card: result.cards[1], rank: 2, strategy: result.strategy, listingUid: result.listingUid)

        XCTAssertEqual(emittedEvents.count, 2)
        XCTAssertEqual(emittedEvents[0].0, "cypien_recommendation_impression")
        XCTAssertEqual(emittedEvents[0].1["cypien_slot_key"] as? String, "pdp_reco_1")
        XCTAssertEqual(emittedEvents[0].1["cypien_card_count"] as? Int, 2)

        XCTAssertEqual(emittedEvents[1].0, "cypien_recommendation_click")
        XCTAssertEqual(emittedEvents[1].1["cypien_custom_product_sku"] as? String, "SKU-102")
        XCTAssertEqual(emittedEvents[1].1["cypien_custom_product_rank"] as? Int, 2)
    }

    func testRecentlyViewedStoreCapTTLAndProductCardsHydration() async {
        var currentTime: TimeInterval = 1_700_000_000
        var requestedCardsURL: URL?

        let cardsJSON = """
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
        """.data(using: .utf8)!

        let manager = RecommendationManager(
            workspaceId: "66",
            apiKey: "key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            eventEmitter: { _, _ in },
            defaults: defaults,
            now: { currentTime },
            dataLoader: { url, _ in
                requestedCardsURL = url
                return cardsJSON
            }
        )

        // Record 55 SKUs -> capped at 50, newest first
        for i in 1...55 {
            currentTime += 1
            manager.recordViewedProduct(sku: "SKU-\(i)")
        }
        let skus = manager.getRecentlyViewedSkus()
        XCTAssertEqual(skus.count, 50)
        XCTAssertEqual(skus.first, "SKU-55")
        XCTAssertEqual(skus.last, "SKU-6")

        // Hydrate top 2 via /script/products/v1/cards
        let cards = await manager.fetchRecentlyViewed(limit: 2)
        XCTAssertEqual(requestedCardsURL?.path, "/script/products/v1/cards")
        XCTAssertEqual(cards.map { $0.sku }, ["SKU-55", "SKU-54"])
        XCTAssertEqual(cards.first?.rank, 1)

        // Advance time past 30 days -> all entries expire
        currentTime += RecommendationManager.recentlyViewedTTLSeconds + 10
        XCTAssertTrue(manager.getRecentlyViewedSkus().isEmpty)
    }

    func testFetchUnwrapsGatewayDataEnvelopeAndItemId() async {
        let wrappedJSON = """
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
        """.data(using: .utf8)!

        let manager = RecommendationManager(
            workspaceId: "63",
            apiKey: "key",
            baseURL: URL(string: "https://preprod-user-watch.cypien.ai")!,
            eventEmitter: { _, _ in },
            defaults: defaults,
            dataLoader: { _, _ in wrappedJSON }
        )

        let result = await manager.fetch(slotKey: "loyalty_home_campaigns", limit: 6)
        XCTAssertEqual(result.cards.count, 1)
        XCTAssertEqual(result.cards[0].id, "132959")
        XCTAssertEqual(result.cards[0].sku, "8968783-TURKUAZ-XS")
        XCTAssertEqual(result.cards[0].name, "Kısa Sporcu Atleti - 500")
        XCTAssertEqual(result.cards[0].price, 750)
        XCTAssertEqual(result.listingUid, "rec_63_loyalty_home_campaigns_abc")
    }
}
