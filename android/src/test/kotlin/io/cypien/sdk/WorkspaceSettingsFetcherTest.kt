package io.cypien.sdk

import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.core.CypienWorkspaceConversionSettings
import io.cypien.sdk.core.CypienGeoTransition
import io.cypien.sdk.core.CypienWorkspacePageSettings
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.core.WorkspaceSettingsFetcher
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.UUID

@RunWith(RobolectricTestRunner::class)
class WorkspaceSettingsFetcherTest {
    @Test
    fun lifecycleOwnsPrecedenceFreshnessFallbackAndPersistence() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val prefs = context.getSharedPreferences("workspace-lifecycle-${UUID.randomUUID()}", 0)
        val cached = settings("cached")
        val fresh = settings("fresh")
        val manual = settings("manual")
        val cachedRaw = """{"workspaceSpace":"cached"}"""
        val freshRaw = """{"workspaceSpace":"fresh"}"""
        var currentTime = 10_000L
        var useFallback = false
        val paths = mutableListOf<String>()
        val installedSpaces = mutableListOf<String>()

        val fetcher = WorkspaceSettingsFetcher(
            workspaceId = "lifecycle",
            endpointURL = "https://example.test",
            prefs = prefs,
            now = { currentTime },
            endpointLoader = { path ->
                paths += path
                if (useFallback) {
                    if (path == "/sdk/v1/config" || path.endsWith("mobile-settings")) {
                        WorkspaceSettingsFetcher.EndpointResult.Unavailable
                    } else {
                        WorkspaceSettingsFetcher.EndpointResult.Success(fresh, freshRaw)
                    }
                } else {
                    WorkspaceSettingsFetcher.EndpointResult.Success(cached, cachedRaw)
                }
            }
        )

        val emptyLoad = fetcher.load(null) { installedSpaces += it.workspaceSpace.orEmpty() }
        assertNull(emptyLoad.initial.workspaceSpace)
        assertEquals("cached", emptyLoad.refresh()?.workspaceSpace)
        assertEquals(listOf("cached"), installedSpaces)

        currentTime += 1
        val freshCacheLoad = fetcher.load(null)
        assertEquals("cached", freshCacheLoad.initial.workspaceSpace)
        assertNull(freshCacheLoad.refresh())

        val manualLoad = fetcher.load(manual)
        assertEquals("manual", manualLoad.initial.workspaceSpace)
        assertNull(manualLoad.refresh())

        currentTime += 3_600_001
        useFallback = true
        val staleLoad = fetcher.load(null) { installedSpaces += it.workspaceSpace.orEmpty() }
        assertEquals("cached", staleLoad.initial.workspaceSpace)
        assertEquals("fresh", staleLoad.refresh()?.workspaceSpace)
        assertEquals(listOf("cached", "fresh"), installedSpaces)
        assertEquals(
            listOf(
                "/sdk/v1/config",
                "/sdk/v1/config",
                "/script/workspace/mobile-settings",
                "/script/workspace/conversion-settings"
            ),
            paths
        )

