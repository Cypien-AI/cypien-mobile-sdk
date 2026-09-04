import Foundation

internal enum CypienGeoZoneSelector {
    static let maxMonitoredRegions = 20

    static func select(
        zones: [CypienGeoZone],
        limit: Int = maxMonitoredRegions,
        near location: CypienLocationSnapshot? = nil
    ) -> [CypienGeoZone] {
        guard limit > 0 else { return [] }

        let reference = location.flatMap { isValidLocation($0) ? $0 : nil }
        return zones
            .filter(isSelectable)
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority {
                    return lhs.priority > rhs.priority
                }
                if let reference {
                    let lhsDistance = distance(from: lhs, to: reference)
                    let rhsDistance = distance(from: rhs, to: reference)
                    if lhsDistance != rhsDistance {
                        return lhsDistance < rhsDistance
                    }
                }
                return lhs.zoneId < rhs.zoneId
            }
            .prefix(limit)
            .map { $0 }
    }

    private static func isSelectable(_ zone: CypienGeoZone) -> Bool {
        guard zone.enabled,
              zone.type.caseInsensitiveCompare("circle") == .orderedSame,
              let latitude = zone.latitude,
              let longitude = zone.longitude,
              let radius = zone.radiusMeters else { return false }
        return !zone.zoneId.isEmpty && latitude.isFinite && (-90...90).contains(latitude) &&
            longitude.isFinite && (-180...180).contains(longitude) &&
            radius.isFinite && radius > 0
    }

    private static func isValidLocation(_ location: CypienLocationSnapshot) -> Bool {
        location.latitude.isFinite && (-90...90).contains(location.latitude) &&
            location.longitude.isFinite && (-180...180).contains(location.longitude)
    }

    private static func distance(from zone: CypienGeoZone, to location: CypienLocationSnapshot) -> Double {
        let latitude = zone.latitude! * .pi / 180
        let longitude = zone.longitude! * .pi / 180
        let locationLatitude = location.latitude * .pi / 180
        let locationLongitude = location.longitude * .pi / 180
        let latitudeDelta = locationLatitude - latitude
        let longitudeDelta = locationLongitude - longitude
        let sine = sin(latitudeDelta / 2) * sin(latitudeDelta / 2) +
            cos(latitude) * cos(locationLatitude) *
            sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return 2 * 6_371_000 * atan2(sqrt(min(1, sine)), sqrt(max(0, 1 - sine)))
    }
}

internal enum CypienGeoZoneIdentifier {
    static let prefix = "cypien.geo."

    static func identifier(for zoneId: String) -> String {
        prefix + zoneId
    }

    static func isOwned(_ identifier: String) -> Bool {
        identifier.hasPrefix(prefix)
    }

    static func zoneId(from identifier: String) -> String? {
        guard isOwned(identifier) else { return nil }
        return String(identifier.dropFirst(prefix.count))
    }
}
