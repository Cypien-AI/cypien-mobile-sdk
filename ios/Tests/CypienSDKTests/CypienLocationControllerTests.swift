import XCTest
@testable import CypienSDK

final class CypienLocationControllerTests: XCTestCase {
    func testTelemetryPolicyRequiresTrackingConsent() {
        XCTAssertTrue(CypienTelemetryPolicy.allows(
            initialized: true,
            settingsResolved: true,
            optedOut: false,
            remoteEnabled: true,
            trackingConsentGranted: true
        ))
        XCTAssertFalse(CypienTelemetryPolicy.allows(
            initialized: true,
            settingsResolved: true,
            optedOut: false,
            remoteEnabled: true,
            trackingConsentGranted: false
        ))
        XCTAssertFalse(CypienTelemetryPolicy.allows(
            initialized: true,
            settingsResolved: true,
            optedOut: false,
            remoteEnabled: true,
            trackingConsentGranted: true,
            locationPermissionGranted: false,
            requireLocationPermissionForTracking: true
        ))
        XCTAssertTrue(CypienTelemetryPolicy.allows(
            initialized: true,
            settingsResolved: true,
            optedOut: false,
            remoteEnabled: true,
            trackingConsentGranted: true,
            locationPermissionGranted: false
        ))
    }

    func testRequiresEveryGateAndPreservesReducedPrecision() {
        let provider = FakeLocationProvider()
        var telemetryEnabled = false
        var locationEnabled = true
        var authorized = true
        let controller = CypienLocationController(
            provider: provider,
            telemetryEnabled: { telemetryEnabled },
            locationEnabled: { locationEnabled },
            authorizationGranted: { authorized },
            precisionProvider: { .coarse }
        )

        XCTAssertFalse(controller.canUseLocation)
        controller.setTrackingConsent(true)
        XCTAssertFalse(controller.canUseLocation)
        telemetryEnabled = true
        controller.setLocationConsent(true)
        XCTAssertTrue(controller.canUseLocation)
        XCTAssertEqual(controller.precision, .coarse)

        telemetryEnabled = false
        controller.reconcile()
        XCTAssertFalse(controller.canUseLocation)
        XCTAssertEqual(provider.cancelCount, 2)

        telemetryEnabled = true
        locationEnabled = false
        controller.reconcile()
        authorized = false
        XCTAssertEqual(controller.precision, .unavailable)
    }

    func testCaptureUsesOnePolicyAndAllowsRetryAfterFailure() {
        let provider = FakeLocationProvider()
        let policy = CypienLocationPolicy(maxAge: 12, maxAccuracyMeters: 34)
        var accepted: CypienLocationSnapshot?
        let controller = enabledController(provider: provider, policy: policy) { accepted = $0 }

        controller.captureForegroundSnapshot()
        controller.captureForegroundSnapshot()
        XCTAssertEqual(provider.captureCount, 1)
        XCTAssertEqual(provider.lastPolicy, policy)
        XCTAssertEqual(provider.lastPrecision, .fine)

        provider.complete(nil)
        controller.captureForegroundSnapshot()
        XCTAssertEqual(provider.captureCount, 2)
        provider.complete(snapshot())
        XCTAssertNotNil(accepted)
    }

    func testRevocationCancelsClearsAndRejectsLateCallback() {
        let provider = FakeLocationProvider()
        let controller = enabledController(provider: provider)
        controller.captureForegroundSnapshot()

        controller.setLocationConsent(false)
        XCTAssertGreaterThanOrEqual(provider.cancelCount, 1)

        provider.complete(snapshot())
        controller.setLocationConsent(true)
        XCTAssertNil(controller.currentSnapshot())
    }

    func testOSAuthorizationRevocationCancelsAndClearsLocation() {
        let provider = FakeLocationProvider()
        var authorized = true
        let controller = CypienLocationController(
            provider: provider,
            telemetryEnabled: { true },
            locationEnabled: { true },
            authorizationGranted: { authorized },
            precisionProvider: { .fine }
        )
        controller.setTrackingConsent(true)
        controller.setLocationConsent(true)
        controller.captureForegroundSnapshot()

        authorized = false
        provider.authorizationDidChange?()
        XCTAssertGreaterThanOrEqual(provider.cancelCount, 1)

        provider.complete(snapshot())
        authorized = true
        XCTAssertNil(controller.currentSnapshot())
    }

    private func enabledController(
        provider: FakeLocationProvider,
        policy: CypienLocationPolicy = .standard,
        onSnapshotAccepted: @escaping (CypienLocationSnapshot) -> Void = { _ in }
    ) -> CypienLocationController {
        let controller = CypienLocationController(
            provider: provider,
            policy: policy,
            telemetryEnabled: { true },
            locationEnabled: { true },
            authorizationGranted: { true },
            precisionProvider: { .fine },
            onSnapshotAccepted: onSnapshotAccepted
        )
        controller.setTrackingConsent(true)
        controller.setLocationConsent(true)
        return controller
    }

    private func snapshot() -> CypienLocationSnapshot {
        CypienLocationSnapshot(
            latitude: 41.0082,
            longitude: 28.9784,
            accuracyMeters: 20,
            capturedAt: Date(),
            precision: .fine
        )
    }
}

private final class FakeLocationProvider: CypienLocationProviding {
    var authorizationDidChange: (() -> Void)?
    var cached: CypienLocationSnapshot?
    var pendingCompletion: ((CypienLocationSnapshot?) -> Void)?
    var captureCount = 0
    var cancelCount = 0
    var lastPolicy: CypienLocationPolicy?
    var lastPrecision: CypienLocationPrecision?

    func currentSnapshot(policy: CypienLocationPolicy) -> CypienLocationSnapshot? {
        cached
    }

    func captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: @escaping (CypienLocationSnapshot?) -> Void
    ) {
        captureCount += 1
        lastPrecision = precision
        lastPolicy = policy
        pendingCompletion = completion
    }

    func cancelAndClear() {
        cancelCount += 1
        cached = nil
    }

    func complete(_ snapshot: CypienLocationSnapshot?) {
        cached = snapshot
        let completion = pendingCompletion
        pendingCompletion = nil
        completion?(snapshot)
    }
}
