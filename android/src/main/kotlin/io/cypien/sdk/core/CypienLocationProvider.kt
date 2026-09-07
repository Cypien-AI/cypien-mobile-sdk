package io.cypien.sdk.core

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper

/** One-shot foreground location provider. Authorization is owned by the host app. */
internal class CypienLocationProvider(context: Context) : CypienLocationProviding {
    private val locationManager = context.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
    private val handler = Handler(Looper.getMainLooper())
    private var pendingCompletion: ((CypienLocationSnapshot?) -> Unit)? = null
    private var activeListener: LocationListener? = null
    private var timeout: Runnable? = null
    private var pendingMaxAgeMillis = 0L
    private var pendingMaxAccuracyMeters = 0.0
    private var cached: CypienLocationSnapshot? = null

    @Synchronized
    override fun currentSnapshot(policy: CypienLocationPolicy): CypienLocationSnapshot? {
        val snapshot = cached ?: return null
        return snapshot.takeIf {
            it.isValid(System.currentTimeMillis(), policy.maxAgeMillis, policy.maxAccuracyMeters)
        } ?: run {
            cached = null
            null
        }
    }

    @Synchronized
    override fun captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: (CypienLocationSnapshot?) -> Unit
    ) {
        if (pendingCompletion != null) return

        currentSnapshot(policy)?.let {
            completion(it)
            return
        }

        val lastKnown = findLastKnownLocation(precision)
            ?.let { snapshot(it, precision) }
            ?.takeIf { it.isValid(System.currentTimeMillis(), policy.maxAgeMillis, policy.maxAccuracyMeters) }
        if (lastKnown != null) {
            cached = lastKnown
            completion(lastKnown)
            return
        }

        cached = null
        val provider = chooseProvider(precision)
        if (provider == null) {
            completion(null)
            return
        }

        val requestGeneration = ++generation
        val listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                finish(requestGeneration, snapshot(location, precision))
            }

            override fun onProviderEnabled(provider: String) = Unit
            override fun onProviderDisabled(provider: String) { finish(requestGeneration, null) }
            @Suppress("DEPRECATION")
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) = Unit
        }
        pendingMaxAgeMillis = policy.maxAgeMillis
        pendingMaxAccuracyMeters = policy.maxAccuracyMeters
        pendingCompletion = completion
        activeListener = listener
        timeout = Runnable { finish(requestGeneration, null) }.also { handler.postDelayed(it, REQUEST_TIMEOUT_MS) }

        try {
            if (!requestSingleUpdate(provider, listener)) finish(requestGeneration, null)
        } catch (_: SecurityException) {
            finish(requestGeneration, null)
        } catch (_: IllegalArgumentException) {
            finish(requestGeneration, null)
        }
    }

    @Synchronized
    override fun cancelAndClear() {
        generation++
        cancelActiveRequest()
        pendingCompletion = null
        cached = null
    }

    @SuppressLint("MissingPermission")
    private fun findLastKnownLocation(precision: CypienLocationPrecision): Location? {
        val manager = locationManager ?: return null
        return try {
            manager.getProviders(true)
                .filter { precision != CypienLocationPrecision.COARSE || it == LocationManager.NETWORK_PROVIDER }
                .mapNotNull { manager.getLastKnownLocation(it) }
                .maxByOrNull(Location::getTime)
        } catch (_: SecurityException) {
            null
        }
    }

    private fun chooseProvider(precision: CypienLocationPrecision): String? {
        val providers = try { locationManager?.getProviders(true).orEmpty() } catch (_: SecurityException) { emptyList() }
        val preferred = if (precision == CypienLocationPrecision.COARSE) {
            listOf(LocationManager.NETWORK_PROVIDER, LocationManager.GPS_PROVIDER)
        } else {
            listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        }
        return preferred.firstOrNull { providers.contains(it) }
    }

    @Suppress("DEPRECATION")
    @SuppressLint("MissingPermission")
    private fun requestSingleUpdate(provider: String, listener: LocationListener): Boolean {
        val manager = locationManager ?: return false
        manager.requestSingleUpdate(provider, listener, Looper.getMainLooper())
        return true
    }

    private fun snapshot(location: Location, precision: CypienLocationPrecision): CypienLocationSnapshot? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !location.hasAccuracy()) return null
        return CypienLocationSnapshot(
            latitude = location.latitude,
            longitude = location.longitude,
            accuracyMeters = location.accuracy.toDouble(),
            capturedAt = location.time,
            precision = precision
        )
    }

    @Synchronized
    private fun finish(requestGeneration: Long, snapshot: CypienLocationSnapshot?) {
        if (requestGeneration != generation) return
        val completion = pendingCompletion ?: return
        cancelActiveRequest()
        pendingCompletion = null
        cached = snapshot?.takeIf {
            it.isValid(System.currentTimeMillis(), pendingMaxAgeMillis, pendingMaxAccuracyMeters)
        }
        completion(cached)
    }

    // Cleanup must still be attempted after permission revocation.
    @SuppressLint("MissingPermission")
    private fun cancelActiveRequest() {
        activeListener?.let { listener ->
            try { locationManager?.removeUpdates(listener) } catch (_: SecurityException) { }
        }
        timeout?.let(handler::removeCallbacks)
        timeout = null
        activeListener = null
    }

    private companion object {
        const val REQUEST_TIMEOUT_MS = 10_000L
    }

    private var generation = 0L
}
