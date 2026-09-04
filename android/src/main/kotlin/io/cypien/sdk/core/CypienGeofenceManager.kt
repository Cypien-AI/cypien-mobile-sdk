package io.cypien.sdk.core

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.location.LocationManager
import android.net.Uri
import android.os.Build

/** Registers SDK proximity alerts and removes only persisted SDK-owned alerts. */
internal class CypienGeofenceManager(
    context: Context,
    private val locationManager: LocationManager? = context.applicationContext
        .getSystemService(Context.LOCATION_SERVICE) as? LocationManager,
    private val preferences: SharedPreferences = context.applicationContext
        .getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)
) {
    private val appContext = context.applicationContext

    fun reconcile(
        zones: List<CypienGeoZone>,
        near: CypienLocationSnapshot?,
        enabled: Boolean
    ) {
        val previous = preferences.getStringSet(REGISTERED_IDS_KEY, emptySet()).orEmpty().toSet()
        previous.filter { CypienGeoZoneIdentifier.isOwned(it) }.forEach(::remove)
        preferences.edit().remove(REGISTERED_IDS_KEY).apply()
        if (!enabled) return
        val manager = locationManager ?: return

        val registered = linkedSetOf<String>()
        CypienGeoZoneSelector.select(zones, near = near).forEach { zone ->
            val radius = zone.radiusMeters ?: return@forEach
            if (!radius.isFinite() || radius <= 0.0 || radius > Float.MAX_VALUE) return@forEach
            val identifier = CypienGeoZoneIdentifier.identifier(zone.zoneId)
            try {
                manager.addProximityAlert(
                    zone.latitude!!,
                    zone.longitude!!,
                    radius.toFloat(),
                    -1L,
                    pendingIntent(identifier)
                )
                registered += identifier
            } catch (_: SecurityException) {
                // Permission can be revoked between the controller gate and registration.
            } catch (_: IllegalArgumentException) {
                // The platform rejected an invalid provider or radius.
            }
        }
        preferences.edit().putStringSet(REGISTERED_IDS_KEY, registered).apply()
    }

    private fun remove(identifier: String) {
        try {
            locationManager?.removeProximityAlert(pendingIntent(identifier))
        } catch (_: SecurityException) {
            // Removing an SDK-owned alert must not affect host geofences.
        }
    }

    private fun pendingIntent(identifier: String): PendingIntent {
        val intent = Intent(appContext, CypienGeofenceReceiver::class.java)
            .setAction(ACTION)
            .setData(Uri.parse("cypien://geofence").buildUpon()
                .appendQueryParameter("id", identifier)
                .build())
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        return PendingIntent.getBroadcast(appContext, 0, intent, flags)
    }

    private companion object {
        const val ACTION = "io.cypien.sdk.GEOFENCE"
        const val PREFERENCES_NAME = "io.cypien.sdk.geofence"
        const val REGISTERED_IDS_KEY = "registered_ids"
    }
}
