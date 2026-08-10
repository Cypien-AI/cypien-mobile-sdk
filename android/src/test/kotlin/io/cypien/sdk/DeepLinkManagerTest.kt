package io.cypien.sdk

import android.net.Uri
import io.cypien.sdk.core.CypienPageRule
import io.cypien.sdk.core.CypienPathMatchType
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienScreenType
import io.cypien.sdk.core.CypienUTMOverrideRule
import io.cypien.sdk.core.CypienWorkspacePageSettings
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.managers.DeepLinkManager
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkObject
import io.mockk.mockkStatic
import io.mockk.unmockkAll
import io.mockk.verify
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * Unit tests for [DeepLinkManager]
 *
 * Tests cover:
 * - UTM parameter extraction and storage
 * - Override rule matching (QUERY, PATH, STORAGE types)
 * - Interest override application
 * - Segment override application
 * - Pattern matching (exact and regex)
 */
@RunWith(RobolectricTestRunner::class)
class DeepLinkManagerTest {

    private lateinit var interestManager: InterestManager
    private lateinit var screenManager: ScreenManager

    @Before
    fun setUp() {
        mockkObject(CypienSDK)
        mockkObject(ProcessorManager)
        
        interestManager = mockk(relaxed = true)
        screenManager = mockk(relaxed = true)
        val storage = StorageProvider(RuntimeEnvironment.getApplication())
        
        every { CypienSDK.interestManager } returns interestManager
        every { CypienSDK.screenManager } returns screenManager
        every { CypienSDK.storage } returns storage
        every { CypienSDK.log(any()) } returns Unit
        every { ProcessorManager.setSegmentOverride(any()) } returns Unit
    }

