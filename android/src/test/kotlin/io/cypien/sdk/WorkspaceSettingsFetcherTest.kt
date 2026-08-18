package io.cypien.sdk

import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienDynamicListingAudience
import io.cypien.sdk.core.CypienWorkspaceConversionSettings
import io.cypien.sdk.core.CypienWorkspacePageSettings
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.core.WorkspaceSettingsFetcher
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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

        val fetcher = WorkspaceSettingsFetcher(
            workspaceId = "lifecycle",
            endpointURL = "https://example.test",
            prefs = prefs,
            now = { currentTime },
            endpointLoader = { path ->
                paths += path
                if (useFallback) {
                    if (path.endsWith("mobile-settings")) {
                        WorkspaceSettingsFetcher.EndpointResult.Unavailable
                    } else {
                        WorkspaceSettingsFetcher.EndpointResult.Success(fresh, freshRaw)
                    }
                } else {
                    WorkspaceSettingsFetcher.EndpointResult.Success(cached, cachedRaw)
                }
            }
        )

        val emptyLoad = fetcher.load(null)
        assertNull(emptyLoad.initial.workspaceSpace)
        assertEquals("cached", emptyLoad.refresh()?.workspaceSpace)

        currentTime += 1
        val freshCacheLoad = fetcher.load(null)
        assertEquals("cached", freshCacheLoad.initial.workspaceSpace)
        assertNull(freshCacheLoad.refresh())

        val manualLoad = fetcher.load(manual)
        assertEquals("manual", manualLoad.initial.workspaceSpace)
        assertNull(manualLoad.refresh())

        currentTime += 3_600_001
        useFallback = true
        val staleLoad = fetcher.load(null)
        assertEquals("cached", staleLoad.initial.workspaceSpace)
        assertEquals("fresh", staleLoad.refresh()?.workspaceSpace)
        assertEquals(
            listOf(
                "/script/workspace/mobile-settings",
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
        assertEquals(listOf("/script/workspace/mobile-settings"), debugPaths)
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
    fun matchesDynamicListingAudienceModes() {
        val manager = DynamicContentManager()
        val include = CypienDynamicListing(
            "include", "x", audience = CypienDynamicListingAudience(listOf("42"), "include")
        )
        val exclude = include.copy(uid = "exclude", audience = CypienDynamicListingAudience(listOf("42"), "exclude"))
        val all = include.copy(uid = "all", audience = CypienDynamicListingAudience(allSegments = true))

        assertTrue(manager.matchesAudience(include, "42", emptyList()))
        assertFalse(manager.matchesAudience(exclude, "42", emptyList()))
        assertTrue(manager.matchesAudience(all, null, emptyList()))
    }

    private fun settings(space: String) = CypienWorkspaceSettings(
        pageSettings = CypienWorkspacePageSettings(pages = emptyList()),
        conversionSettings = CypienWorkspaceConversionSettings(),
        workspaceSpace = space
    )
}
