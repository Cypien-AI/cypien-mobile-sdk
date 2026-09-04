package io.cypien.sdk

import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.managers.ConversionManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.PrefsStorage
import io.cypien.sdk.storage.StorageProvider
import io.mockk.every
import io.mockk.mockk
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class ConversionManagerTest {
    @After
    fun resetEvents() {
        ProcessorManager.resetForNewSession()
    }

    @Test
    fun eventRegistrationReevaluatesAfterEventIsVisible() {
        var reevaluatedAfterRegistration = false
        val manager = ConversionManager(
            storage = mockk<StorageProvider>(relaxed = true),
            sessionManager = mockk<SessionManager>(relaxed = true),
            screenManager = mockk<ScreenManager>(relaxed = true),
            emitter = mockk<Emitter>(relaxed = true),
            onEventRegistered = {
                reevaluatedAfterRegistration = ProcessorManager.hasFiredEvent("purchase")
            }
        )

        manager.track("purchase")

        assertTrue(reevaluatedAfterRegistration)
    }

    @Test
    fun geoEventsDeduplicateUntilTheZoneChangesState() {
        val emitter = mockk<Emitter>(relaxed = true)
        val storage = mockk<StorageProvider>(relaxed = true)
        val prefs = mockk<PrefsStorage>()
        val geoStates = mutableMapOf<String, String>()
        every { storage.prefs } returns prefs
        every { prefs.getString(any()) } answers { geoStates[firstArg()] }
        every { prefs.setString(any(), any()) } answers {
            geoStates[firstArg()] = secondArg()
        }
        val manager = ConversionManager(
            storage = storage,
            sessionManager = mockk<SessionManager>(relaxed = true),
            screenManager = mockk<ScreenManager>(relaxed = true),
            emitter = emitter,
            onEventRegistered = {}
        )
        val params = mapOf<String, Any>("zone_id" to "airport")

        manager.track("geo_enter", params)
        manager.track("geo_enter", params)
        manager.track("geo_dwell", params)
        manager.track("geo_dwell", params)
        manager.track("geo_exit", params)
        manager.track("geo_exit", params)
        manager.track("geo_enter", params)

        io.mockk.verify(exactly = 4) { emitter.enqueue(any()) }
    }
}
