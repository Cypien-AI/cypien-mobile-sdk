import XCTest
import UIKit
@testable import CypienSDK

final class PriorityFlowTests: XCTestCase {
    private var previousWorkspaceSettings: CypienWorkspaceSettings!

    override func setUp() {
        super.setUp()
        previousWorkspaceSettings = Cypien.shared.workspaceSettings
        ProcessorManager.shared.resetForNewSession()
    }

    override func tearDown() {
        ProcessorManager.shared.resetForNewSession()
        TouchTracker.shared.clearAll()
        ScrollTracker.shared.clearAll()
        ScrollTracker.shared.stop()
        Cypien.shared.workspaceSettings = previousWorkspaceSettings
        super.tearDown()
    }

    func testEventFiredPopupWaitsForHandlerAndResetsPerSession() {
        let trigger = CypienTriggerConfig(
            uid: "event-popup",
            type: "popup",
            conditions: [.init(type: "eventFired", pattern: "signup")],
            content: .init(title: "Welcome"),
            maxShowCount: 0,
            cooldownHours: 0
        )
        Cypien.shared.workspaceSettings = CypienWorkspaceSettings(
            pageSettings: .init(excludePaths: [], pages: []),
            conversionSettings: .init(),
            triggers: [trigger]
        )

        let manager = TriggerManager()
        ProcessorManager.shared.registerEvent("signup")
        manager.reevaluate() // No handler: must not consume the popup.

        var received: [String] = []
        manager.onTrigger { received.append($0.uid) }
        manager.reevaluate()
        manager.reevaluate()
        XCTAssertEqual(received, ["event-popup"])

        manager.resetForNewSession()
        manager.reevaluate()
        XCTAssertEqual(received, ["event-popup", "event-popup"])
        manager.reset()
    }

    func testProcessorSessionResetClearsCustomEventsAndCartRisk() {
        ProcessorManager.shared.registerEvent("add_to_cart", skus: ["sku-1"])
        XCTAssertTrue(ProcessorManager.shared.hasFiredEvent("add_to_cart"))

        ProcessorManager.shared.resetForNewSession()

        XCTAssertFalse(ProcessorManager.shared.hasFiredEvent("add_to_cart"))
        XCTAssertEqual(ProcessorManager.shared.latestCartAbdomen, 0.1)
    }

    func testActiveSingleScreenProducesHighBounceRisk() {
        let screen = CypienScreenTrack(
            screen: "Home",
            screenType: .home,
            title: nil,
            pathSegments: [],
            queryParams: [:],
            startTime: 1_000,
            previousScreen: nil
        )

        XCTAssertEqual(BounceRiskCalculator.calculate(screens: [screen], nowMs: 10_000), 0.9)
        XCTAssertEqual(BounceRiskCalculator.calculate(screens: [screen], nowMs: 21_000), 0.6)
    }

    func testPopupDisplayLimitsSurviveSessionReset() {
        let suffix = UUID().uuidString
        let maxCount = trigger(uid: "max-\(suffix)", maxShowCount: 1, cooldownHours: 0)
        let cooldown = trigger(uid: "cooldown-\(suffix)", maxShowCount: 0, cooldownHours: 1)
        defer { clearDisplayHistory(for: [maxCount, cooldown]) }
        Cypien.shared.workspaceSettings = settings(triggers: [maxCount, cooldown])

        let manager = TriggerManager()
        defer { manager.reset() }
        var received: [String] = []
        manager.onTrigger { received.append($0.uid) }
        manager.evaluate(forScreen: "Home")
        manager.resetForNewSession()
        manager.evaluate(forScreen: "Home")

        XCTAssertEqual(Set(received), Set([maxCount.uid, cooldown.uid]))
        XCTAssertEqual(received.count, 2)
    }

