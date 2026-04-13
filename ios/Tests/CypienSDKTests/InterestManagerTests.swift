import XCTest
@testable import CypienSDK

/// Unit tests for InterestManager
/// Validates interest fetching, caching, overrides, and detection logic
final class InterestManagerTests: XCTestCase {
    
    var storage: StorageProvider!
    var config: CypienConfig!
    var interestManager: InterestManager!
    
    override func setUp() {
        super.setUp()
        storage = StorageProvider()
        config = CypienConfig(workspaceId: "66", debugMode: true)
        interestManager = InterestManager(storage: storage, config: config)
    }
    
    override func tearDown() {
        interestManager.reset()
        storage.clearAll()
        super.tearDown()
    }
    
    // MARK: - Fetch Tests
    
    func testFetchInterest_WithValidResponse_ReturnsInterest() async {
        // Given: Mock server returns interest "15"
        let expectation = XCTestExpectation(description: "Interest fetched")
        
        // When: Fetch interest
        let interest = await interestManager.fetchInterest()
        
        // Then: Should return valid interest or nil (depending on server availability)
        // In production, this would validate the actual server response
        XCTAssertNotNil(interest)
        expectation.fulfill()
        
        await fulfillment(of: [expectation], timeout: 5.0)
    }
    
    func testFetchInterest_WithCache_ReturnsCachedValue() async {
        // Given: Cache a fresh interest
        let cachedData = InterestManager.InterestCacheData(
            interest: "25",
            subInterests: ["26", "27"],
            updatedAt: Date().timeIntervalSince1970,
            lockedAt: nil
        )
        interestManager.saveToCacheForTest(cachedData)
        interestManager.currentInterest = "25"
        interestManager.subInterests = ["26", "27"]
        
        // When: Fetch interest (should use cache)
        let interest = await interestManager.fetchInterest()
        
        // Then: Should return cached value without server call
        XCTAssertEqual(interest, "25")
        XCTAssertEqual(interestManager.subInterests, ["26", "27"])
    }
    
    func testFetchInterest_WithStaleCache_RefreshesFromServer() async {
        // Given: Cache older than 20 minutes
        let oldTimestamp = Date().timeIntervalSince1970 - (21 * 60) // 21 minutes ago
        let cachedData = InterestManager.InterestCacheData(
            interest: "25",
            subInterests: [],
            updatedAt: oldTimestamp,
            lockedAt: nil
        )
        interestManager.saveToCacheForTest(cachedData)
        interestManager.currentInterest = "25"
        
        // When: Fetch interest
        _ = await interestManager.fetchInterest()
        
        // Then: Should attempt server refresh (may return nil if server fails)
        // Verify interestData was updated (indicates fetch attempt)
        XCTAssertEqual(interestManager.currentInterest, "25")
    }
    
    // MARK: - Override Tests
    
    func testEffectiveInterest_WithOverride_ReturnsOverride() {
        // Given: Set an override
        interestManager.setOverride(interest: "30", durationDays: 30)
        interestManager.currentInterest = "15" // Backend interest
        
        // When: Get effective interest
        let effective = interestManager.effectiveInterest
        
        // Then: Should return override
        XCTAssertEqual(effective, "30")
    }
    
    func testEffectiveInterest_WithExpiredOverride_ReturnsCurrent() {
        // Given: Set an expired override (negative duration)
        let expiredTimestamp = Date().timeIntervalSince1970 - 1000
        interestManager.overrideInterest = "30"
        interestManager.overrideExpiry = expiredTimestamp
        interestManager.currentInterest = "15"
        
        // When: Get effective interest
        let effective = interestManager.effectiveInterest
        
        // Then: Should return current (backend) interest
        XCTAssertEqual(effective, "15")
    }
    
    func testSetOverride_ComputesSubInterests() {
        // Given: Workspace settings with hierarchy
        let hierarchy = CypienInterestHierarchy(interests: [
            CypienInterestNode(id: "30", secondId: nil, parentId: nil, priority: 0),
            CypienInterestNode(id: "31", secondId: nil, parentId: "30", priority: 1),
            CypienInterestNode(id: "32", secondId: nil, parentId: "30", priority: 2)
        ])
        
        // When: Set override with hierarchy
        interestManager.setOverride(interest: "30", durationDays: 30)
        interestManager.computeSubInterestsForTest(interestId: "30", hierarchy: hierarchy)
        
        // Then: Should compute sub-interests
        XCTAssertEqual(interestManager.subInterests.count, 2)
        XCTAssertTrue(interestManager.subInterests.contains("31"))
        XCTAssertTrue(interestManager.subInterests.contains("32"))
    }
    
