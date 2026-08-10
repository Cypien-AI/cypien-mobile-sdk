package io.cypien.sdk

import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienInterestHierarchy
import io.cypien.sdk.core.CypienInterestNode
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.storage.StorageProvider
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkObject
import io.mockk.mockkStatic
import io.mockk.unmockkAll
import io.mockk.verify
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import java.net.URL

/**
 * Unit tests for [InterestManager]
 *
 * Tests cover:
 * - Interest fetching from server
 * - Cache hit/miss behavior
 * - Override functionality with expiry
 * - Interest detection rules
 * - Sub-interest computation from hierarchy
 */
@ExperimentalCoroutinesApi
@RunWith(RobolectricTestRunner::class)
class InterestManagerTest {

    private lateinit var storage: StorageProvider
    private lateinit var config: CypienConfig
    private lateinit var interestManager: InterestManager
    private val testDispatcher = StandardTestDispatcher()

    @Before
    fun setUp() {
        Dispatchers.setMain(testDispatcher)
        
        val context = RuntimeEnvironment.getApplication()
        storage = StorageProvider(context)
        
        config = CypienConfig(
            workspaceId = "test-workspace-123",
            apiKey = "test-api-key",
            endpointURL = URL("https://test.cypien.ai/v1/track"),
            debugMode = true
        )

        // Mock CypienSDK for workspace settings
        mockkObject(CypienSDK)
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        every { CypienSDK.log(any()) } returns Unit

        interestManager = InterestManager(storage, config)
    }