    func testTimedScrollAndInactivityTriggersReevaluate() {
        let sdk = Cypien.shared
        let previousSessionManager = sdk.sessionManager
        let previousScreenManager = sdk.screenManager
        let previousTriggerManager = sdk.triggerManager
        defer {
            sdk.sessionManager = previousSessionManager
            sdk.screenManager = previousScreenManager
            sdk.triggerManager = previousTriggerManager
        }

        let storage = testStorage()
        storage.clearSession()
        defer { storage.clearSession() }
        let sessionManager = SessionManager(storage: storage)
        storage.saveSession(session(startedSecondsAgo: 10))
        sessionManager.startSession()
        sdk.sessionManager = sessionManager
        sdk.screenManager = nil

        let manager = TriggerManager()
        sdk.triggerManager = manager
        defer { manager.reset() }
        let suffix = UUID().uuidString
        sdk.workspaceSettings = settings(triggers: [
            trigger(uid: "time-\(suffix)", conditions: [.init(type: "sessionTime", gte: 5)]),
            trigger(uid: "idle-\(suffix)", conditions: [.init(type: "inactivity", gte: 5_000)]),
            trigger(uid: "scroll-\(suffix)", conditions: [.init(type: "scrollDepth", gte: 50)])
        ])

        var received: [String] = []
        manager.onTrigger { received.append($0.uid) }
        manager.reevaluate()
        XCTAssertEqual(Set(received), Set(["time-\(suffix)", "idle-\(suffix)"]))

        ScrollTracker.shared.start(autoTrack: false)
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        scrollView.contentSize = CGSize(width: 100, height: 200)
        scrollView.contentOffset = CGPoint(x: 0, y: 60)
        ScrollTracker.shared.notifyScroll(scrollView: scrollView, screenName: "Home")
        XCTAssertTrue(received.contains("scroll-\(suffix)"))

        XCTAssertEqual(received.count, 3)
    }

    func testRageTapDetectionUsesCanonicalTrackerLogic() {
        let now = Date().timeIntervalSince1970 * 1_000
        let taps = [
            touch(x: 10, y: 10, timestamp: now),
            touch(x: 12, y: 12, timestamp: now + 100),
            touch(x: 11, y: 11, timestamp: now + 200)
        ]

        XCTAssertEqual(TouchTracker.rageTapCount(in: taps), 1)
    }

    @MainActor
    func testTriggerStateQueuesInOrderAndIgnoresGhostContent() {
        let state = CypienTriggerState.shared
        while state.activeTrigger != nil { state.dismiss() }
        defer { while state.activeTrigger != nil { state.dismiss() } }

        state.handle(event(uid: "ghost", type: "ghostDiv"))
        XCTAssertNil(state.activeTrigger)

        state.handle(event(uid: "popup", type: "popup"))
        state.handle(event(uid: "banner", type: "banner"))
        state.handle(event(uid: "sheet", type: "bottomSheet"))
        XCTAssertEqual(state.activeTrigger?.uid, "popup")
        state.dismiss()
        XCTAssertEqual(state.activeTrigger?.uid, "banner")
        state.dismiss()
        XCTAssertEqual(state.activeTrigger?.uid, "sheet")
        state.dismiss()
        XCTAssertNil(state.activeTrigger)
    }

    @MainActor
    func testDebugTriggerUsesNormalDeliveryPipeline() {
        let manager = TriggerManager()
        var received: CypienTriggerEvent?
        manager.onTrigger { received = $0 }

        manager.showDebugTrigger(type: "banner", content: .init(title: "Preview"))

        XCTAssertEqual(received?.type, "banner")
        XCTAssertEqual(received?.content.title, "Preview")
        manager.reset()
    }

    func testCartEventsApplyAddRemoveViewAndPurchaseSemantics() {
        let processor = ProcessorManager.shared
        processor.registerEvent("add_to_cart", skus: ["one", "two", "one"])
        XCTAssertEqual(processor.currentCartSkus, Set(["one", "two"]))

        processor.registerEvent("remove_from_cart", skus: ["one"])
        XCTAssertEqual(processor.currentCartSkus, Set(["two"]))

        processor.registerEvent("view_cart", skus: ["three", "four"])
        XCTAssertEqual(processor.currentCartSkus, Set(["three", "four"]))

        processor.registerEvent("purchase", skus: ["three", "four"])
        XCTAssertTrue(processor.currentCartSkus.isEmpty)
        XCTAssertTrue(processor.hasFiredEvent("purchase"))
    }

