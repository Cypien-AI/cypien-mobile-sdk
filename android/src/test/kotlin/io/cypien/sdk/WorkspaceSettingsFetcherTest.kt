package io.cypien.sdk

import androidx.test.core.app.ApplicationProvider
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.core.CypienDynamicListing
import io.cypien.sdk.core.CypienDynamicListingAudience
import io.cypien.sdk.core.WorkspaceSettingsFetcher
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class WorkspaceSettingsFetcherTest {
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
}
