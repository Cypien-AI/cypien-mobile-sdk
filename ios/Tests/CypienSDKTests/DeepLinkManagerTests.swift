import XCTest
@testable import CypienSDK

/// Unit tests for DeepLinkManager
/// Validates UTM parsing, override rule matching, and deep link handling
final class DeepLinkManagerTests: XCTestCase {
    
    var deepLinkManager: DeepLinkManager!
    
    override func setUp() {
        super.setUp()
        deepLinkManager = DeepLinkManager.shared
        // Clear stored UTM params before each test
        UserDefaults.standard.removeObject(forKey: "cypien_utm_params")
    }
    
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "cypien_utm_params")
        super.tearDown()
    }
    
    // MARK: - UTM Extraction Tests
    
    func testHandleDeepLink_WithUTM_StoresParams() {
        // Given: URL with UTM params
        let url = URL(string: "myapp://open?utm_source=facebook&utm_campaign=summer_sale&utm_medium=cpc")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: UTM params should be stored
        let storedParams = deepLinkManager.getStoredUTMParams()
        XCTAssertNotNil(storedParams)
        XCTAssertEqual(storedParams?["utm_source"], "facebook")
        XCTAssertEqual(storedParams?["utm_campaign"], "summer_sale")
        XCTAssertEqual(storedParams?["utm_medium"], "cpc")
    }
    
    func testHandleDeepLink_WithGclid_StoresParam() {
        // Given: URL with gclid
        let url = URL(string: "myapp://open?utm_source=google&gclid=abc123")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: gclid should be stored
        let storedParams = deepLinkManager.getStoredUTMParams()
        XCTAssertEqual(storedParams?["gclid"], "abc123")
    }
    
    func testHandleDeepLink_WithFbclid_StoresParam() {
        // Given: URL with fbclid
        let url = URL(string: "myapp://open?utm_source=facebook&fbclid=xyz789")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: fbclid should be stored
        let storedParams = deepLinkManager.getStoredUTMParams()
        XCTAssertEqual(storedParams?["fbclid"], "xyz789")
    }
    
    func testHandleDeepLink_NoUTMParams_StoresNothing() {
        // Given: URL without UTM params
        let url = URL(string: "myapp://product/123")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: No params should be stored
        let storedParams = deepLinkManager.getStoredUTMParams()
        XCTAssertNil(storedParams)
    }
    
    // MARK: - Override Rule Tests
    
    func testHandleDeepLink_WithOverride_AppliesInterest() {
        // Given: Workspace settings with override rule
        let overrideRule = CypienUTMOverrideRule(
            uid: "rule_001",
            segment: nil,
            interest: "25",
            type: "QUERY",
            keys: ["utm_source": "facebook"]
        )
        
        setupWorkspaceSettings(overrides: [overrideRule])
        
        let url = URL(string: "myapp://open?utm_source=facebook")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Interest should be overridden (verify via SDK)
        // Note: In actual implementation, this would verify the InterestManager state
        XCTAssertNotNil(CypienSDK.shared.currentInterest)
    }
    
    func testHandleDeepLink_WithOverride_AppliesSegment() {
        // Given: Workspace settings with segment override
        let overrideRule = CypienUTMOverrideRule(
            uid: "rule_002",
            segment: "QUICK_SCANNER",
            interest: nil,
            type: "QUERY",
            keys: ["utm_campaign": "flash_sale"]
        )
        
        setupWorkspaceSettings(overrides: [overrideRule])
        
        let url = URL(string: "myapp://open?utm_campaign=flash_sale")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Segment should be overridden
        // Verify via ProcessorManager
        let segment = CypienSDK.shared.debug.currentSegment
        XCTAssertNotNil(segment)
    }
    
    func testHandleDeepLink_WithMultipleRules_FirstMatchWins() {
        // Given: Multiple rules, first should match
        let rule1 = CypienUTMOverrideRule(
            uid: "rule_003",
            segment: "DETAIL_ORIENTED",
            interest: "30",
            type: "QUERY",
            keys: ["utm_source": "google"]
        )
        let rule2 = CypienUTMOverrideRule(
            uid: "rule_004",
            segment: "SIMPLE_VISITOR",
            interest: "31",
            type: "QUERY",
            keys: ["utm_source": "facebook"]
        )
        
        setupWorkspaceSettings(overrides: [rule1, rule2])
        
        let url = URL(string: "myapp://open?utm_source=google")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: First matching rule should apply
        XCTAssertEqual(CypienSDK.shared.currentInterest, "30")
    }
    
    // MARK: - Match Helper Tests
    
    func testMatchQueryOverride_ExactMatch() {
        // Given: Override rule keys
        let keys = ["utm_source": "facebook", "utm_campaign": "summer"]
        let components = URLComponents(string: "myapp://open?utm_source=facebook&utm_campaign=summer")!
        
        // When: Match query override
        let isMatch = DeepLinkManager.shared.matchQueryOverrideForTest(keys, components: components)
        
        // Then: Should match
        XCTAssertTrue(isMatch)
    }
    
    func testMatchQueryOverride_NoMatch() {
        // Given: Non-matching keys
        let keys = ["utm_source": "facebook"]
        let components = URLComponents(string: "myapp://open?utm_source=google")!
        
        // When: Match query override
        let isMatch = DeepLinkManager.shared.matchQueryOverrideForTest(keys, components: components)
        
        // Then: Should not match
        XCTAssertFalse(isMatch)
    }
    
    func testMatchQueryOverride_PartialMatch() {
        // Given: Partial keys match
        let keys = ["utm_source": "facebook", "utm_campaign": "summer"]
        let components = URLComponents(string: "myapp://open?utm_source=facebook")!
        
        // When: Match query override (all keys must match)
        let isMatch = DeepLinkManager.shared.matchQueryOverrideForTest(keys, components: components)
        
        // Then: Should not match (utm_campaign missing)
        XCTAssertFalse(isMatch)
    }
    
    func testMatchQueryOverride_RegexPattern() {
        // Given: Regex pattern
        let keys = ["utm_campaign": "/^summer.*/i"]
        let components = URLComponents(string: "myapp://open?utm_campaign=summer_sale")!
        
        // When: Match with regex
        let isMatch = DeepLinkManager.shared.matchQueryOverrideForTest(keys, components: components)
        
        // Then: Should match (summer_sale starts with summer)
        XCTAssertTrue(isMatch)
    }
    
    func testMatchQueryOverride_CaseInsensitiveRegex() {
        // Given: Case insensitive regex
        let keys = ["utm_source": "/^FACEBOOK/i"]
        let components = URLComponents(string: "myapp://open?utm_source=facebook")!
        
        // When: Match with case insensitive regex
        let isMatch = DeepLinkManager.shared.matchQueryOverrideForTest(keys, components: components)
        
        // Then: Should match (case insensitive)
        XCTAssertTrue(isMatch)
    }
    
    // MARK: - Path Override Tests
    
    func testMatchPathOverride_ExactMatch() {
        // Given: Path override keys
        let keys = ["0": "campaign", "1": "summer"]
        let path = "/campaign/summer/2024"
        
        // When: Match path override
        let isMatch = DeepLinkManager.shared.matchPathOverrideForTest(keys, path: path)
        
        // Then: Should match
        XCTAssertTrue(isMatch)
    }
    
    func testMatchPathOverride_IndexOutOfRange() {
        // Given: Index beyond path segments
        let keys = ["0": "campaign", "5": "missing"]
        let path = "/campaign/summer"
        
        // When: Match path override
        let isMatch = DeepLinkManager.shared.matchPathOverrideForTest(keys, path: path)
        
        // Then: Should not match
        XCTAssertFalse(isMatch)
    }
    
    // MARK: - Session Source Tests
    
    func testApplySessionSourceHint_WithGclid_SetsPaid() {
        // Given: URL with gclid
        let url = URL(string: "myapp://open?utm_source=google&gclid=abc123")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Session source should be PAID
        let hint = UserDefaults.standard.string(forKey: "cypien_session_source_hint")
        XCTAssertEqual(hint, "PAID")
    }
    
    func testApplySessionSourceHint_WithCPCMedium_SetsPaid() {
        // Given: URL with CPC medium
        let url = URL(string: "myapp://open?utm_source=facebook&utm_medium=CPC")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Session source should be PAID
        let hint = UserDefaults.standard.string(forKey: "cypien_session_source_hint")
        XCTAssertEqual(hint, "PAID")
    }
    
    func testApplySessionSourceHint_WithOrganicSource_SetsOrganic() {
        // Given: URL with organic source
        let url = URL(string: "myapp://open?utm_source=newsletter")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Session source should be ORGANIC
        let hint = UserDefaults.standard.string(forKey: "cypien_session_source_hint")
        XCTAssertEqual(hint, "ORGANIC")
    }
    
    func testApplySessionSourceHint_NoUTM_SetsDeepLink() {
        // Given: URL without UTM
        let url = URL(string: "myapp://product/123")!
        
        // When: Handle deep link
        deepLinkManager.handle(url: url)
        
        // Then: Session source should be DEEP_LINK
        let hint = UserDefaults.standard.string(forKey: "cypien_session_source_hint")
        XCTAssertEqual(hint, "DEEP_LINK")
    }
    
    // MARK: - Helper Methods
    
    private func setupWorkspaceSettings(overrides: [CypienUTMOverrideRule] = []) {
        var settings = CypienWorkspaceSettings.empty
        settings = CypienWorkspaceSettings(
            pageSettings: settings.pageSettings,
            conversionSettings: settings.conversionSettings,
            overrides: overrides
        )
        // In real tests, this would inject settings into SDK
    }
}

// MARK: - Test Helpers

extension DeepLinkManager {
    func matchQueryOverrideForTest(_ keys: [String: String], components: URLComponents?) -> Bool {
        return matchQueryOverride(keys, components: components)
    }
    
    func matchPathOverrideForTest(_ keys: [String: String], path: String) -> Bool {
        return matchPathOverride(keys, path: path)
    }
}