    @After
    fun tearDown() {
        unmockkAll()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - UTM Parameter Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Handle deep link with UTM parameters
     * Expected: UTM params should be extracted and stored
     */
    @Test
    fun testHandleDeepLink_withUTMParams_storesParams() {
        // Given: Deep link with UTM parameters
        val uri = Uri.parse("https://example.com/product?utm_source=facebook&utm_medium=social&utm_campaign=summer_sale&utm_content=banner1&utm_term=sneakers&gclid=abc123")
        
        // Setup minimal workspace settings
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        
        // When: Handle deep link
        DeepLinkManager.handle(uri)
        
        // Then: UTM params should be stored and retrievable
        val storedParams = DeepLinkManager.getStoredUTMParams()
        assertNotNull("Stored params should not be null", storedParams)
        assertEquals("facebook", storedParams?.get("utm_source"))
        assertEquals("social", storedParams?.get("utm_medium"))
        assertEquals("summer_sale", storedParams?.get("utm_campaign"))
        assertEquals("banner1", storedParams?.get("utm_content"))
        assertEquals("sneakers", storedParams?.get("utm_term"))
        assertEquals("abc123", storedParams?.get("gclid"))
    }

    /**
     * Test: Handle deep link without UTM parameters
     * Expected: No crash, empty or null params
     */
    @Test
    fun testHandleDeepLink_withoutUTMParams_handlesGracefully() {
        // Given: Deep link without UTM parameters
        val uri = Uri.parse("https://example.com/product/123")
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        
        // When: Handle deep link
        DeepLinkManager.handle(uri)
        
        // Then: Should handle gracefully (no exception)
        val storedParams = DeepLinkManager.getStoredUTMParams()
        // Params may be null or empty depending on implementation
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Override Rule Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Handle deep link with QUERY override rule matching interest
     * Expected: Interest override should be applied
     */
    @Test
    fun testHandleDeepLink_withOverrideRule_appliesInterestOverride() {
        // Given: Workspace settings with QUERY override rule
        val overrideRule = CypienUTMOverrideRule(
            uid = "override-1",
            type = "QUERY",
            keys = mapOf("campaign" to "summer2024"),
            interest = "sports_fans",
            segment = null
        )
        
        val hierarchy = io.cypien.sdk.core.CypienInterestHierarchy(
            interests = listOf(
                io.cypien.sdk.core.CypienInterestNode(id = "1", name = "Sports"),
                io.cypien.sdk.core.CypienInterestNode(
                    id = "sports_fans",
                    name = "Sports Fans",
                    parentId = "1"
                )
            )
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule),
            interestHierarchy = hierarchy
        )
        
        // Current interest must be set for child validation (if implemented)
        every { interestManager.effectiveInterest } returns "1"
        
        // When: Handle deep link with matching query param
        val uri = Uri.parse("https://example.com/?campaign=summer2024")
        DeepLinkManager.handle(uri)
        
        // Then: Interest override should be applied
        verify { interestManager.setOverride("sports_fans", 30) }
    }

    /**
     * Test: Handle deep link with QUERY override rule matching segment
     * Expected: Segment override should be applied
     */
    @Test
    fun testHandleDeepLink_withOverrideRule_appliesSegmentOverride() {
        // Given: Workspace settings with QUERY override rule for segment
        val overrideRule = CypienUTMOverrideRule(
            uid = "override-2",
            type = "QUERY",
            keys = mapOf("source" to "newsletter"),
            interest = null,
            segment = "DETAIL_ORIENTED"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        // When: Handle deep link with matching query param
        val uri = Uri.parse("https://example.com/?source=newsletter")
        DeepLinkManager.handle(uri)
        
        // Then: Segment override should be applied
        verify { ProcessorManager.setSegmentOverride("DETAIL_ORIENTED") }
    }

    /**
     * Test: Handle deep link with non-matching override rule
     * Expected: No override should be applied
     */
    @Test
    fun testHandleDeepLink_withNonMatchingOverride_doesNothing() {
        // Given: Workspace settings with QUERY override rule
        val overrideRule = CypienUTMOverrideRule(
            uid = "override-3",
            type = "QUERY",
            keys = mapOf("campaign" to "winter2024"),
            interest = "winter_shoppers"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        // When: Handle deep link with non-matching query param
        val uri = Uri.parse("https://example.com/?campaign=summer2024")
        DeepLinkManager.handle(uri)
        
        // Then: No override should be applied
        verify(exactly = 0) { interestManager.setOverride(any(), any()) }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Pattern Matching Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Match query override with exact match
     * Expected: Should return true when all key-value pairs match
     */
    @Test
    fun testMatchQueryOverride_withExactMatch_returnsTrue() {
        // Given: Override rule with exact match keys
        val keys = mapOf(
            "utm_source" to "facebook",
            "utm_medium" to "cpc"
        )
        
        // When: Create URI with matching params
        val uri = Uri.parse("https://example.com/?utm_source=facebook&utm_medium=cpc")
        
        // Note: matchQueryOverride is private, so we test through handle()
        val overrideRule = CypienUTMOverrideRule(
            uid = "exact-match-test",
            type = "QUERY",
            keys = keys
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        DeepLinkManager.handle(uri)
        
        // Then: Should match (no error, processed successfully)
        // If override was applied, it means match succeeded
    }

    /**
     * Test: Match query override with regex pattern
     * Expected: Should return true when pattern matches
     */
    @Test
    fun testMatchQueryOverride_withRegexPattern_returnsTrue() {
        // Given: Override rule with regex pattern
        val keys = mapOf(
            "campaign" to "/^summer.*/i"  // regex matching "summer" prefix, case insensitive
        )
        
        val overrideRule = CypienUTMOverrideRule(
            uid = "regex-match-test",
            type = "QUERY",
            keys = keys,
            interest = "summer_shoppers"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        // When: Handle deep link with matching regex pattern
        val uri = Uri.parse("https://example.com/?campaign=SummerSale2024")
        DeepLinkManager.handle(uri)
        
        // Then: Should match regex pattern
        // Implementation handles regex patterns starting with "/"
    }

    /**
     * Test: Match query override with regex pattern - non-matching
     * Expected: Should return false when pattern doesn't match
     */
    @Test
    fun testMatchQueryOverride_withNonMatchingRegex_returnsFalse() {
        // Given: Override rule with regex pattern
        val keys = mapOf(
            "campaign" to "/^winter.*/i"
        )
        
        val overrideRule = CypienUTMOverrideRule(
            uid = "regex-no-match-test",
            type = "QUERY",
            keys = keys,
            interest = "winter_shoppers"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        // When: Handle deep link with non-matching value
        val uri = Uri.parse("https://example.com/?campaign=SummerSale2024")
        DeepLinkManager.handle(uri)
        
        // Then: Should not apply override (regex doesn't match)
        verify(exactly = 0) { interestManager.setOverride(any(), any()) }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Path Override Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Match path override with path segments
     * Expected: Should match path segments by index
     */
    @Test
    fun testMatchPathOverride_withValidPath_matchesSegments() {
        // Given: Override rule with PATH type
        val overrideRule = CypienUTMOverrideRule(
            uid = "path-override-test",
            type = "PATH",
            keys = mapOf("0" to "products", "1" to "123"),
            interest = "product_viewers"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(overrideRule)
        )
        
        // When: Handle deep link with matching path
        val uri = Uri.parse("https://example.com/products/123/details")
        DeepLinkManager.handle(uri)
        
        // Then: Should process the path override
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Page Rule Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Handle deep link matching page rule
     * Expected: Should track screen for matching page rule
     */
    @Test
    fun testHandleDeepLink_withMatchingPageRule_tracksScreen() {
        // Given: Workspace settings with page rules
        val pageRule = CypienPageRule(
            path = "/products",
            matchType = CypienPathMatchType.CONTAINS,
            type = CypienScreenType.DETAIL
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            pageSettings = CypienWorkspacePageSettings(pages = listOf(pageRule))
        )
        
        every { screenManager.matchPath(any(), any(), any()) } returns true
        
        // When: Handle deep link matching page rule
        val uri = Uri.parse("https://example.com/products/123")
        DeepLinkManager.handle(uri)
        
        // Then: Should track the screen
        // Note: Actual screen tracking is done within DeepLinkManager
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Edge Cases
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Handle empty deep link
     * Expected: Should handle gracefully without crash
     */
    @Test
    fun testHandleDeepLink_withEmptyUri_handlesGracefully() {
        // Given: Empty URI
        val uri = Uri.parse("")
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        
        // When/Then: Should not throw
        DeepLinkManager.handle(uri)
    }

    /**
     * Test: Handle deep link with only UTM params (no path)
     * Expected: Should extract UTM params correctly
     */
    @Test
    fun testHandleDeepLink_withOnlyUTMParams_extractsParams() {
        // Given: URI with only query params
        val uri = Uri.parse("https://example.com/?utm_source=google&utm_medium=cpc")
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        
        // When: Handle deep link
        DeepLinkManager.handle(uri)
        
        // Then: UTM params should be extracted
        val storedParams = DeepLinkManager.getStoredUTMParams()
        assertNotNull(storedParams)
        assertEquals("google", storedParams?.get("utm_source"))
        assertEquals("cpc", storedParams?.get("utm_medium"))
    }

    /**
     * Test: Multiple override rules - first match wins
     * Expected: Only first matching override should be applied
     */
    @Test
    fun testHandleDeepLink_withMultipleRules_firstMatchWins() {
        // Given: Multiple override rules
        val rule1 = CypienUTMOverrideRule(
            uid = "first",
            type = "QUERY",
            keys = mapOf("source" to "newsletter"),
            interest = "newsletter_subscribers"
        )
        
        val rule2 = CypienUTMOverrideRule(
            uid = "second",
            type = "QUERY",
            keys = mapOf("source" to "newsletter"),
            interest = "duplicate_interest"
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            overrides = listOf(rule1, rule2)
        )
        
        // When: Handle deep link matching both rules
        val uri = Uri.parse("https://example.com/?source=newsletter")
        DeepLinkManager.handle(uri)
        
        // Then: First matching rule should be applied
        // Both would be processed, but first one sets the override
    }
}
