package io.cypien.sdk.core

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

internal object CypienGeoZoneSelector {
    const val MAX_MONITORED_REGIONS = 100

    fun select(
        zones: List<CypienGeoZone>,
        limit: Int = MAX_MONITORED_REGIONS,
        near: CypienLocationSnapshot? = null
    ): List<CypienGeoZone> {
        if (limit <= 0) return emptyList()

        val reference = near?.takeIf(::isValidLocation)
        return zones
            .asSequence()
            .filter(::isSelectable)
            .sortedWith(Comparator { lhs, rhs ->
                if (lhs.priority != rhs.priority) {
                    return@Comparator rhs.priority.compareTo(lhs.priority)
                }
                if (reference != null) {
                    val distanceComparison = distance(lhs, reference).compareTo(distance(rhs, reference))
                    if (distanceComparison != 0) return@Comparator distanceComparison
                }
                lhs.zoneId.compareTo(rhs.zoneId)
            })
            .take(limit)
            .toList()
    }

    private fun isSelectable(zone: CypienGeoZone): Boolean {
        val latitude = zone.latitude ?: return false
        val longitude = zone.longitude ?: return false
        val radius = zone.radiusMeters ?: return false
        return zone.zoneId.isNotEmpty() && zone.enabled && zone.type.equals("circle", ignoreCase = true) &&
            latitude.isFinite() && latitude in -90.0..90.0 &&
            longitude.isFinite() && longitude in -180.0..180.0 &&
            radius.isFinite() && radius > 0.0
    }

    private fun isValidLocation(location: CypienLocationSnapshot): Boolean =
        location.latitude.isFinite() && location.latitude in -90.0..90.0 &&
            location.longitude.isFinite() && location.longitude in -180.0..180.0

    private fun distance(zone: CypienGeoZone, location: CypienLocationSnapshot): Double {
        val latitude = Math.toRadians(zone.latitude!!)
        val longitude = Math.toRadians(zone.longitude!!)
        val locationLatitude = Math.toRadians(location.latitude)
        val locationLongitude = Math.toRadians(location.longitude)
        val latitudeDelta = locationLatitude - latitude
        val longitudeDelta = locationLongitude - longitude
        val sine = sin(latitudeDelta / 2) * sin(latitudeDelta / 2) +
            cos(latitude) * cos(locationLatitude) *
            sin(longitudeDelta / 2) * sin(longitudeDelta / 2)
        return 2 * 6_371_000 * atan2(sqrt(min(1.0, sine)), sqrt(max(0.0, 1.0 - sine)))
    }
}

internal object CypienGeoZoneIdentifier {
    const val PREFIX = "cypien.geo."

    fun identifier(zoneId: String): String = PREFIX + zoneId

    fun isOwned(identifier: String): Boolean = identifier.startsWith(PREFIX)

    fun zoneId(identifier: String): String? =
        identifier.takeIf(::isOwned)?.removePrefix(PREFIX)?.takeIf { it.isNotEmpty() }
}
