package io.cypien.sdk.core

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import java.util.UUID

enum class CypienGeofenceAvailability {
    AVAILABLE,
    DISABLED,
    FINE_LOCATION_PERMISSION_REQUIRED,
    CAPACITY_NOT_CONFIGURED
}

internal interface CypienProximityMonitoring {
    fun add(zone: CypienGeoZone, pendingIntent: PendingIntent): Boolean
    fun remove(pendingIntent: PendingIntent): Boolean
}

private class LocationManagerProximityMonitoring(
    private val manager: LocationManager?
) : CypienProximityMonitoring {
    // The SDK gates registration on permission; revocation is handled below.
    @SuppressLint("MissingPermission")
    override fun add(zone: CypienGeoZone, pendingIntent: PendingIntent): Boolean {
        val manager = manager ?: return false
        return try {
            manager.addProximityAlert(
                zone.latitude,
                zone.longitude,
                zone.radiusMeters.toFloat(),
                -1L,
                pendingIntent
            )
            true
        } catch (_: SecurityException) {
            false
        } catch (_: IllegalArgumentException) {
            false
        }
    }

    // Cleanup must still be attempted after permission revocation.
    @SuppressLint("MissingPermission")
    override fun remove(pendingIntent: PendingIntent): Boolean {
        val manager = manager ?: return false
        return try {
            manager.removeProximityAlert(pendingIntent)
            true
        } catch (_: SecurityException) {
            false
        }
    }
}

/** Owns SDK proximity alerts, transition authorization, and geo transition deduplication. */
internal class CypienGeofenceManager(
    context: Context,
    private val monitoring: CypienProximityMonitoring = LocationManagerProximityMonitoring(
        context.applicationContext.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
    ),
    private val preferences: SharedPreferences = context.applicationContext
        .getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE),
    private val locationAllowed: () -> Boolean = { true },
    private val onEvent: (String, String) -> Unit = { _, _ -> }
) {
    private enum class State { INSIDE, OUTSIDE }

    private val appContext = context.applicationContext
    private var activeZones = mutableMapOf<String, CypienGeoZone>()
    private val states = mutableMapOf<String, State>()

    @Synchronized
    fun reconcile(
        zones: List<CypienGeoZone>,
        near: CypienLocationSnapshot?,
        enabled: Boolean,
        limit: Int
    ) {
        val desired = if (enabled) {
            CypienGeoZoneSelector.select(zones, limit.coerceIn(0, MAX_APP_GEOFENCES), near)
        } else {
            emptyList()
        }
        val desiredById = desired.associateBy(CypienGeoZone::zoneId)
        val retainedZoneIds = mutableSetOf<String>()
        val retained = mutableMapOf<String, CypienGeoZone>()

        for (identifier in registeredIds()) {
            val zoneId = CypienGeoZoneIdentifier.zoneId(identifier)
            val zone = zoneId?.let(desiredById::get)
            if (zone != null && zoneId !in retainedZoneIds && storedSignature(identifier) == signature(zone)) {
                retained[identifier] = zone
                retainedZoneIds += zoneId
            }
        }

        // Invalidate callbacks before removing native registrations.
        activeZones = retained
        states.keys.retainAll(retainedZoneIds)
        var failedRemovals = 0
        val blockedZoneIds = mutableSetOf<String>()
        for (identifier in registeredIds().filterNot(retained::containsKey)) {
            preferences.edit().remove(signatureKey(identifier)).commit()
            if (!removeRegistration(identifier)) {
                failedRemovals++
                CypienGeoZoneIdentifier.zoneId(identifier)?.let(blockedZoneIds::add)
            }
        }

        var availableAdds = (limit.coerceIn(0, MAX_APP_GEOFENCES) - retained.size - failedRemovals)
            .coerceAtLeast(0)
        for (zone in desired) {
            if (zone.zoneId in retainedZoneIds || zone.zoneId in blockedZoneIds || availableAdds == 0) continue
            val identifier = CypienGeoZoneIdentifier.identifier(zone.zoneId, UUID.randomUUID().toString())
            if (monitoring.add(zone, pendingIntent(identifier))) {
                activeZones[identifier] = zone
                retainedZoneIds += zone.zoneId
                persistRegistration(identifier, signature(zone))
                availableAdds--
            }
        }
    }

    @Synchronized
    fun handleTransition(identifier: String, transition: CypienGeoTransition) {
        val zone = activeZones[identifier] ?: return
        if (!locationAllowed() || transition !in zone.transitions) return
        val next = if (transition == CypienGeoTransition.ENTER) State.INSIDE else State.OUTSIDE
        if (states[zone.zoneId] == next) return
        states[zone.zoneId] = next
        onEvent(transition.eventName, zone.zoneId)
    }

    private fun removeRegistration(identifier: String): Boolean {
        if (!monitoring.remove(pendingIntent(identifier))) return false
        val ids = registeredIds() - identifier
        preferences.edit()
            .putStringSet(REGISTERED_IDS_KEY, ids)
            .remove(signatureKey(identifier))
            .commit()
        return true
    }

    private fun persistRegistration(identifier: String, signature: String) {
        preferences.edit()
            .putStringSet(REGISTERED_IDS_KEY, registeredIds() + identifier)
            .putString(signatureKey(identifier), signature)
            .commit()
    }

    private fun registeredIds(): Set<String> =
        preferences.getStringSet(REGISTERED_IDS_KEY, emptySet()).orEmpty().toSet()

    private fun storedSignature(identifier: String): String? =
        preferences.getString(signatureKey(identifier), null)

    private fun signatureKey(identifier: String) = "signature.$identifier"

    private fun signature(zone: CypienGeoZone): String = listOf(
        zone.latitude.toBits(),
        zone.longitude.toBits(),
        zone.radiusMeters.toBits(),
        zone.transitions.map(CypienGeoTransition::name).sorted().joinToString(",")
    ).joinToString("|")

    private fun pendingIntent(identifier: String): PendingIntent {
        val intent = Intent(appContext, CypienGeofenceReceiver::class.java)
            .setAction(ACTION)
            .setData(Uri.parse("cypien://geofence").buildUpon()
                .appendQueryParameter("id", identifier)
                .build())
        // LocationManager must add KEY_PROXIMITY_ENTERING to the explicit intent.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        return PendingIntent.getBroadcast(appContext, 0, intent, flags)
    }

    companion object {
        const val ACTION = "io.cypien.sdk.GEOFENCE"
        const val PREFERENCES_NAME = "io.cypien.sdk.geofence"
        const val REGISTERED_IDS_KEY = "registered_ids"
        const val MAX_APP_GEOFENCES = 100
    }
}
