import XCTest
@testable import CypienSDK

final class LifecycleEventsTests: XCTestCase {
    func testLifecycleCallbacksEmitOnlyForStateTransitions() {
        let storage = StorageProvider(namespace: "io.cypien.sdk.lifecycle.\(UUID().uuidString)")
        let manager = SessionManager(storage: storage)

        XCTAssertTrue(manager.applicationDidBecomeActive())
        XCTAssertFalse(manager.applicationDidBecomeActive())
        XCTAssertTrue(manager.applicationDidEnterBackground())
        XCTAssertFalse(manager.applicationDidEnterBackground())
        XCTAssertTrue(manager.applicationDidBecomeActive())
        XCTAssertFalse(manager.applicationDidBecomeActive())
    }

    func testAppFirstOpenMarkerIsWrittenOnce() {
        let storage = StorageProvider(namespace: "io.cypien.sdk.first-open.\(UUID().uuidString)")

        XCTAssertTrue(storage.markAppFirstOpenIfNeeded())
        XCTAssertFalse(storage.markAppFirstOpenIfNeeded())
    }

    func testNewSessionEmitsOnlyCanonicalSessionStart() {
        let storage = StorageProvider(namespace: "io.cypien.sdk.session-events.\(UUID().uuidString)")
        var events: [[String: Any]] = []
        let sessionManager = SessionManager(storage: storage)
        let conversionManager = ConversionManager(
            storage: storage,
            sessionManager: sessionManager,
            screenManager: ScreenManager(settingsProvider: { .empty }),
            emitter: Emitter(
                config: CypienConfig(
                    workspaceId: "session-events",
                    endpointURL: URL(string: "https://example.test")!
                ),
                storage: storage,
                enqueueObserver: { events.append($0) }
            ),
            settingsProvider: { .empty },
            onEventRegistered: {}
        )

        withExtendedLifetime(conversionManager) {
            sessionManager.startSession()
        }

        XCTAssertEqual(events.map { $0["event_name"] as? String }, ["session_start"])
    }

    func testIdentifiedEventsKeepInstallationAnonymousId() {
        let storage = StorageProvider(namespace: "io.cypien.sdk.identity.\(UUID().uuidString)")
        storage.setUserId("customer-42")

        XCTAssertEqual(storage.getUserId(), "customer-42")
        XCTAssertNotEqual(storage.getOrCreateAnonymousId(), "customer-42")
        XCTAssertEqual(storage.getOrCreateUserId(), "customer-42")
    }

    func testLocationIsDeniedUntilBothHostConsentsAndOSAuthorizationExist() {
        let sdk = Cypien.shared
        sdk.setTrackingConsent(false)
        sdk.setLocationConsent(false)

        XCTAssertFalse(sdk.canUseLocation)

        sdk.setTrackingConsent(true)
        XCTAssertFalse(sdk.canUseLocation)

        sdk.setLocationConsent(true)
        XCTAssertFalse(sdk.canUseLocation)

        sdk.setTrackingConsent(false)
        sdk.setLocationConsent(false)
    }

    func testLocationPrecisionIsBoundedToOSAccuracyModes() {
        let precision = Cypien.shared.locationPrecision

        XCTAssertTrue([
            CypienLocationPrecision.fine,
            CypienLocationPrecision.coarse,
            CypienLocationPrecision.unavailable,
        ].contains(precision))
    }

    func testLocationSnapshotCacheRequiresValidAndFreshSnapshot() {
        let now = Date(timeIntervalSince1970: 1_000)
        let snapshot = CypienLocationSnapshot(
            latitude: 41.0082,
            longitude: 28.9784,
            accuracyMeters: 80,
            capturedAt: now.addingTimeInterval(-60),
            precision: .coarse
        )

        XCTAssertTrue(snapshot.isValid(at: now, maxAge: 900))
        XCTAssertFalse(snapshot.isValid(at: now, maxAge: 30))
        XCTAssertTrue(snapshot.isValid(at: now, maxAge: 900, maxAccuracyMeters: 500))

        let inaccurateSnapshot = CypienLocationSnapshot(
            latitude: snapshot.latitude,
            longitude: snapshot.longitude,
            accuracyMeters: 501,
            capturedAt: snapshot.capturedAt,
            precision: snapshot.precision
        )
        XCTAssertFalse(inaccurateSnapshot.isValid(at: now, maxAge: 900, maxAccuracyMeters: 500))
    }
}
