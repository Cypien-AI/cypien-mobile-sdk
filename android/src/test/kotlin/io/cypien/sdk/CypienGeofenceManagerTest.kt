package io.cypien.sdk

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienGeoTransition
import io.cypien.sdk.core.CypienGeoZone
import io.cypien.sdk.core.CypienGeofenceManager
import io.cypien.sdk.core.CypienGeofenceReceiver
import io.cypien.sdk.core.CypienProximityMonitoring
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.UUID

@RunWith(RobolectricTestRunner::class)
class CypienGeofenceManagerTest {
    private lateinit var context: Context
    private lateinit var monitoring: FakeProximityMonitoring
    private lateinit var preferencesName: String

    @Before
    fun setUp() {
        context = ApplicationProvider.getApplicationContext()
        monitoring = FakeProximityMonitoring()
        preferencesName = "geofence-${UUID.randomUUID()}"
    }

    @Test
    fun unchangedReconcileUsesOnlyAllocatedCapacityAndPersistsSuccesses() {
        val manager = manager()
        val zones = listOf(zone("one", priority = 2), zone("two", priority = 1))

        manager.reconcile(zones, near = null, enabled = true, limit = 1)
        manager.reconcile(zones, near = null, enabled = true, limit = 1)

        assertEquals(1, monitoring.added.size)
        assertTrue(monitoring.removed.isEmpty())
        assertEquals(1, registeredIds().size)
    }

    @Test
    fun transitionsAreFilteredDeduplicatedAndStaleCallbacksAreRejected() {
        var allowed = true
        val events = mutableListOf<String>()
        val manager = manager(locationAllowed = { allowed }) { event, zoneId -> events += "$event:$zoneId" }
        val configured = zone("airport", transitions = setOf(CypienGeoTransition.ENTER))
        manager.reconcile(listOf(configured), null, enabled = true, limit = 1)
        val oldIdentifier = registeredIds().single()

        manager.handleTransition(oldIdentifier, CypienGeoTransition.ENTER)
        manager.handleTransition(oldIdentifier, CypienGeoTransition.ENTER)
        manager.handleTransition(oldIdentifier, CypienGeoTransition.EXIT)
        allowed = false
        monitoring.removeSucceeds = false
        manager.reconcile(listOf(configured), null, enabled = false, limit = 1)
        manager.handleTransition(oldIdentifier, CypienGeoTransition.ENTER)

        assertEquals(listOf("geo_enter:airport"), events)

        allowed = true
        manager.reconcile(listOf(configured), null, enabled = true, limit = 1)
        manager.handleTransition(oldIdentifier, CypienGeoTransition.ENTER)
        assertEquals(1, monitoring.added.size)

        monitoring.removeSucceeds = true
        manager.reconcile(listOf(configured), null, enabled = true, limit = 1)
        val newIdentifier = registeredIds().single()
        assertNotEquals(oldIdentifier, newIdentifier)
        manager.handleTransition(oldIdentifier, CypienGeoTransition.ENTER)
        manager.handleTransition(newIdentifier, CypienGeoTransition.ENTER)
        assertEquals(listOf("geo_enter:airport", "geo_enter:airport"), events)
    }

    @Test
    fun changedAndFailedRegistrationsKeepDurableOwnershipCorrect() {
        val manager = manager()
        manager.reconcile(listOf(zone("airport", radius = 100.0)), null, enabled = true, limit = 1)
        val oldIdentifier = registeredIds().single()

        manager.reconcile(listOf(zone("airport", radius = 200.0)), null, enabled = true, limit = 1)
        assertEquals(2, monitoring.added.size)
        assertEquals(1, monitoring.removed.size)
        assertFalse(oldIdentifier in registeredIds())

        monitoring.addSucceeds = false
        manager.reconcile(listOf(zone("failed", priority = 2)), null, enabled = true, limit = 1)
        assertTrue(registeredIds().isEmpty())
    }

    @Test
    fun receiverRoutesOnlyOwnedGeofenceTransitions() {
        val received = mutableListOf<Pair<String, CypienGeoTransition>>()
        val receiver = CypienGeofenceReceiver { identifier, transition -> received += identifier to transition }
        val identifier = "cypien.geo.1.airport"
        val intent = Intent(CypienGeofenceManager.ACTION)
            .setData(Uri.parse("cypien://geofence?id=$identifier"))
            .putExtra(LocationManager.KEY_PROXIMITY_ENTERING, true)

        receiver.onReceive(context, intent)
        receiver.onReceive(context, Intent("wrong.action").setData(intent.data))
        receiver.onReceive(context, Intent(CypienGeofenceManager.ACTION).setData(intent.data))

        assertEquals(listOf(identifier to CypienGeoTransition.ENTER), received)
    }

    private fun manager(
        locationAllowed: () -> Boolean = { true },
        onEvent: (String, String) -> Unit = { _, _ -> }
    ) = CypienGeofenceManager(
        context = context,
        monitoring = monitoring,
        preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE),
        locationAllowed = locationAllowed,
        onEvent = onEvent
    )

    private fun registeredIds(): Set<String> = context
        .getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
        .getStringSet(CypienGeofenceManager.REGISTERED_IDS_KEY, emptySet())
        .orEmpty()

    private fun zone(
        id: String,
        radius: Double = 100.0,
        priority: Int = 0,
        transitions: Set<CypienGeoTransition> = setOf(CypienGeoTransition.ENTER, CypienGeoTransition.EXIT)
    ) = CypienGeoZone(id, id, 0.0, 0.0, radius, priority, transitions)
}

private class FakeProximityMonitoring : CypienProximityMonitoring {
    var addSucceeds = true
    var removeSucceeds = true
    val added = mutableListOf<CypienGeoZone>()
    val removed = mutableListOf<PendingIntent>()

    override fun add(zone: CypienGeoZone, pendingIntent: PendingIntent): Boolean {
        added += zone
        return addSucceeds
    }

    override fun remove(pendingIntent: PendingIntent): Boolean {
        removed += pendingIntent
        return removeSucceeds
    }
}
