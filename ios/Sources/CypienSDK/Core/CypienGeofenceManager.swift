import CoreLocation

/// Owns only regions whose identifiers use the SDK namespace.
internal final class CypienGeofenceManager: NSObject, CLLocationManagerDelegate {
    private let manager: CLLocationManager
    private let onEvent: (String, String) -> Void

    init(
        manager: CLLocationManager = CLLocationManager(),
        onEvent: @escaping (String, String) -> Void = { _, _ in }
    ) {
        self.manager = manager
        self.onEvent = onEvent
        super.init()
        manager.delegate = self
    }

    func reconcile(
        zones: [CypienGeoZone],
        near location: CypienLocationSnapshot?,
        enabled: Bool
    ) {
        manager.monitoredRegions
            .filter { CypienGeoZoneIdentifier.isOwned($0.identifier) }
            .forEach { manager.stopMonitoring(for: $0) }

        guard enabled else { return }

        let hostRegionCount = manager.monitoredRegions
            .filter { !CypienGeoZoneIdentifier.isOwned($0.identifier) }
            .count
        let availableRegions = max(0, CypienGeoZoneSelector.maxMonitoredRegions - hostRegionCount)
        let maximumRadius = manager.maximumRegionMonitoringDistance
        guard maximumRadius > 0 else { return }

        CypienGeoZoneSelector.select(zones: zones, limit: availableRegions, near: location)
            .compactMap { zone -> CLCircularRegion? in
                guard let latitude = zone.latitude,
                      let longitude = zone.longitude,
                      let radius = zone.radiusMeters else { return nil }
                return CLCircularRegion(
                    center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                    radius: min(radius, maximumRadius),
                    identifier: CypienGeoZoneIdentifier.identifier(for: zone.zoneId)
                )
            }
            .filter { $0.radius > 0 }
            .forEach { manager.startMonitoring(for: $0) }
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        emit("geo_enter", region)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        emit("geo_exit", region)
    }

    private func emit(_ event: String, _ region: CLRegion) {
        guard let zoneId = CypienGeoZoneIdentifier.zoneId(from: region.identifier), !zoneId.isEmpty else { return }
        onEvent(event, zoneId)
    }
}
