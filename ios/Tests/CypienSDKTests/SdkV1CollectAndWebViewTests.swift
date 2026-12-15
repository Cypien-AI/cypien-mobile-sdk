import XCTest
@testable import CypienSDK

final class SdkV1CollectAndWebViewTests: XCTestCase {

    func testProductionTrackURLTargetsSdkV1Collect() {
        XCTAssertEqual(
            CypienEnvironment.production.trackURL.absoluteString,
            "https://gateway.cypien.ai/sdk/v1/collect"
        )
    }

    func testEmitterPreservesMobileContextFieldsInSdkV1Envelope() throws {
        let storage = StorageProvider(namespace: "sdk-v1-envelope-\(UUID().uuidString)")
        let config = CypienConfig(
            workspaceId: 66,
            apiKey: "cyp_sdk_test_key"
        )
        let emitter = Emitter(config: config, storage: storage)

        let rawEvent: [String: Any] = [
            "event_id": "evt-001",
            "event_name": "cypien_screen_view",
            "occurred_at": "2026-12-15T12:00:00Z",
            "timestamp_micros": "1797336000000000",
            "session_id": "sess-001",
            "session_number": 3,
            "engagement_time_msec": 4200,
            "anonymous_id": "anon-001",
            "user_id": "user-99",
            "platform": "ios",
            "app_version": "2.1.0",
            "app_build": "42",
            "os_version": "18.1",
            "device_model": "iPhone16,1",
            "sdk_version": "2.0.0",
            "screen_name": "ProductDetail",
            "screen_class": "ProductDetailView",
            "properties": ["page_location": "/products/SKU-123"],
            "user_properties": ["tier": "gold"],
        ]

        let request = try XCTUnwrap(emitter.buildRequest(events: [rawEvent]))
        XCTAssertEqual(request.url?.path, "/sdk/v1/collect")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Cypien-Api-Key"), "cyp_sdk_test_key")

        let bodyData = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bodyData) as? [String: Any])

        XCTAssertEqual(body["workspaceId"] as? Int, 66)
        XCTAssertEqual(body["platform"] as? String, "ios")
        XCTAssertEqual(body["clientId"] as? String, "anon-001")
        XCTAssertEqual(body["userId"] as? String, "user-99")
        XCTAssertEqual(body["appVersion"] as? String, "2.1.0")
        XCTAssertEqual(body["osVersion"] as? String, "18.1")
        XCTAssertEqual(body["deviceModel"] as? String, "iPhone16,1")
        XCTAssertEqual(body["sdkVersion"] as? String, "2.0.0")

        let sessionContext = try XCTUnwrap(body["sessionContext"] as? [String: Any])
        XCTAssertEqual(sessionContext["session_id"] as? String, "sess-001")
        XCTAssertEqual(sessionContext["session_number"] as? Int, 3)
        XCTAssertEqual(sessionContext["os_version"] as? String, "18.1")
        XCTAssertEqual(sessionContext["device_model"] as? String, "iPhone16,1")

        let events = try XCTUnwrap(body["events"] as? [[String: Any]])
        XCTAssertEqual(events.count, 1)
        let ev = events[0]
        XCTAssertEqual(ev["eventId"] as? String, "evt-001")
        XCTAssertEqual(ev["name"] as? String, "cypien_screen_view")
        XCTAssertEqual(ev["timestampMicros"] as? String, "1797336000000000")

        let params = try XCTUnwrap(ev["params"] as? [String: Any])
        XCTAssertEqual(params["screen_name"] as? String, "ProductDetail")
        XCTAssertEqual(params["screen_class"] as? String, "ProductDetailView")
        XCTAssertEqual(params["engagement_time_msec"] as? Int, 4200)
        XCTAssertEqual(params["session_number"] as? Int, 3)
        XCTAssertEqual(params["os_version"] as? String, "18.1")
        XCTAssertEqual(params["device_model"] as? String, "iPhone16,1")
        XCTAssertEqual(params["page_location"] as? String, "/products/SKU-123")

        let userProps = try XCTUnwrap(ev["userProperties"] as? [String: Any])
        XCTAssertEqual(userProps["tier"] as? String, "gold")
    }

    func testWebViewBridgePayloadAndScript() {
        let payload = CypienWebViewBridge.bridgePayload()
        XCTAssertEqual(payload["protocol"] as? Int, 1)
        XCTAssertEqual(payload["platform"] as? String, "webview_ios")
        XCTAssertEqual(payload["sdkVersion"] as? String, "2.0.0")

        let script = CypienWebViewBridge.buildInjectedScript()
        XCTAssertTrue(script.contains("window.__cypienNativeBridge"))
        XCTAssertTrue(script.contains("webview_ios"))
    }
}