    func testCustomEventExtractsTopLevelAndItemIds() {
        let config = testConfig()
        let storage = testStorage()
        let sessionManager = SessionManager(storage: storage)
        let screenManager = ScreenManager(settingsProvider: { .empty })
        let manager = ConversionManager(
            storage: storage,
            sessionManager: sessionManager,
            screenManager: screenManager,
            emitter: Emitter(config: config),
            settingsProvider: { .empty },
            onEventRegistered: {}
        )

        XCTAssertEqual(manager.itemIds(from: [
            "item_id": "top",
            "items": [["item_id": "first"], ["name": "ignored"], ["item_id": "second"]]
        ]), ["first", "second", "top"])
        XCTAssertTrue(manager.itemIds(from: nil).isEmpty)
    }

    func testAnalyticsPayloadUsesBackendScoreKeys() {
        let payload = ProcessorManager.shared.analyticsPayload()
        XCTAssertEqual(payload["bounce_risk"] as? Double, 0)
        XCTAssertEqual(payload["conversion_intent"] as? Double, 0)
        XCTAssertEqual(payload["cart_abdomen"] as? Double, 0.1)
        XCTAssertNil(payload["bounceRisk"])
        XCTAssertNil(payload["conversionIntent"])
    }

    func testCustomEventDuringRolloverUsesNewSessionId() {
        let config = testConfig()
        let storage = testStorage()
        storage.clearSession()
        defer { storage.clearSession() }
        var previousSession = session(startedSecondsAgo: 10)
        previousSession.sessionStartDate = "2000-01-01"
        storage.saveSession(previousSession)

        let sessionManager = SessionManager(storage: storage)
        let screenManager = ScreenManager(settingsProvider: { .empty })
        var capturedEvents: [[String: Any]] = []
        let emitter = Emitter(
            config: config,
            enqueueObserver: { capturedEvents.append($0) }
        )
        let conversionManager = ConversionManager(
            storage: storage,
            sessionManager: sessionManager,
            screenManager: screenManager,
            emitter: emitter,
            settingsProvider: { .empty },
            onEventRegistered: {}
        )
        sessionManager.onNewSession = {
            ProcessorManager.shared.resetForNewSession()
            screenManager.resetForNewSession()
        }
        sessionManager.startSession()

        conversionManager.track(event: "custom_after_rollover")

        let currentSessionId = sessionManager.currentSession?.sessionId
        let payload = capturedEvents.first {
            $0["event_name"] as? String == "custom_after_rollover"
        }
        XCTAssertNotEqual(currentSessionId, previousSession.sessionId)
        XCTAssertEqual(payload?["session_id"] as? String, currentSessionId)
    }

    func testGeoEventsDeduplicateUntilTheZoneChangesState() {
        let storage = testStorage()
        let sessionManager = SessionManager(storage: storage)
        let screenManager = ScreenManager(settingsProvider: { .empty })
        var capturedEvents: [[String: Any]] = []
        let emitter = Emitter(
            config: testConfig(),
            storage: storage,
            enqueueObserver: { capturedEvents.append($0) }
        )
        let manager = ConversionManager(
            storage: storage,
            sessionManager: sessionManager,
            screenManager: screenManager,
            emitter: emitter,
            settingsProvider: { .empty },
            onEventRegistered: {}
        )
        let params: [String: Any] = ["zone_id": "airport"]

        manager.track(event: "geo_enter", parameters: params)
        manager.track(event: "geo_enter", parameters: params)
        manager.track(event: "geo_dwell", parameters: params)
        manager.track(event: "geo_dwell", parameters: params)
        manager.track(event: "geo_exit", parameters: params)
        manager.track(event: "geo_exit", parameters: params)
        manager.track(event: "geo_enter", parameters: params)

        XCTAssertEqual(capturedEvents.compactMap { $0["event_name"] as? String }, [
            "geo_enter", "geo_dwell", "geo_exit", "geo_enter"
        ])
    }

