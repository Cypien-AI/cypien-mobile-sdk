package io.cypien.sdk

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.emitters.DurableEventQueue
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.emitters.RetryPolicy
import io.cypien.sdk.storage.StorageProvider
import java.net.URL
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class DurableEventQueueTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()

    @Test
    fun queueRecoversCanonicalEventsAfterRestart() {
        val storage = StorageProvider(context)
        val queue = DurableEventQueue(storage.prefs)
        queue.clear()
        queue.append(listOf(event("evt-1")))

        val restarted = DurableEventQueue(storage.prefs)
        assertEquals("evt-1", restarted.events.first()["event_id"])
        assertEquals(1, restarted.count)
        queue.clear()
    }

    @Test
    fun queueHasOneSameProcessOwner() {
        val storage = StorageProvider(context)
        val first = DurableEventQueue.shared(storage.prefs)
        val second = DurableEventQueue.shared(storage.prefs)
        first.clear()

        first.append(listOf(event("evt-1")))

        assertSame(first, second)
        assertEquals(listOf("evt-1"), second.events.map { it["event_id"] })
        first.clear()
    }

    @Test
    fun queueExpiresEntriesAndEvictsOldestAtCapacity() {
        val storage = StorageProvider(context)
        var current = 1_700_000_000_000L
        val queue = DurableEventQueue(storage.prefs) { current }
        queue.clear()
        queue.append((0..DurableEventQueue.MAX_EVENTS).map { event("evt-$it") })

        assertEquals(DurableEventQueue.MAX_EVENTS, queue.count)
        assertEquals(1, queue.evictionCount)
        assertEquals("evt-1", queue.events.first()["event_id"])

        current += DurableEventQueue.MAX_AGE_MS + 1
        assertTrue(DurableEventQueue(storage.prefs) { current }.events.isEmpty())
        queue.clear()
    }

    @Test
    fun batchIsBoundedByCountAndBytes() {
        val storage = StorageProvider(context)
        val queue = DurableEventQueue(storage.prefs)
        queue.clear()
        queue.append((0 until 60).map { event("evt-$it") })

        assertEquals(50, queue.batch { it.size * 100 }.size)
        assertEquals(2, queue.batch(maxEvents = 50, maxBytes = 256) { it.size * 100 }.size)
        queue.clear()
    }

    @Test
    fun partialResponseRemovesTerminalOutcomesAndRetainsRetryable() {
        val storage = StorageProvider(context)
        val queue = DurableEventQueue(storage.prefs)
        queue.clear()
        val emitter = Emitter(
            context,
            CypienConfig(workspaceId = "queue-tests", endpointURL = URL("https://example.test/collect")),
            queue
        )
        val events = listOf(
            event("evt-accepted") + ("internal_only" to true),
            event("evt-retryable")
        )
        events.forEach(emitter::enqueue)
        assertEquals(
            setOf("event_id", "event_name", "occurred_at", "session_id", "anonymous_id", "platform", "app_version", "app_build", "os_version", "device_model", "sdk_version", "properties"),
            queue.events.first().keys
        )
        val body = emitter.buildBodyJson(events)
        val response = JSONObject().apply {
            put("batchId", body.getString("batchId"))
            put("accepted", 1)
            put("duplicate", 0)
            put("rejected", 0)
            put("retryable", 1)
            put("results", JSONArray().apply {
                put(JSONObject().put("eventId", "evt-accepted").put("status", "accepted"))
                put(JSONObject().put("eventId", "evt-retryable").put("status", "retryable"))
            })
            put("serverTimeMicros", "1")
        }

        assertTrue(emitter.applyResponse(response.toString(), events, body.getString("batchId")))
        assertEquals(1, emitter.queuedEventCount())
        queue.clear()
    }

    @Test
    fun retryPolicyCapsJitteredBackoff() {
        assertEquals(1_000L, RetryPolicy.delayMillis(1, 0.5))
        assertEquals(RetryPolicy.MAX_DELAY_MS, RetryPolicy.delayMillis(10, 1.0))
    }

    private fun event(id: String): Map<String, Any> = mapOf(
        "event_id" to id,
        "event_name" to "custom_event",
        "occurred_at" to "2026-09-03T00:00:00.000Z",
        "session_id" to "session-1",
        "anonymous_id" to "anon-1",
        "platform" to "android",
        "app_version" to "1.0",
        "app_build" to "1",
        "sdk_version" to "1.0",
        "properties" to mapOf("plan" to "pro")
    )
}
