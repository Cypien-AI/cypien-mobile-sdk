package io.cypien.sdk.core

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.location.LocationManager

internal class CypienGeofenceReceiver(
    private val onTransition: (String, CypienGeoTransition) -> Unit = CypienSDK::handleGeofenceTransition
) : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != CypienGeofenceManager.ACTION) return
        val identifier = intent.data?.getQueryParameter("id") ?: return
        if (!CypienGeoZoneIdentifier.isOwned(identifier)) return
        if (!intent.hasExtra(LocationManager.KEY_PROXIMITY_ENTERING)) return
        val transition = if (intent.getBooleanExtra(LocationManager.KEY_PROXIMITY_ENTERING, false)) {
            CypienGeoTransition.ENTER
        } else {
            CypienGeoTransition.EXIT
        }
        onTransition(identifier, transition)
    }
}
