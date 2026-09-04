import CoreLocation

internal protocol CypienRegionMonitoring: AnyObject {
    var delegate: CLLocationManagerDelegate? { get set }
    var monitoredRegions: Set<CLRegion> { get }
    var maximumRegionMonitoringDistance: CLLocationDistance { get }
    func startMonitoring(for region: CLRegion)
    func stopMonitoring(for region: CLRegion)
}

extension CLLocationManager: CypienRegionMonitoring {}

/// Owns SDK regions, transition authorization, and geo transition deduplication.
internal final class CypienGeofenceManager: NSObject, CLLocationManagerDelegate {
    private enum State { case inside, outside }

    private let monitor: CypienRegionMonitoring
    private let locationAllowed: () -> Bool
    private let onEvent: (String, String) -> Void
    private var activeZones: [String: CypienGeoZone] = [:]
    private var states: [String: State] = [:]
    private var invalidatedIdentifiers = Set<String>()

    init(
        monitor: CypienRegionMonitoring = CLLocationManager(),
        locationAllowed: @escaping () -> Bool = { true },
        onEvent: @escaping (String, String) -> Void = { _, _ in }
    ) {
        self.monitor = monitor
        self.locationAllowed = locationAllowed
        self.onEvent = onEvent
        super.init()
        monitor.delegate = self
    }

    func reconcile(
        zones: [CypienGeoZone],
        near location: CypienLocationSnapshot?,
        enabled: Bool
    ) {
        let owned = monitor.monitoredRegions.filter { CypienGeoZoneIdentifier.isOwned($0.identifier) }
        invalidatedIdentifiers.formIntersection(owned.map(\.identifier))
        let hostCount = monitor.monitoredRegions.count - owned.count
        let available = max(0, CypienGeoZoneSelector.maxMonitoredRegions - hostCount)
        let maximumRadius = monitor.maximumRegionMonitoringDistance
        let desired = enabled && maximumRadius > 0
            ? CypienGeoZoneSelector.select(zones: zones, limit: available, near: location)
            : []
        let desiredById = Dictionary(desired.map { ($0.zoneId, $0) }, uniquingKeysWith: { first, _ in first })

        var retained: [String: CypienGeoZone] = [:]
        var retainedZoneIds = Set<String>()
        var stale: [CLRegion] = []
        for region in owned {
            guard let circle = region as? CLCircularRegion,
                  let zoneId = CypienGeoZoneIdentifier.zoneId(from: region.identifier),
                  let zone = desiredById[zoneId],
                  !retainedZoneIds.contains(zoneId),
                  !invalidatedIdentifiers.contains(region.identifier),
                  activeZones[region.identifier].map({ $0.transitions == zone.transitions }) ?? true,
                  matches(circle, zone: zone, maximumRadius: maximumRadius) else {
                stale.append(region)
                continue
            }
            retained[region.identifier] = zone
            retainedZoneIds.insert(zoneId)
        }

        // Invalidate callbacks before removing native registrations.
        invalidatedIdentifiers.formUnion(stale.map(\.identifier))
        activeZones = retained
        states = states.filter { retainedZoneIds.contains($0.key) }
        stale.forEach(monitor.stopMonitoring)

        for zone in desired where !retainedZoneIds.contains(zone.zoneId) {
            let identifier = CypienGeoZoneIdentifier.identifier(
                for: zone.zoneId,
                generation: UUID().uuidString
            )
            let region = CLCircularRegion(
                center: CLLocationCoordinate2D(latitude: zone.latitude, longitude: zone.longitude),
                radius: min(zone.radiusMeters, maximumRadius),
                identifier: identifier
            )
            activeZones[identifier] = zone
            retainedZoneIds.insert(zone.zoneId)
            monitor.startMonitoring(for: region)
        }
    }

    func handleTransition(_ transition: CypienGeoTransition, identifier: String) {
        guard locationAllowed(),
              let zone = activeZones[identifier],
              zone.transitions.contains(transition) else { return }
        let next: State = transition == .enter ? .inside : .outside
        guard states[zone.zoneId] != next else { return }
        states[zone.zoneId] = next
        onEvent(transition.eventName, zone.zoneId)
    }

    func locationManager(_ manager: CLLocationManager, didEnterRegion region: CLRegion) {
        handleTransition(.enter, identifier: region.identifier)
    }

    func locationManager(_ manager: CLLocationManager, didExitRegion region: CLRegion) {
        handleTransition(.exit, identifier: region.identifier)
    }

    func locationManager(
        _ manager: CLLocationManager,
        monitoringDidFailFor region: CLRegion?,
        withError error: Error
    ) {
        guard let identifier = region?.identifier else { return }
        invalidatedIdentifiers.remove(identifier)
        guard let removed = activeZones.removeValue(forKey: identifier) else { return }
        states.removeValue(forKey: removed.zoneId)
    }

    private func matches(
        _ region: CLCircularRegion,
        zone: CypienGeoZone,
        maximumRadius: CLLocationDistance
    ) -> Bool {
        region.center.latitude == zone.latitude &&
            region.center.longitude == zone.longitude &&
            region.radius == min(zone.radiusMeters, maximumRadius)
    }
}
