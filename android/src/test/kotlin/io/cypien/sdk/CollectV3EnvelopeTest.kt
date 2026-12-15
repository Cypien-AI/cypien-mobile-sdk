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
    fun emitterBuildsCanonicalSdkV1CollectEnvelope() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val emitter = Emitter(
            context,
            CypienConfig.Builder(42, "cyp_sdk_test").build()
        )
        val body = emitter.buildBodyJson(listOf(mapOf(
            "event" to "legacy_name",
            "event_id" to "evt_123456",
            "event_name" to "cypien_screen_view",
            "occurred_at" to "2026-09-03T00:00:00.000Z",
            "timestamp_micros" to "1788393600000000",
            "session_id" to "session_123456",
            "session_number" to 2,
            "engagement_time_msec" to 1500L,
            "anonymous_id" to "anon_123456",
            "user_id" to "user_123456",
            "platform" to "android",
            "app_version" to "1.2.3",
            "app_build" to "42",
            "os_version" to "15",
            "device_model" to "Pixel 9",
            "sdk_version" to "2.0.0",
            "screen_name" to "ProductDetail",
            "screen_class" to "ProductDetailScreen",
            "properties" to mapOf("plan" to "pro"),
            "internal_only" to true
        )))

        assertEquals(42, body.getInt("workspaceId"))
        assertEquals("android", body.getString("platform"))
        assertEquals("anon_123456", body.getString("clientId"))
        assertEquals("user_123456", body.getString("userId"))
        assertEquals("1.2.3", body.getString("appVersion"))
        assertEquals("15", body.getString("osVersion"))
        assertEquals("Pixel 9", body.getString("deviceModel"))
        assertEquals("2.0.0", body.getString("sdkVersion"))

        val sessionContext = body.getJSONObject("sessionContext")
        assertEquals("session_123456", sessionContext.getString("session_id"))
        assertEquals(2, sessionContext.getInt("session_number"))
        assertEquals("15", sessionContext.getString("os_version"))

        val event = body.getJSONArray("events").getJSONObject(0)
        assertNotNull(event)
        assertEquals("evt_123456", event.getString("eventId"))
        assertEquals("cypien_screen_view", event.getString("name"))
        assertEquals("1788393600000000", event.getString("timestampMicros"))

        val params = event.getJSONObject("params")
        assertEquals("pro", params.getString("plan"))
        assertEquals("ProductDetail", params.getString("screen_name"))
        assertEquals("ProductDetailScreen", params.getString("screen_class"))
        assertEquals(1500L, params.getLong("engagement_time_msec"))
        assertEquals(2, params.getInt("session_number"))
        assertEquals("15", params.getString("os_version"))
        assertEquals("Pixel 9", params.getString("device_model"))
    }
}
