import CoreLocation
import XCTest
@testable import CypienSDK

final class CypienGeofenceManagerTests: XCTestCase {
    func testUnchangedReconcilePreservesRegionsAndHostCapacity() {
        let monitor = FakeRegionMonitor()
        monitor.regions["host"] = region(id: "host")
        let manager = CypienGeofenceManager(monitor: monitor)
        let zones = (0..<25).map { zone(id: "zone-\($0)") }

        manager.reconcile(zones: zones, near: nil, enabled: true)
        manager.reconcile(zones: zones, near: nil, enabled: true)

        XCTAssertEqual(monitor.startCalls.count, 19)
        XCTAssertTrue(monitor.stopCalls.isEmpty)
        XCTAssertNotNil(monitor.regions["host"])
    }

    func testTransitionsAreFilteredDeduplicatedAndInvalidatedBeforeRemoval() throws {
        let monitor = FakeRegionMonitor()
        var events: [String] = []
        var allowed = true
        let manager = CypienGeofenceManager(
            monitor: monitor,
            locationAllowed: { allowed },
            onEvent: { events.append("\($0):\($1)") }
        )
        let configured = zone(id: "airport", transitions: [.enter])
        manager.reconcile(zones: [configured], near: nil, enabled: true)
        let oldRegion = try XCTUnwrap(monitor.startCalls.first)

        manager.locationManager(CLLocationManager(), didEnterRegion: oldRegion)
        manager.locationManager(CLLocationManager(), didEnterRegion: oldRegion)
        manager.locationManager(CLLocationManager(), didExitRegion: oldRegion)
        allowed = false
        manager.reconcile(zones: [configured], near: nil, enabled: false)
        manager.locationManager(CLLocationManager(), didEnterRegion: oldRegion)

        XCTAssertEqual(events, ["geo_enter:airport"])
        XCTAssertEqual(monitor.stopCalls.map(\.identifier), [oldRegion.identifier])

        allowed = true
        manager.reconcile(zones: [configured], near: nil, enabled: true)
        let newRegion = try XCTUnwrap(monitor.startCalls.last)
        manager.locationManager(CLLocationManager(), didEnterRegion: oldRegion)
        manager.locationManager(CLLocationManager(), didEnterRegion: newRegion)
        XCTAssertEqual(events, ["geo_enter:airport", "geo_enter:airport"])
    }

    func testChangedRegionIsReplacedAndFailedRegistrationRejectsCallbacks() throws {
        let monitor = FakeRegionMonitor()
        var events: [String] = []
        let manager = CypienGeofenceManager(
            monitor: monitor,
            onEvent: { events.append("\($0):\($1)") }
        )
        manager.reconcile(zones: [zone(id: "airport", radius: 100)], near: nil, enabled: true)
        let oldRegion = try XCTUnwrap(monitor.startCalls.first)

        manager.reconcile(zones: [zone(id: "airport", radius: 200)], near: nil, enabled: true)
        let newRegion = try XCTUnwrap(monitor.startCalls.last)
        manager.locationManager(CLLocationManager(), monitoringDidFailFor: newRegion, withError: TestError())
        manager.locationManager(CLLocationManager(), didEnterRegion: newRegion)

        XCTAssertEqual(monitor.stopCalls.map(\.identifier), [oldRegion.identifier])
        XCTAssertEqual(monitor.startCalls.count, 2)
        XCTAssertTrue(events.isEmpty)
    }

    private func zone(
        id: String,
        radius: Double = 100,
        transitions: Set<CypienGeoTransition> = [.enter, .exit]
    ) -> CypienGeoZone {
        CypienGeoZone(
            zoneId: id,
            name: id,
            latitude: 0,
            longitude: 0,
            radiusMeters: radius,
            transitions: transitions
        )!
    }

    private func region(id: String) -> CLCircularRegion {
        CLCircularRegion(center: CLLocationCoordinate2D(latitude: 0, longitude: 0), radius: 100, identifier: id)
    }
}

private final class FakeRegionMonitor: CypienRegionMonitoring {
    var delegate: CLLocationManagerDelegate?
    var regions: [String: CLRegion] = [:]
    var maximumRegionMonitoringDistance: CLLocationDistance = 1_000
    var startCalls: [CLRegion] = []
    var stopCalls: [CLRegion] = []
    var monitoredRegions: Set<CLRegion> { Set(regions.values) }

    func startMonitoring(for region: CLRegion) {
        startCalls.append(region)
        regions[region.identifier] = region
    }

    func stopMonitoring(for region: CLRegion) {
        stopCalls.append(region)
        regions.removeValue(forKey: region.identifier)
    }
}

private struct TestError: Error {}
