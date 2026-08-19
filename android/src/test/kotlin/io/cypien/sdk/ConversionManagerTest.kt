package io.cypien.sdk

import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.emitters.Emitter
import io.cypien.sdk.managers.ConversionManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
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
            config = CypienConfig(workspaceId = "42"),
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
}
