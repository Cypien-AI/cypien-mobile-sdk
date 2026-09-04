package io.cypien.sdk.core

import android.Manifest
import android.app.Application
import android.content.pm.PackageManager
import android.os.Build

/** Effective OS-provided location precision. The SDK never upgrades this value. */
enum class CypienLocationPrecision {
    FINE,
    COARSE,
    UNAVAILABLE
}

internal data class CypienLocationPolicy(
    val maxAgeMillis: Long,
    val maxAccuracyMeters: Double
) {
    companion object {
        val STANDARD = CypienLocationPolicy(15 * 60 * 1000L, 500.0)
    }
}

internal interface CypienLocationProviding {
    fun currentSnapshot(policy: CypienLocationPolicy): CypienLocationSnapshot?
    fun captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: (CypienLocationSnapshot?) -> Unit
    )
    fun cancelAndClear()
}

internal class CypienLocationController(
    provider: CypienLocationProviding? = null,
    private val policy: CypienLocationPolicy = CypienLocationPolicy.STANDARD,
    private val telemetryEnabled: () -> Boolean,
    private val locationEnabled: () -> Boolean,
    private val authorizationGranted: () -> Boolean,
    private val precisionProvider: () -> CypienLocationPrecision,
    private val onSnapshotAccepted: (CypienLocationSnapshot) -> Unit = {}
) {
    private var provider = provider
    private var generation = 0L
    private var requestInFlight = false

    @Volatile var trackingConsentGranted = false
        private set
    @Volatile private var locationConsentGranted = false

    val canUseLocation: Boolean
        get() = telemetryEnabled() && locationConsentGranted &&
            locationEnabled() && authorizationGranted()

    val precision: CypienLocationPrecision
        get() = if (authorizationGranted()) precisionProvider() else CypienLocationPrecision.UNAVAILABLE

    @Synchronized
    fun installProvider(provider: CypienLocationProviding) {
        this.provider?.cancelAndClear()
        this.provider = provider
        reconcile()
    }

    @Synchronized
    fun setTrackingConsent(granted: Boolean) {
        trackingConsentGranted = granted
        reconcile()
    }

    @Synchronized
    fun setLocationConsent(granted: Boolean) {
        locationConsentGranted = granted
        reconcile()
    }

    @Synchronized
    fun currentSnapshot(): CypienLocationSnapshot? {
        if (!canUseLocation) {
            invalidate()
            return null
        }
        return provider?.currentSnapshot(policy)
    }

    @Synchronized
    fun captureForegroundSnapshot() {
        if (!canUseLocation || precision == CypienLocationPrecision.UNAVAILABLE) {
            invalidate()
            return
        }
        if (requestInFlight) return

        val activeProvider = provider ?: return
        requestInFlight = true
        val requestGeneration = generation
        activeProvider.captureForegroundSnapshot(precision, policy) { snapshot ->
            synchronized(this) {
                if (requestGeneration != generation) {
                    activeProvider.cancelAndClear()
                    return@synchronized
                }
                requestInFlight = false
                if (!canUseLocation) {
                    invalidate()
                    return@synchronized
                }
                snapshot?.let(onSnapshotAccepted)
            }
        }
    }

    @Synchronized
    fun reconcile() {
        if (!canUseLocation) invalidate()
    }

    private fun invalidate() {
        generation++
        requestInFlight = false
        provider?.cancelAndClear()
    }
}

internal object CypienLocationAuthorization {
    fun isGranted(application: Application?): Boolean =
        precision(application) != CypienLocationPrecision.UNAVAILABLE

    fun precision(application: Application?): CypienLocationPrecision = when {
        hasPermission(application, Manifest.permission.ACCESS_FINE_LOCATION) -> CypienLocationPrecision.FINE
        hasPermission(application, Manifest.permission.ACCESS_COARSE_LOCATION) -> CypienLocationPrecision.COARSE
        else -> CypienLocationPrecision.UNAVAILABLE
    }

    private fun hasPermission(application: Application?, permission: String): Boolean {
        val app = application ?: return false
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            app.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
        } else {
            app.packageManager.checkPermission(permission, app.packageName) == PackageManager.PERMISSION_GRANTED
        }
    }
}
