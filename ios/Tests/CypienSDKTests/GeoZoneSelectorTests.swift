import XCTest
@testable import CypienSDK

final class GeoZoneSelectorTests: XCTestCase {
    func testSelectsValidZonesWithinIOSLimitByPriorityAndDistance() {
        let zones = [
            zone(id: "near", latitude: 0, longitude: 0, priority: 50),
            zone(id: "far", latitude: 0, longitude: 1, priority: 50),
            zone(id: "disabled", enabled: false)
        ] + (0..<20).map { zone(id: "low-\($0)", priority: 10) }
        let location = CypienLocationSnapshot(
            latitude: 0,
            longitude: 0,
            accuracyMeters: 10,
            capturedAt: Date(),
            precision: .fine
        )

        let selected = CypienGeoZoneSelector.select(zones: zones, near: location)

        XCTAssertEqual(selected.count, CypienGeoZoneSelector.maxMonitoredRegions)
        XCTAssertEqual(selected.prefix(2).map(\.zoneId), ["near", "far"])
        XCTAssertFalse(selected.contains { $0.zoneId == "disabled" })
        XCTAssertTrue(CypienGeoZoneSelector.select(zones: zones, limit: 0).isEmpty)
    }

    func testSDKRegionIdentifiersCannotClaimHostRegions() {
        let sdkIdentifier = CypienGeoZoneIdentifier.identifier(for: "airport", generation: "1")

        XCTAssertTrue(CypienGeoZoneIdentifier.isOwned(sdkIdentifier))
        XCTAssertFalse(CypienGeoZoneIdentifier.isOwned("host.checkout"))
        XCTAssertEqual(CypienGeoZoneIdentifier.zoneId(from: sdkIdentifier), "airport")
        XCTAssertNil(CypienGeoZoneIdentifier.zoneId(from: "host.checkout"))
    }

    private func zone(
        id: String,
        latitude: Double = 0,
        longitude: Double = 0,
        radiusMeters: Double = 100,
        priority: Int = 0,
        enabled: Bool = true
    ) -> CypienGeoZone {
        CypienGeoZone(
            zoneId: id,
            name: id,
            latitude: latitude,
            longitude: longitude,
            radiusMeters: radiusMeters,
            priority: priority,
            enabled: enabled
        )!
    }
}
