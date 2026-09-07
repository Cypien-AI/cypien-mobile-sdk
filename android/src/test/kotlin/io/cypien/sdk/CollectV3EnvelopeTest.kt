package io.cypien.sdk

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.emitters.Emitter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class CollectV3EnvelopeTest {
    @Test
    fun emitterBuildsCanonicalCollectV3Envelope() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val emitter = Emitter(
            context,
            CypienConfig(workspaceId = "42")
        )
        val body = emitter.buildBodyJson(listOf(mapOf(
            "event" to "legacy_name",
            "event_id" to "evt_123456",
            "event_name" to "custom_event",
            "occurred_at" to "2026-09-03T00:00:00.000Z",
            "session_id" to "session_123456",
            "anonymous_id" to "anon_123456",
            "user_id" to "user_123456",
            "platform" to "android",
            "app_version" to "1.2.3",
            "app_build" to "42",
            "sdk_version" to "1.0.0",
            "properties" to mapOf("plan" to "pro"),
            "internal_only" to true
        )))

        assertEquals(3, body.getInt("protocolVersion"))
        val event = body.getJSONArray("events").getJSONObject(0)
        assertNotNull(event)
        assertEquals(
            setOf(
                "event_id", "event_name", "occurred_at", "session_id", "anonymous_id",
                "user_id", "platform", "app_version", "app_build", "sdk_version", "properties"
            ),
            event.keys().asSequence().toSet()
        )
        assertEquals("evt_123456", event.getString("event_id"))
        assertEquals("user_123456", event.getString("user_id"))
    }
}
