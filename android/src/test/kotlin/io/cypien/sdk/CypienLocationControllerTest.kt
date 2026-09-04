package io.cypien.sdk

import io.cypien.sdk.core.CypienLocationController
import io.cypien.sdk.core.CypienLocationPolicy
import io.cypien.sdk.core.CypienLocationPrecision
import io.cypien.sdk.core.CypienLocationProviding
import io.cypien.sdk.core.CypienLocationSnapshot
import io.cypien.sdk.core.CypienTelemetryPolicy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CypienLocationControllerTest {
    @Test
    fun telemetryPolicyRequiresTrackingConsent() {
        assertTrue(CypienTelemetryPolicy.allows(true, true, false, true, true))
        assertFalse(CypienTelemetryPolicy.allows(true, true, false, true, false))
        assertFalse(
            CypienTelemetryPolicy.allows(
                true, true, false, true, true,
                locationPermissionGranted = false,
                requireLocationPermissionForTracking = true
            )
        )
        assertTrue(
            CypienTelemetryPolicy.allows(
                true, true, false, true, true,
                locationPermissionGranted = false
            )
        )
    }

    @Test
    fun requiresEveryGateAndPreservesCoarsePrecision() {
        val provider = FakeLocationProvider()
        var telemetryEnabled = false
        var locationEnabled = true
        var authorized = true
        val controller = CypienLocationController(
            provider = provider,
            telemetryEnabled = { telemetryEnabled },
            locationEnabled = { locationEnabled },
            authorizationGranted = { authorized },
            precisionProvider = { CypienLocationPrecision.COARSE }
        )

        assertFalse(controller.canUseLocation)
        controller.setTrackingConsent(true)
        assertFalse(controller.canUseLocation)
        telemetryEnabled = true
        controller.setLocationConsent(true)
        assertTrue(controller.canUseLocation)
        assertEquals(CypienLocationPrecision.COARSE, controller.precision)

        telemetryEnabled = false
        controller.reconcile()
        assertFalse(controller.canUseLocation)
        assertEquals(2, provider.cancelCount)

        telemetryEnabled = true
        locationEnabled = false
        controller.reconcile()
        authorized = false
        assertEquals(CypienLocationPrecision.UNAVAILABLE, controller.precision)
    }

    @Test
    fun captureUsesOnePolicyAndAllowsRetryAfterFailure() {
        val provider = FakeLocationProvider()
        val policy = CypienLocationPolicy(12, 34.0)
        var accepted: CypienLocationSnapshot? = null
        val controller = enabledController(provider, policy) { accepted = it }

        controller.captureForegroundSnapshot()
        controller.captureForegroundSnapshot()
        assertEquals(1, provider.captureCount)
        assertEquals(policy, provider.lastPolicy)
        assertEquals(CypienLocationPrecision.FINE, provider.lastPrecision)

        provider.complete(null)
        controller.captureForegroundSnapshot()
        assertEquals(2, provider.captureCount)
        provider.complete(snapshot())
        assertTrue(accepted != null)
    }

    @Test
    fun revocationCancelsClearsAndRejectsLateCallback() {
        val provider = FakeLocationProvider()
        val controller = enabledController(provider)
        controller.captureForegroundSnapshot()

        controller.setLocationConsent(false)
        assertTrue(provider.cancelCount >= 1)

        provider.complete(snapshot())
        controller.setLocationConsent(true)
        assertNull(controller.currentSnapshot())
    }

    @Test
    fun osAuthorizationRevocationCancelsAndClearsLocation() {
        val provider = FakeLocationProvider()
        var authorized = true
        val controller = CypienLocationController(
            provider = provider,
            telemetryEnabled = { true },
            locationEnabled = { true },
            authorizationGranted = { authorized },
            precisionProvider = { CypienLocationPrecision.FINE }
        )
        controller.setTrackingConsent(true)
        controller.setLocationConsent(true)
        controller.captureForegroundSnapshot()

        authorized = false
        controller.reconcile()
        assertTrue(provider.cancelCount >= 1)

        provider.complete(snapshot())
        authorized = true
        assertNull(controller.currentSnapshot())
    }

    private fun enabledController(
        provider: FakeLocationProvider,
        policy: CypienLocationPolicy = CypienLocationPolicy.STANDARD,
        onSnapshotAccepted: (CypienLocationSnapshot) -> Unit = {}
    ) = CypienLocationController(
        provider = provider,
        policy = policy,
        telemetryEnabled = { true },
        locationEnabled = { true },
        authorizationGranted = { true },
        precisionProvider = { CypienLocationPrecision.FINE },
        onSnapshotAccepted = onSnapshotAccepted
    ).also {
        it.setTrackingConsent(true)
        it.setLocationConsent(true)
    }

    private fun snapshot() = CypienLocationSnapshot(
        latitude = 41.0082,
        longitude = 28.9784,
        accuracyMeters = 20.0,
        capturedAt = System.currentTimeMillis(),
        precision = CypienLocationPrecision.FINE
    )
}

private class FakeLocationProvider : CypienLocationProviding {
    var cached: CypienLocationSnapshot? = null
    var pendingCompletion: ((CypienLocationSnapshot?) -> Unit)? = null
    var captureCount = 0
    var cancelCount = 0
    var lastPolicy: CypienLocationPolicy? = null
    var lastPrecision: CypienLocationPrecision? = null

    override fun currentSnapshot(policy: CypienLocationPolicy) = cached

    override fun captureForegroundSnapshot(
        precision: CypienLocationPrecision,
        policy: CypienLocationPolicy,
        completion: (CypienLocationSnapshot?) -> Unit
    ) {
        captureCount++
        lastPrecision = precision
        lastPolicy = policy
        pendingCompletion = completion
    }

    override fun cancelAndClear() {
        cancelCount++
        cached = null
    }

    fun complete(snapshot: CypienLocationSnapshot?) {
        cached = snapshot
        val completion = pendingCompletion
        pendingCompletion = null
        completion?.invoke(snapshot)
    }
}
