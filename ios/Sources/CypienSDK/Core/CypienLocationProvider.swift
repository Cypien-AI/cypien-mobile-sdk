import CoreLocation
import Foundation

/// One-shot foreground location provider. Authorization is owned by the host app.
internal final class CypienLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private var pendingCompletion: ((CypienLocationSnapshot?) -> Void)?
    private var pendingMaxAge: TimeInterval = 0
    private var pendingMaxAccuracyMeters = 0.0
    private var cached: CypienLocationSnapshot?

    init(manager: CLLocationManager = CLLocationManager()) {
        self.manager = manager
        super.init()
        manager.delegate = self
    }

    func currentSnapshot(
        maxAge: TimeInterval,
        maxAccuracyMeters: Double = Double.greatestFiniteMagnitude,
        now: Date = Date()
    ) -> CypienLocationSnapshot? {
        guard let cached,
              cached.isValid(at: now, maxAge: maxAge, maxAccuracyMeters: maxAccuracyMeters)
        else { return nil }
        return cached
    }

    func captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        maxAge: TimeInterval,
        maxAccuracyMeters: Double,
        completion: @escaping (CypienLocationSnapshot?) -> Void
    ) {
        guard pendingCompletion == nil else { return }

        if let snapshot = currentSnapshot(maxAge: maxAge, maxAccuracyMeters: maxAccuracyMeters) {
            completion(snapshot)
            return
        }

        if let snapshot = snapshot(from: manager.location, precision: precision),
           snapshot.isValid(at: Date(), maxAge: maxAge, maxAccuracyMeters: maxAccuracyMeters) {
            cached = snapshot
            completion(snapshot)
            return
        }

        cached = nil
        guard CLLocationManager.locationServicesEnabled() else {
            completion(nil)
            return
        }
        pendingMaxAge = maxAge
        pendingMaxAccuracyMeters = maxAccuracyMeters
        pendingCompletion = completion
        manager.desiredAccuracy = precision == .coarse
            ? kCLLocationAccuracyHundredMeters
            : kCLLocationAccuracyBest
        manager.requestLocation()
    }

    func clearCachedSnapshot() {
        cached = nil
        pendingCompletion = nil
        manager.stopUpdatingLocation()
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
        let completion = pendingCompletion
        pendingCompletion = nil
        completion?(cached)
    }
}
