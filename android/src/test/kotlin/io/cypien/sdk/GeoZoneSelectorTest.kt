package io.cypien.sdk

import io.cypien.sdk.core.CypienGeoZone
import io.cypien.sdk.core.CypienGeoZoneIdentifier
import io.cypien.sdk.core.CypienGeoZoneSelector
import io.cypien.sdk.core.CypienLocationPrecision
import io.cypien.sdk.core.CypienLocationSnapshot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GeoZoneSelectorTest {
    @Test
    fun selectsValidZonesWithinAndroidLimitByPriorityAndDistance() {
        val zones = listOf(
            zone("near", latitude = 0.0, longitude = 0.0, priority = 50),
            zone("far", latitude = 0.0, longitude = 1.0, priority = 50),
            zone("disabled", enabled = false),
            zone("polygon", type = "polygon"),
            zone("missing-radius", radiusMeters = null)
        ) + (0 until 100).map { zone("low-$it", priority = 10) }
        val location = CypienLocationSnapshot(
            latitude = 0.0,
            longitude = 0.0,
            accuracyMeters = 10.0,
            capturedAt = 0L,
            precision = CypienLocationPrecision.FINE
        )

        val selected = CypienGeoZoneSelector.select(zones, near = location)

        assertEquals(CypienGeoZoneSelector.MAX_MONITORED_REGIONS, selected.size)
        assertEquals(listOf("near", "far"), selected.take(2).map { it.zoneId })
        assertFalse(selected.any { it.zoneId in setOf("disabled", "polygon", "missing-radius") })
        assertTrue(CypienGeoZoneSelector.select(zones, limit = 0).isEmpty())
    }

    @Test
    fun sdkRegionIdentifiersCannotClaimHostRegions() {
        val sdkIdentifier = CypienGeoZoneIdentifier.identifier("airport")

        assertTrue(CypienGeoZoneIdentifier.isOwned(sdkIdentifier))
        assertFalse(CypienGeoZoneIdentifier.isOwned("host.checkout"))
        assertEquals("airport", CypienGeoZoneIdentifier.zoneId(sdkIdentifier))
        assertEquals(null, CypienGeoZoneIdentifier.zoneId("host.checkout"))
    }

    private fun zone(
        id: String,
        latitude: Double? = 0.0,
        longitude: Double? = 0.0,
        radiusMeters: Double? = 100.0,
        priority: Int = 0,
        type: String = "circle",
        enabled: Boolean = true
    ) = CypienGeoZone(id, id, type, latitude, longitude, radiusMeters, priority, enabled = enabled)
}
