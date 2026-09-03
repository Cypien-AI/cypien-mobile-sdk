import XCTest
@testable import CypienSDK

final class DurableEventQueueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_757_000_000)

    func testQueueRecoversCanonicalEventsAfterRestart() throws {
        let storage = StorageProvider(namespace: "queue-restart-\(UUID().uuidString)")
        let emitter = Emitter(config: testConfig(), storage: storage)
        var rawEvent = event(id: "evt-1")
        rawEvent["internal_only"] = true
        emitter.enqueue(rawEvent, tier: .tier3)

        let restarted = DurableEventQueue(storage: storage.defaults, now: { self.now })
        XCTAssertEqual(restarted.events.first?["event_id"] as? String, "evt-1")
        XCTAssertNil(restarted.events.first?["internal_only"])
        XCTAssertEqual(restarted.count, 1)
    }

    func testQueueExpiresEntriesAndEvictsOldestAtCapacity() {
        let storage = StorageProvider(namespace: "queue-limits-\(UUID().uuidString)")
        var current = Date(timeIntervalSince1970: 1_700_000_000)
        let queue = DurableEventQueue(storage: storage.defaults, now: { current })
        queue.append((0...DurableEventQueue.maxEvents).map { event(id: "evt-\($0)") })

        XCTAssertEqual(queue.count, DurableEventQueue.maxEvents)
        XCTAssertEqual(queue.evictionCount, 1)
        XCTAssertEqual(queue.events.first?["event_id"] as? String, "evt-1")

        current.addTimeInterval(DurableEventQueue.maxAge + 1)
        let restarted = DurableEventQueue(storage: storage.defaults, now: { current })
        XCTAssertTrue(restarted.events.isEmpty)
    }

    func testBatchIsBoundedByCountAndBytes() {
        let storage = StorageProvider(namespace: "queue-batch-\(UUID().uuidString)")
        let queue = DurableEventQueue(storage: storage.defaults)
        queue.append((0..<60).map { event(id: "evt-\($0)") })

        let countBatch = queue.batch(bodyBytes: { $0.count * 100 })
        XCTAssertEqual(countBatch.count, 50)

        let byteBatch = queue.batch(maxEvents: 50, maxBytes: 256, bodyBytes: { $0.count * 100 })
        XCTAssertEqual(byteBatch.count, 2)
    }

    func testPartialResponseRemovesTerminalOutcomesAndRetainsRetryable() throws {
        let storage = StorageProvider(namespace: "queue-response-\(UUID().uuidString)")
        let emitter = Emitter(config: testConfig(), storage: storage)
        let events = [event(id: "evt-accepted"), event(id: "evt-retryable")]
        events.forEach { emitter.enqueue($0, tier: .tier3) }
        let request = try XCTUnwrap(emitter.buildRequest(events: events))
        let requestBody = try XCTUnwrap(request.httpBody)
        let requestJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: requestBody) as? [String: Any])
        let batchId = try XCTUnwrap(requestJSON["batchId"] as? String)
        let response: [String: Any] = [
            "batchId": batchId,
            "accepted": 1,
            "duplicate": 0,
            "rejected": 0,
            "retryable": 1,
            "results": [
                ["eventId": "evt-accepted", "status": "accepted"],
                ["eventId": "evt-retryable", "status": "retryable"],
            ],
            "serverTimeMicros": "1",
        ]
        let responseData = try JSONSerialization.data(withJSONObject: response)

        XCTAssertTrue(emitter.applyResponse(data: responseData, events: events, request: request))
        XCTAssertEqual(emitter.queuedEventCount(), 1)
    }

    func testRetryPolicyCapsJitteredBackoff() {
        XCTAssertEqual(RetryPolicy.delay(attempt: 1, random: 0.5), 1, accuracy: 0.001)
        XCTAssertEqual(RetryPolicy.delay(attempt: 10, random: 1), RetryPolicy.maxDelay, accuracy: 0.001)
    }

    private func event(id: String) -> [String: Any] {
        [
            "event_id": id,
            "event_name": "custom_event",
            "occurred_at": "2026-09-03T00:00:00.000Z",
            "session_id": "session-1",
            "anonymous_id": "anon-1",
            "platform": "ios",
            "app_version": "1.0",
            "app_build": "1",
            "sdk_version": "1.0",
            "properties": ["plan": "pro"],
        ]
    }

    private func testConfig() -> CypienConfig {
        CypienConfig(workspaceId: "queue-tests", endpointURL: URL(string: "https://example.test/collect")!)
    }
}
