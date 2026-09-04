package io.cypien.sdk.core

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.LocationManager

internal class CypienGeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != "io.cypien.sdk.GEOFENCE") return
        val identifier = intent.data?.getQueryParameter("id") ?: return
        val zoneId = CypienGeoZoneIdentifier.zoneId(identifier) ?: return
        val event = if (intent.getBooleanExtra(LocationManager.KEY_PROXIMITY_ENTERING, false)) {
            "geo_enter"
        } else {
            "geo_exit"
        }
        CypienSDK.track(event, mapOf("zone_id" to zoneId))
    }
}
