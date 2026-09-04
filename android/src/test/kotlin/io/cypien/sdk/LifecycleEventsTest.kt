package io.cypien.sdk

import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienLocationPrecision
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.managers.SessionManager
import io.cypien.sdk.storage.StorageProvider
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class LifecycleEventsTest {
    @Test
    fun lifecycleCallbacksEmitOnlyForStateTransitions() {
        val manager = SessionManager(StorageProvider(ApplicationProvider.getApplicationContext()))

        assertTrue(manager.onForeground())
        assertFalse(manager.onForeground())
        assertTrue(manager.onBackground())
        assertFalse(manager.onBackground())
        assertTrue(manager.onForeground())
        assertFalse(manager.onForeground())
    }

    @Test
    fun appFirstOpenMarkerIsWrittenOnce() {
        val storage = StorageProvider(ApplicationProvider.getApplicationContext())
        storage.prefs.remove("cypien_app_first_open")
        try {
            assertTrue(storage.markAppFirstOpenIfNeeded())
            assertFalse(storage.markAppFirstOpenIfNeeded())
        } finally {
            storage.prefs.remove("cypien_app_first_open")
        }
    }

    @Test
    fun identifiedEventsKeepInstallationAnonymousId() {
        val storage = StorageProvider(ApplicationProvider.getApplicationContext())
        storage.resetUser()
        storage.setUserId("customer-42")

        assertNotEquals("customer-42", storage.getOrCreateAnonymousId())
        assertTrue(storage.getOrCreateUserId() == "customer-42")
    }

    @Test
    fun locationIsDeniedUntilSdkIsInitializedWithBothHostConsents() {
        CypienSDK.setTrackingConsent(true)
        CypienSDK.setLocationConsent(true)

        assertFalse(CypienSDK.canUseLocation)

        CypienSDK.setTrackingConsent(false)
        CypienSDK.setLocationConsent(false)
    }

    @Test
    fun locationPrecisionIsUnavailableWithoutAnOSPermission() {
        assertTrue(CypienSDK.locationPrecision == CypienLocationPrecision.UNAVAILABLE)
    }
}
