import CoreLocation
import Foundation

/// Effective OS-provided location precision. The SDK never upgrades this value.
public enum CypienLocationPrecision: String {
    case fine
    case coarse
    case unavailable
}

internal struct CypienLocationPolicy: Equatable {
    static let standard = CypienLocationPolicy(maxAge: 15 * 60, maxAccuracyMeters: 500)

    let maxAge: TimeInterval
    let maxAccuracyMeters: Double
}

internal protocol CypienLocationProviding: AnyObject {
    var authorizationDidChange: (() -> Void)? { get set }
    func currentSnapshot(policy: CypienLocationPolicy) -> CypienLocationSnapshot?
    func captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: @escaping (CypienLocationSnapshot?) -> Void
    )
    func cancelAndClear()
}

internal final class CypienLocationController {
    private let provider: CypienLocationProviding
    private let policy: CypienLocationPolicy
    private let telemetryEnabled: () -> Bool
    private let locationEnabled: () -> Bool
    private let authorizationGranted: () -> Bool
    private let precisionProvider: () -> CypienLocationPrecision
    private let onAuthorizationChanged: () -> Void
    private let onSnapshotAccepted: (CypienLocationSnapshot) -> Void
    private var generation = 0
    private var requestInFlight = false

    private(set) var trackingConsentGranted = false
    private(set) var locationConsentGranted = false

    init(
        provider: CypienLocationProviding,
        policy: CypienLocationPolicy = .standard,
        telemetryEnabled: @escaping () -> Bool,
        locationEnabled: @escaping () -> Bool,
        authorizationGranted: @escaping () -> Bool = { CypienLocationAuthorization.isGranted },
        precisionProvider: @escaping () -> CypienLocationPrecision = { CypienLocationAuthorization.precision },
        onAuthorizationChanged: @escaping () -> Void = {},
        onSnapshotAccepted: @escaping (CypienLocationSnapshot) -> Void = { _ in }
    ) {
        self.provider = provider
        self.policy = policy
        self.telemetryEnabled = telemetryEnabled
        self.locationEnabled = locationEnabled
        self.authorizationGranted = authorizationGranted
        self.precisionProvider = precisionProvider
        self.onAuthorizationChanged = onAuthorizationChanged
        self.onSnapshotAccepted = onSnapshotAccepted
        provider.authorizationDidChange = { [weak self] in
            guard let self else { return }
            self.reconcile()
            self.onAuthorizationChanged()
        }
    }

    var canUseLocation: Bool {
        telemetryEnabled() && locationConsentGranted &&
            locationEnabled() && authorizationGranted()
    }

    var precision: CypienLocationPrecision {
        authorizationGranted() ? precisionProvider() : .unavailable
    }

    func setTrackingConsent(_ granted: Bool) {
        trackingConsentGranted = granted
        reconcile()
    }

    func setLocationConsent(_ granted: Bool) {
        locationConsentGranted = granted
        reconcile()
    }

    func currentSnapshot() -> CypienLocationSnapshot? {
        guard canUseLocation else {
            invalidate()
            return nil
        }
        return provider.currentSnapshot(policy: policy)
    }

    func captureForegroundSnapshot() {
        guard canUseLocation, precision != .unavailable else {
            invalidate()
            return
        }
        guard !requestInFlight else { return }

        requestInFlight = true
        let requestGeneration = generation
        provider.captureForegroundSnapshot(precision: precision, policy: policy) { [weak self] snapshot in
            guard let self else { return }
            guard requestGeneration == self.generation else {
                self.provider.cancelAndClear()
                return
            }
            self.requestInFlight = false
            guard self.canUseLocation else {
                self.invalidate()
                return
            }
            if let snapshot { self.onSnapshotAccepted(snapshot) }
        }
    }

    func reconcile() {
        if !canUseLocation { invalidate() }
    }

    private func invalidate() {
        generation += 1
        requestInFlight = false
        provider.cancelAndClear()
    }
}

internal enum CypienLocationAuthorization {
    static var isGranted: Bool {
        switch CLLocationManager.authorizationStatus() {
        case .authorizedAlways, .authorizedWhenInUse:
            return true
        case .notDetermined, .restricted, .denied:
            return false
        @unknown default:
            return false
        }
    }

    static var precision: CypienLocationPrecision {
        guard isGranted else { return .unavailable }
        if #available(iOS 14.0, *) {
            return CLLocationManager().accuracyAuthorization == .reducedAccuracy ? .coarse : .fine
        }
        return .fine
    }
}

internal enum CypienTelemetryPolicy {
    static func allows(
        initialized: Bool,
        settingsResolved: Bool,
        optedOut: Bool,
        remoteEnabled: Bool,
        trackingConsentGranted: Bool,
        locationPermissionGranted: Bool = true,
        requireLocationPermissionForTracking: Bool = false
    ) -> Bool {
        initialized && settingsResolved && !optedOut && remoteEnabled && trackingConsentGranted &&
            (!requireLocationPermissionForTracking || locationPermissionGranted)
    }
}

extension Cypien {
    /// Whether location work may be performed by host integrations.
    public var isLocationEnabled: Bool { workspaceSettings.mobileSettings.locationEnabled }

    /// Whether a location provider may run. The SDK never requests permission.
    public var canUseLocation: Bool { locationController.canUseLocation }

    /// Effective OS location precision, respecting reduced-accuracy choice.
    public var locationPrecision: CypienLocationPrecision { locationController.precision }

    /// Most recent valid foreground snapshot while all gates remain active.
    public var locationSnapshot: CypienLocationSnapshot? { locationController.currentSnapshot() }

    /// Pass the host application's tracking consent to the SDK.
    public func setTrackingConsent(_ granted: Bool) {
        locationController.setTrackingConsent(granted)
        applyTelemetryState()
        if granted { emitStartupEventsIfReady() }
    }

    /// Pass the host application's location consent to the SDK.
    public func setLocationConsent(_ granted: Bool) {
        locationController.setLocationConsent(granted)
        reconcileGeofences()
    }
}
