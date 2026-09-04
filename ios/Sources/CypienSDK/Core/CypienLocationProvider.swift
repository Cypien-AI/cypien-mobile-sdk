import CoreLocation
import Foundation

/// One-shot foreground location provider. Authorization is owned by the host app.
internal final class CypienLocationProvider: NSObject, CLLocationManagerDelegate, CypienLocationProviding {
    private let manager: CLLocationManager
    var authorizationDidChange: (() -> Void)?
    private var pendingCompletion: ((CypienLocationSnapshot?) -> Void)?
    private var pendingMaxAge: TimeInterval = 0
    private var pendingMaxAccuracyMeters = 0.0
    private var cached: CypienLocationSnapshot?

    init(manager: CLLocationManager = CLLocationManager()) {
        self.manager = manager
        super.init()
        manager.delegate = self
    }

    func currentSnapshot(policy: CypienLocationPolicy) -> CypienLocationSnapshot? {
        guard let cached,
              cached.isValid(at: Date(), maxAge: policy.maxAge, maxAccuracyMeters: policy.maxAccuracyMeters)
        else {
            cached = nil
            return nil
        }
        return cached
    }

    func captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: @escaping (CypienLocationSnapshot?) -> Void
    ) {
        guard pendingCompletion == nil else { return }

        if let snapshot = currentSnapshot(policy: policy) {
            completion(snapshot)
            return
        }

        if let snapshot = snapshot(from: manager.location, precision: precision),
           snapshot.isValid(at: Date(), maxAge: policy.maxAge, maxAccuracyMeters: policy.maxAccuracyMeters) {
            cached = snapshot
            completion(snapshot)
            return
        }

        cached = nil
        guard CLLocationManager.locationServicesEnabled() else {
            completion(nil)
            return
        }
        pendingMaxAge = policy.maxAge
        pendingMaxAccuracyMeters = policy.maxAccuracyMeters
        pendingCompletion = completion
        manager.desiredAccuracy = precision == .coarse
            ? kCLLocationAccuracyHundredMeters
            : kCLLocationAccuracyBest
        manager.requestLocation()
    }

    func cancelAndClear() {
        cached = nil
        pendingCompletion = nil
        manager.stopUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationDidChange?()
    }

    func locationManager(_ manager: CLLocationManager, didChangeAuthorization status: CLAuthorizationStatus) {
        authorizationDidChange?()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        finish(snapshot(from: locations.last, precision: currentPrecision(for: manager)))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil)
    }

    private func snapshot(from location: CLLocation?, precision: CypienLocationPrecision) -> CypienLocationSnapshot? {
        guard let location else { return nil }
        return CypienLocationSnapshot(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracyMeters: location.horizontalAccuracy,
            capturedAt: location.timestamp,
            precision: precision
        )
    }

    private func currentPrecision(for manager: CLLocationManager) -> CypienLocationPrecision {
        if #available(iOS 14.0, *) {
            return manager.accuracyAuthorization == .reducedAccuracy ? .coarse : .fine
        }
        return .fine
    }

    private func finish(_ snapshot: CypienLocationSnapshot?) {
        guard let completion = pendingCompletion else { return }
        if let snapshot,
           snapshot.isValid(
               at: Date(),
               maxAge: pendingMaxAge,
               maxAccuracyMeters: pendingMaxAccuracyMeters
           ) {
            cached = snapshot
        } else {
            cached = nil
        }
        pendingCompletion = nil
        completion(cached)
    }
}