    func testEmitterBuildsCanonicalCollectV3Envelope() throws {
        let config = testConfig()
        let emitter = Emitter(config: config)
        let event: [String: Any] = [
            "event": "legacy_name",
            "event_id": "evt_123456",
            "event_name": "custom_event",
            "occurred_at": "2026-09-03T00:00:00.000Z",
            "session_id": "session_123456",
            "anonymous_id": "anon_123456",
            "platform": "ios",
            "app_version": "1.2.3",
            "app_build": "42",
            "sdk_version": "1.0.0",
            "properties": ["plan": "pro"],
            "internal_only": true,
        ]

        let request = try XCTUnwrap(emitter.buildRequest(events: [event]))
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Cypien-Client"), "mobile_sdk")
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: try XCTUnwrap(request.httpBody)) as? [String: Any]
        )
        XCTAssertEqual(body["protocolVersion"] as? Int, 3)
        let events = try XCTUnwrap(body["events"] as? [[String: Any]])
        XCTAssertEqual(Set(events[0].keys), Set([
            "event_id", "event_name", "occurred_at", "session_id", "anonymous_id",
            "platform", "app_version", "app_build", "sdk_version", "properties",
        ]))
        XCTAssertEqual(events[0]["event_id"] as? String, "evt_123456")
    }

    func testProcessorStateIsSafeUnderConcurrentEventRegistration() {
        let processor = ProcessorManager.shared
        DispatchQueue.concurrentPerform(iterations: 50) { index in
            processor.registerEvent("add_to_cart", skus: ["sku-\(index)"])
            _ = processor.analyticsPayload()
        }

        XCTAssertEqual(processor.currentCartSkus.count, 50)
        processor.resetForNewSession()
        XCTAssertTrue(processor.currentCartSkus.isEmpty)
        XCTAssertFalse(processor.hasFiredEvent("add_to_cart"))
    }

    func testExpiredSessionResetsStateAndPreservesVisibleScreen() {
        let storage = testStorage()
        storage.clearSession()
        defer { storage.clearSession() }
        let sessionManager = SessionManager(storage: storage)
        let screenManager = ScreenManager(settingsProvider: { .empty })
        sessionManager.onNewSession = {
            ProcessorManager.shared.resetForNewSession()
            ScrollTracker.shared.clearAll()
            screenManager.resetForNewSession()
        }
        let expiredSession = session(startedSecondsAgo: 31 * 60)
        storage.saveSession(expiredSession)
        screenManager.trackScreen("Checkout", title: "Checkout", params: ["step": 2])

        ScrollTracker.shared.start(autoTrack: false)
        let scrollView = UIScrollView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        scrollView.contentSize = CGSize(width: 100, height: 200)
        scrollView.contentOffset = CGPoint(x: 0, y: 75)
        ScrollTracker.shared.notifyScroll(scrollView: scrollView, screenName: "Checkout")
        ProcessorManager.shared.registerEvent("signup")

        sessionManager.startSession()

        XCTAssertNotEqual(sessionManager.currentSession?.sessionId, expiredSession.sessionId)
        XCTAssertFalse(ProcessorManager.shared.hasFiredEvent("signup"))
        XCTAssertTrue(ScrollTracker.shared.getTracks().isEmpty)
        XCTAssertEqual(screenManager.currentScreen?.screen, "Checkout")
        XCTAssertNil(screenManager.currentScreen?.previousScreen)
        XCTAssertEqual(screenManager.screenHistory.count, 1)
    }

    func testSessionCountersRemainAtomicUnderConcurrentUpdates() {
        let storage = testStorage()
        let manager = SessionManager(storage: storage)
        storage.saveSession(session(startedSecondsAgo: 1))
        manager.startSession()

        DispatchQueue.concurrentPerform(iterations: 100) { _ in
            manager.updateEngagementTime()
        }

        XCTAssertEqual(manager.currentSession?.engagementEventCount, 100)
        XCTAssertEqual(storage.loadSession()?.engagementEventCount, 100)
    }

    func testConcurrentScreenTransitionsKeepHistoryLinked() {
        let manager = ScreenManager(settingsProvider: { .empty })

        DispatchQueue.concurrentPerform(iterations: 50) { index in
            manager.trackScreen("screen-\(index)", title: nil, params: nil)
        }

        let history = manager.screenHistory
        XCTAssertEqual(history.count, 50)
        for index in 1..<history.count {
            XCTAssertEqual(history[index].previousScreen, history[index - 1].screen)
            XCTAssertNotNil(history[index - 1].endTime)
        }
        XCTAssertEqual(manager.currentScreen?.screen, history.last?.screen)
    }

    func testTriggerBindingReportsUnavailableManagerAndCanRetry() {
        let sdk = Cypien.shared
        let previous = sdk.triggerManager
        defer { sdk.triggerManager = previous }
        sdk.triggerManager = nil

        XCTAssertFalse(sdk.triggers.bind { _ in })
        sdk.triggerManager = TriggerManager()
        XCTAssertTrue(sdk.triggers.bind { _ in })
        sdk.triggerManager?.reset()
    }

    private func testConfig() -> CypienConfig {
        CypienConfig(workspaceId: "test", workspaceSettings: .empty, debugMode: true)
    }

    private func testStorage() -> StorageProvider {
        StorageProvider(namespace: "io.cypien.sdk.tests.\(UUID().uuidString)")
    }

    private func touch(x: Float, y: Float, timestamp: TimeInterval) -> CypienTouchTrack {
        CypienTouchTrack(
            type: .touchTap,
            x: x,
            y: y,
            elementId: nil,
            viewClass: nil,
            timestamp: timestamp,
            normalizedX: 0,
            normalizedY: 0
        )
    }

    private func settings(triggers: [CypienTriggerConfig]) -> CypienWorkspaceSettings {
        CypienWorkspaceSettings(
            pageSettings: .init(excludePaths: [], pages: []),
            conversionSettings: .init(),
            triggers: triggers
        )
    }

    private func trigger(
        uid: String,
        conditions: [CypienTriggerCondition] = [],
        maxShowCount: Int = 0,
        cooldownHours: Int = 0
    ) -> CypienTriggerConfig {
        CypienTriggerConfig(
            uid: uid,
            type: "popup",
            conditions: conditions,
            content: .init(title: uid),
            maxShowCount: maxShowCount,
            cooldownHours: cooldownHours
        )
    }

    private func event(uid: String, type: String) -> CypienTriggerEvent {
        CypienTriggerEvent(uid: uid, type: type, content: .init(title: uid))
    }

    private func clearDisplayHistory(for triggers: [CypienTriggerConfig]) {
        for trigger in triggers {
            UserDefaults.standard.removeObject(forKey: "cypien_trigger_count_\(trigger.uid)")
            UserDefaults.standard.removeObject(forKey: "cypien_trigger_shown_\(trigger.uid)")
        }
    }

    private func session(startedSecondsAgo seconds: TimeInterval) -> CypienUserSession {
        let now = Date().timeIntervalSince1970 * 1_000
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .current
        return CypienUserSession(
            sessionId: UUID().uuidString,
            sessionStart: now - seconds * 1_000,
            sessionEnd: nil,
            isNewSession: false,
            sessionSource: .direct,
            timeZone: TimeZone.current.identifier,
            lastActivityTime: now - seconds * 1_000,
            engagementTimeMs: 0,
            lastEngagementEventTime: now - seconds * 1_000,
            engagementEventCount: 0,
            sessionNumber: 1,
            sessionStartDate: formatter.string(from: Date())
        )
    }
}