        val debugPaths = mutableListOf<String>()
        val debugFetcher = WorkspaceSettingsFetcher(
            workspaceId = "lifecycle",
            endpointURL = "https://example.test",
            prefs = prefs,
            debugMode = true,
            now = { currentTime },
            endpointLoader = { path ->
                debugPaths += path
                WorkspaceSettingsFetcher.EndpointResult.Unauthorized
            }
        )
        val debugLoad = debugFetcher.load(null)
        assertEquals("fresh", debugLoad.initial.workspaceSpace)
        assertNull(debugLoad.refresh())
        assertEquals(listOf("/sdk/v1/config"), debugPaths)
    }

    @Test
    fun rejectsErrorWrapper() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai",
            context.getSharedPreferences("workspace-error-wrapper", 0)
        )

        assertThrows(IllegalStateException::class.java) {
            fetcher.parseResponse(JSONObject("""{"status":"error","message":"unavailable"}"""))
        }
    }

    @Test
    fun parsesWrappedDynamicListings() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai/user-watch/register",
            context.getSharedPreferences("workspace-settings-test", 0)
        )
        val settings = fetcher.parseResponse(JSONObject("""
            {"status":"success","data":{"dynamicListings":[{
              "uid":"listing-1","segmentId":"42","templateType":"SLIDER",
              "code":"<section>Products</section>",
              "conditions":{"page":{"equals":"/products"},"device":{"mobile":true},
              "audience":{"segmentIds":[42,"43"],"mode":"include"}}
            }]}}
        """))

        val listing = settings.dynamicListings.single()
        assertEquals("listing-1", listing.uid)
        assertEquals("<section>Products</section>", listing.html)
        assertEquals("/products", listing.conditions?.screenEquals)
        assertEquals(listOf("42", "43"), listing.audience?.segmentIds)
    }

    @Test
    fun parsesRemoteGeoZones() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai",
            context.getSharedPreferences("workspace-geo-zones-${UUID.randomUUID()}", 0)
        )
        val settings = fetcher.parseResponse(JSONObject("""
            {"geoZones":[{"zone_id":"IST_AIRPORT","name":"İstanbul Havalimanı","type":"circle",
              "latitude":41.2753,"longitude":28.7519,"radius_m":500,"priority":100,
              "triggers":["enter","exit","dwell"],"enabled":true}]}
        """))

        val zone = settings.geoZones.single()
        assertEquals("IST_AIRPORT", zone.zoneId)
        assertEquals("İstanbul Havalimanı", zone.name)
        assertEquals(41.2753, zone.latitude, 0.0001)
        assertEquals(28.7519, zone.longitude, 0.0001)
        assertEquals(500.0, zone.radiusMeters, 0.0001)
        assertEquals(100, zone.priority)
        assertEquals(setOf(CypienGeoTransition.ENTER, CypienGeoTransition.EXIT), zone.transitions)
        assertTrue(zone.enabled)
    }

    @Test
    fun validatesVersionedTelemetrySettings() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai",
            context.getSharedPreferences("workspace-telemetry-${UUID.randomUUID()}", 0)
        )
        val settings = fetcher.parseResponse(JSONObject("""
            {"mobileSettings":{"revision":7,"checksum":"a1bd0e63da966556b84304f16d8d0d9d7306f1fae396da42463bb257dab6fb11","expiresAt":"2099-01-01T00:00:00.000Z","telemetryEnabled":false,"locationEnabled":true,"automaticEvents":{"app_first_open":true,"session_start":true,"app_foreground":true,"app_background":true,"screen_view":true,"sdk_initialized":true}}}
        """))

        assertFalse(settings.mobileSettings.telemetryEnabled)
        assertTrue(settings.mobileSettings.locationEnabled)
        assertTrue(settings.mobileSettings.isAutomaticEventEnabled("first_visit"))
    }

    @Test
    fun rejectsPartialTelemetrySettings() {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai",
            context.getSharedPreferences("workspace-telemetry-invalid-${UUID.randomUUID()}", 0)
        )

        assertThrows(IllegalStateException::class.java) {
            fetcher.parseResponse(JSONObject("""{"mobileSettings":{"revision":7,"checksum":"bad"}}"""))
        }
    }

    @Test
    fun keepsLastKnownGoodSettingsForStaleOrExpiredRevisions() = runBlocking {
        val context = ApplicationProvider.getApplicationContext<android.content.Context>()
        val prefs = context.getSharedPreferences("workspace-telemetry-revisions-${UUID.randomUUID()}", 0)
        var raw = telemetryResponse(8)
        lateinit var fetcher: WorkspaceSettingsFetcher
        fetcher = WorkspaceSettingsFetcher(
            "66",
            "https://gateway.cypien.ai",
            prefs,
            endpointLoader = {
                WorkspaceSettingsFetcher.EndpointResult.Success(
                    fetcher.parseResponse(JSONObject(raw)), raw
                )
            }
        )

        assertEquals(8, fetcher.fetch()?.mobileSettings?.revision)
        raw = telemetryResponse(7)
        assertNull(fetcher.fetch())
        assertEquals(8, fetcher.cachedSettings()?.mobileSettings?.revision)
        raw = telemetryResponse(9, "2000-01-01T00:00:00.000Z")
        assertNull(fetcher.fetch())
        assertEquals(8, fetcher.cachedSettings()?.mobileSettings?.revision)
    }

    private fun telemetryResponse(revision: Int, expiresAt: String = "2099-01-01T00:00:00.000Z") =
        """{"mobileSettings":{"revision":$revision,"checksum":"a1bd0e63da966556b84304f16d8d0d9d7306f1fae396da42463bb257dab6fb11","expiresAt":"$expiresAt","telemetryEnabled":false,"locationEnabled":true,"automaticEvents":{"app_first_open":true,"session_start":true,"app_foreground":true,"app_background":true,"screen_view":true,"sdk_initialized":true}}}"""

    private fun settings(space: String) = CypienWorkspaceSettings(
        pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
        conversionSettings = CypienWorkspaceConversionSettings(),
        workspaceSpace = space
    )
}