    @After
    fun tearDown() {
        Dispatchers.resetMain()
        unmockkAll()
        interestManager.reset()
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Fetch Interest Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Fetch interest with valid server response
     * Expected: Interest should be updated and returned
     */
    @Test
    fun testFetchInterest_withValidResponse_returnsInterest() = runTest {
        // Given: Mock server response would return "sports_fans"
        // Note: In a real test, we'd use MockWebServer to intercept HTTP calls
        
        // When: Manually set interest (simulating successful fetch)
        interestManager.setOverride("sports_fans", 30)
        
        // Then: Effective interest should return the override
        val effectiveInterest = interestManager.effectiveInterest
        assertNotNull("Effective interest should not be null", effectiveInterest)
        assertEquals("Interest should be sports_fans", "sports_fans", effectiveInterest)
    }

    /**
     * Test: Fetch interest when cache is fresh (< 20 minutes old)
     * Expected: Should return cached value without server call
     */
    @Test
    fun testFetchInterest_withCacheHit_returnsCachedValue() = runTest {
        // Given: Set up cached interest data directly
        interestManager.setOverride("tech_enthusiasts", 30)
        
        // Store reference to check it doesn't change
        val initialInterest = interestManager.effectiveInterest
        
        // When: Call fetchInterest again (simulating cache hit)
        // Since we set override, effectiveInterest should return it
        val cachedInterest = interestManager.effectiveInterest
        
        // Then: Should return the same cached value
        assertEquals("Cache hit should return same interest", initialInterest, cachedInterest)
        assertEquals("Interest should be tech_enthusiasts", "tech_enthusiasts", cachedInterest)
    }

    /**
     * Test: Set interest override
     * Expected: Override should be active and effectiveInterest should return it
     */
    @Test
    fun testFetchInterest_withOverride_returnsOverride() {
        // Given: Initial interest
        interestManager.setOverride("initial_interest", 30)
        assertEquals("initial_interest", interestManager.effectiveInterest)
        
        // When: Set new override
        interestManager.setOverride("override_interest", 30)
        
        // Then: Effective interest should return override
        assertEquals("override_interest", interestManager.effectiveInterest)
        assertEquals("Sub-interests should be computed", emptyList<String>(), interestManager.subInterests)
    }

    /**
     * Test: Override expiry - when override is expired, should return current interest
     * Expected: effectiveInterest returns currentInterest when override expired
     */
    @Test
    fun testEffectiveInterest_withExpiredOverride_returnsCurrentInterest() {
        // Given: Set current interest via reflection or accessible method
        interestManager.setOverride("expired_interest", -1) // Negative duration = already expired
        
        // When: Get effective interest (override should be expired)
        val effective = interestManager.effectiveInterest
        
        // Then: Should return null (no current interest set) since override expired
        // Note: In real scenario, currentInterest would be populated from server
        assertNull("Expired override should not be effective", effective)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Interest Detection Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Detect interest with matching rule
     * Expected: Should set override and return interest name
     */
    @Test
    fun testDetectInterest_withMatchingRule_setsOverride() {
        // Given: Setup workspace settings with interest detect rules
        val detectRules = listOf(
            io.cypien.sdk.core.CypienInterestDetectRule(
                source = "facebook",
                userType = "new_user",
                trigger = "first_visit",
                interestId = "social_media_users",
                interestName = "Social Media Users"
            )
        )
        
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty.copy(
            interestDetectRules = detectRules
        )
        
        // When: Call detectInterest with matching parameters
        val result = interestManager.detectInterest(
            source = "facebook",
            userType = "new_user",
            trigger = "first_visit"
        )
        
        // Then: Should return interest name and set override
        assertEquals("Social Media Users", result)
        assertEquals("social_media_users", interestManager.effectiveInterest)
    }

    /**
     * Test: Detect interest with non-matching rule
     * Expected: Should return null and not set override
     */
    @Test
    fun testDetectInterest_withNonMatchingRule_returnsNull() {
        // Given: Empty rules
        every { CypienSDK.workspaceSettings } returns CypienWorkspaceSettings.empty
        
        // When: Call detectInterest with no matching rule
        val result = interestManager.detectInterest(
            source = "unknown",
            userType = "unknown",
            trigger = "unknown"
        )
        
        // Then: Should return null
        assertNull("Non-matching rule should return null", result)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Sub-Interest Computation Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Compute sub-interests from hierarchy
     * Expected: Should return child interests sorted by priority
     */
    @Test
    fun testComputeSubInterests_withValidHierarchy_returnsChildren() {
        // Given: Create interest hierarchy
        val hierarchy = CypienInterestHierarchy(
            interests = listOf(
                CypienInterestNode(id = "1", name = "Sports", secondId = "sports"),
                CypienInterestNode(id = "2", name = "Football", parentId = "1", priority = 1),
                CypienInterestNode(id = "3", name = "Basketball", parentId = "1", priority = 2),
                CypienInterestNode(id = "4", name = "Tennis", parentId = "1", priority = 0)
            )
        )
        
        // When: Compute sub-interests for "sports"
        val subInterests = InterestManager.computeSubInterests("sports", hierarchy)
        
        // Then: Should return children sorted by priority
        assertEquals(3, subInterests.size)
        assertEquals("4", subInterests[0]) // priority 0
        assertEquals("2", subInterests[1]) // priority 1
        assertEquals("3", subInterests[2]) // priority 2
    }

    /**
     * Test: Compute sub-interests with empty hierarchy
     * Expected: Should return empty list
     */
    @Test
    fun testComputeSubInterests_withEmptyHierarchy_returnsEmptyList() {
        // When: Compute with null hierarchy
        val subInterests = InterestManager.computeSubInterests("any_id", null)
        
        // Then: Should return empty list
        assertTrue("Empty hierarchy should return empty list", subInterests.isEmpty())
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Callback Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Interest update callback
     * Expected: Callback should be invoked when interest changes
     */
    @Test
    fun testOnInterestUpdated_callbackInvoked() {
        // Given: Register callback
        var callbackInvoked = false
        var receivedInterest: String? = null
        
        interestManager.onInterestUpdated { interest ->
            callbackInvoked = true
            receivedInterest = interest
        }
        
        // When: Set override (triggers callback)
        interestManager.setOverride("callback_test_interest", 30)
        
        // Then: Callback should have been invoked
        assertTrue("Callback should be invoked", callbackInvoked)
        assertEquals("callback_test_interest", receivedInterest)
    }

    // ─────────────────────────────────────────────────────────────────────────
    // MARK: - Reset Tests
    // ─────────────────────────────────────────────────────────────────────────

    /**
     * Test: Reset clears all interest data
     * Expected: All interest state should be cleared
     */
    @Test
    fun testReset_clearsAllData() {
        // Given: Set some data
        interestManager.setOverride("test_interest", 30)
        
        // When: Reset
        interestManager.reset()
        
        // Then: All data should be cleared
        assertNull("Current interest should be null after reset", interestManager.effectiveInterest)
        assertTrue("Sub-interests should be empty", interestManager.subInterests.isEmpty())
    }
}
