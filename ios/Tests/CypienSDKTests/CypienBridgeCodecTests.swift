import XCTest
@testable import CypienSDK

final class CypienBridgeCodecTests: XCTestCase {
    func testConfigAndItemsDecodeAtBridgeSeam() throws {
        let config = try XCTUnwrap(CypienBridgeCodec.config(from: [
            "workspaceId": "42",
            "apiKey": "key",
            "endpointURL": "https://example.test/events",
            "emitInterval": 9,
            "workspaceSettings": [
                "networkPattern": "/checkout",
                "pageSettings": [
                    "excludePaths": ["admin"],
                    "pages": [["path": "product", "matchType": "startsWith", "type": "detail"]]
                ],
                "conversionSettings": [
                    "conversionEvents": [["event": "add_to_wishlist", "path": "thanks", "matchType": "exact"]],
                    "forms": [["type": "screen_view", "formId": "lead", "trackFieldDetails": true]]
                ]
            ]
        ]))

        XCTAssertEqual(config.workspaceId, "42")
        XCTAssertEqual(config.emitInterval, 9)
        XCTAssertEqual(config.workspaceSettings?.pageSettings.excludePaths, ["admin"])
        XCTAssertEqual(config.workspaceSettings?.pageSettings.pages.first?.matchType, .startsWith)
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.screens.first?.type, .add_to_wishlist)
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.forms.first?.formId, "lead")
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.forms.first?.type, .screen_view)
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.networkPatterns.first?.urlPattern, "/checkout")
        XCTAssertEqual(CypienEventType(rawValue: "element_tap"), .element_tap)

        let defaulted = try XCTUnwrap(CypienBridgeCodec.config(from: ["workspaceId": "42"]))
        XCTAssertEqual(defaulted.apiKey, "")
        XCTAssertEqual(defaulted.endpointURL.host, "client-watch.cypien.ai")
        XCTAssertNil(CypienBridgeCodec.config(from: ["workspaceId": "42", "endpointURL": "relative"]))

        let items = CypienBridgeCodec.items(from: [[
            "itemId": "sku", "itemName": "Shoe", "price": 12, "quantity": 2
        ]])
        XCTAssertEqual(items.first?.itemId, "sku")
        XCTAssertEqual(items.first?.price, 12)
        XCTAssertEqual(items.first?.quantity, 2)
        XCTAssertNil(CypienBridgeCodec.config(from: [:]))
    }
}
