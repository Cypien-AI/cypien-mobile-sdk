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
                "pageSettings": [
                    "excludePaths": ["admin"],
                    "pages": [["path": "product", "matchType": "startsWith", "type": "detail"]]
                ],
                "conversionSettings": [
                    "conversionEvents": [["event": "purchase", "path": "thanks", "matchType": "exact"]],
                    "forms": [["type": "form_submit", "formId": "lead", "trackFieldDetails": true]]
                ]
            ]
        ]))

        XCTAssertEqual(config.workspaceId, "42")
        XCTAssertEqual(config.emitInterval, 9)
        XCTAssertEqual(config.workspaceSettings?.pageSettings.excludePaths, ["admin"])
        XCTAssertEqual(config.workspaceSettings?.pageSettings.pages.first?.matchType, .startsWith)
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.screens.first?.type, .purchase)
        XCTAssertEqual(config.workspaceSettings?.conversionSettings.forms.first?.formId, "lead")

        let items = CypienBridgeCodec.items(from: [[
            "itemId": "sku", "itemName": "Shoe", "price": 12, "quantity": 2
        ]])
        XCTAssertEqual(items.first?.itemId, "sku")
        XCTAssertEqual(items.first?.price, 12)
        XCTAssertEqual(items.first?.quantity, 2)
        XCTAssertNil(CypienBridgeCodec.config(from: [:]))
    }
}
