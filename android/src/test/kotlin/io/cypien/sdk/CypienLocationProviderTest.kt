package io.cypien.sdk

import android.Manifest
import android.app.Application
import android.content.Context
import android.location.Location
import android.location.LocationManager
import io.cypien.sdk.core.CypienLocationPolicy
import io.cypien.sdk.core.CypienLocationPrecision
import io.cypien.sdk.core.CypienLocationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

@RunWith(RobolectricTestRunner::class)
class CypienLocationProviderTest {
    private lateinit var application: Application
    private lateinit var manager: LocationManager

    @Before
    fun setUp() {
        application = RuntimeEnvironment.getApplication()
        shadowOf(application).grantPermissions(
            Manifest.permission.ACCESS_COARSE_LOCATION,
            Manifest.permission.ACCESS_FINE_LOCATION
        )
        manager = application.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        shadowOf(manager).setProviderEnabled(LocationManager.NETWORK_PROVIDER, true)
        shadowOf(manager).setProviderEnabled(LocationManager.GPS_PROVIDER, true)
    }

    @Test
    @Suppress("DEPRECATION")
    fun coarseCaptureUsesNetworkLocationAndKeepsCoarsePrecision() {
        val now = System.currentTimeMillis()
        shadowOf(manager).setLastKnownLocation(
            LocationManager.NETWORK_PROVIDER,
            location(LocationManager.NETWORK_PROVIDER, now - 1_000, 80f)
        )
        shadowOf(manager).setLastKnownLocation(
            LocationManager.GPS_PROVIDER,
            location(LocationManager.GPS_PROVIDER, now, 5f)
        )
        var result: io.cypien.sdk.core.CypienLocationSnapshot? = null

        CypienLocationProvider(application).captureForegroundSnapshot(
            CypienLocationPrecision.COARSE,
            CypienLocationPolicy.STANDARD
        ) { result = it }

        assertNotNull(result)
        assertEquals(CypienLocationPrecision.COARSE, result?.precision)
        assertEquals(80.0, result?.accuracyMeters ?: 0.0, 0.0)
    }

    private fun location(provider: String, time: Long, accuracy: Float) = Location(provider).apply {
        latitude = 41.0082
        longitude = 28.9784
        this.time = time
        this.accuracy = accuracy
    }
}