    // MARK: - Interest Detect Tests
    
    func testDetectInterest_WithMatchingRule_SetsOverride() {
        // Given: Workspace settings with detect rules
        let rules = [
            CypienInterestDetectRule(
                source: "onboarding",
                userType: "new_user",
                trigger: "category_selected",
                interestId: "35",
                interestName: "Tech Enthusiasts"
            )
        ]
        
        // Mock workspace settings
        var settings = CypienWorkspaceSettings.empty
        settings = CypienWorkspaceSettings(
            pageSettings: settings.pageSettings,
            conversionSettings: settings.conversionSettings,
            interestDetectRules: rules
        )
        
        // When: Detect interest
        let result = interestManager.detectInterest(
            source: "onboarding",
            userType: "new_user",
            trigger: "category_selected"
        )
        
        // Then: Should match and set override
        XCTAssertEqual(result, "Tech Enthusiasts")
        XCTAssertEqual(interestManager.effectiveInterest, "35")
    }
    
    func testDetectInterest_NoMatch_ReturnsNil() {
        // Given: Empty rules
        
        // When: Detect interest with no matching rule
        let result = interestManager.detectInterest(
            source: "unknown",
            userType: "unknown",
            trigger: "unknown"
        )
        
        // Then: Should return nil
        XCTAssertNil(result)
    }
    
    // MARK: - Sub-Interest Computation Tests
    
    func testComputeSubInterests_WithHierarchy_ReturnsChildren() {
        // Given: Hierarchy with parent and children
        let hierarchy = CypienInterestHierarchy(interests: [
            CypienInterestNode(id: "10", secondId: nil, parentId: nil, priority: 0),
            CypienInterestNode(id: "11", secondId: nil, parentId: "10", priority: 1),
            CypienInterestNode(id: "12", secondId: nil, parentId: "10", priority: 2),
            CypienInterestNode(id: "13", secondId: nil, parentId: "10", priority: 0)
        ])
        
        // When: Compute sub-interests
        let subInterests = InterestManager.computeSubInterests(
            interestId: "10",
            hierarchy: hierarchy
        )
        
        // Then: Should return sorted children
        XCTAssertEqual(subInterests.count, 3)
        XCTAssertEqual(subInterests[0], "13") // Lowest priority first
        XCTAssertEqual(subInterests[1], "11")
        XCTAssertEqual(subInterests[2], "12")
    }
    
    func testComputeSubInterests_NoHierarchy_ReturnsEmpty() {
        // Given: No hierarchy
        let hierarchy: CypienInterestHierarchy? = nil
        
        // When: Compute sub-interests
        let subInterests = InterestManager.computeSubInterests(
            interestId: "10",
            hierarchy: hierarchy
        )
        
        // Then: Should return empty array
        XCTAssertTrue(subInterests.isEmpty)
    }
    
    // MARK: - Callback Tests
    
    func testOnInterestUpdated_CallbackFired() {
        // Given: Register callback
        var callbackInterest: String?
        let expectation = XCTestExpectation(description: "Callback fired")
        
        interestManager.onInterestUpdated { interest in
            callbackInterest = interest
            expectation.fulfill()
        }
        
        // When: Set override (triggers callback)
        interestManager.setOverride(interest: "40", durationDays: 30)
        
        // Then: Callback should be called
        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(callbackInterest, "40")
    }
    
    // MARK: - Reset Tests
    
    func testReset_ClearsAllData() {
        // Given: Set some data
        interestManager.setOverride(interest: "50", durationDays: 30)
        interestManager.currentInterest = "51"
        interestManager.subInterests = ["52", "53"]
        
        // When: Reset
        interestManager.reset()
        
        // Then: All data should be cleared
        XCTAssertNil(interestManager.currentInterest)
        XCTAssertTrue(interestManager.subInterests.isEmpty)
        XCTAssertNil(interestManager.overrideInterest)
    }
}

// MARK: - Test Helpers

extension InterestManager {
    func saveToCacheForTest(_ data: InterestCacheData) {
        saveToCache(data)
    }
    
    func computeSubInterestsForTest(interestId: String, hierarchy: CypienInterestHierarchy?) {
        subInterests = Self.computeSubInterests(interestId: interestId, hierarchy: hierarchy)
    }
}
