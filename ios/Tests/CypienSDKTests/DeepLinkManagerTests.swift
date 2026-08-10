import XCTest
@testable import CypienSDK

final class DeepLinkManagerTests: XCTestCase {
    private var manager: DeepLinkManager!
    private var storage: StorageProvider!
    private var previousStorage: StorageProvider?
    private var previousInterestManager: InterestManager?
    private var previousSettings: CypienWorkspaceSettings!

    override func setUp() {
        super.setUp()
        let sdk = Cypien.shared
        previousStorage = sdk.storage
        previousInterestManager = sdk.interestManager
        previousSettings = sdk.workspaceSettings
        storage = StorageProvider(namespace: "io.cypien.sdk.deeplink-tests.\(UUID().uuidString)")
        sdk.storage = storage
        sdk.interestManager = nil
        sdk.workspaceSettings = .empty
        manager = DeepLinkManager(syncOverrides: false)
        ProcessorManager.shared.resetForNewSession()
    }

    override func tearDown() {
        let sdk = Cypien.shared
        sdk.storage = previousStorage
        sdk.interestManager = previousInterestManager
        sdk.workspaceSettings = previousSettings
        ProcessorManager.shared.resetForNewSession()
        super.tearDown()
    }

    func testHandleStoresAllTrackingParameters() {
        manager.handle(url: URL(string: "myapp://open?utm_source=facebook&utm_medium=cpc&utm_campaign=summer&utm_content=hero&utm_term=shoes&gclid=g-1&fbclid=f-1")!)

        XCTAssertEqual(manager.getStoredUTMParams(), [
            "utm_source": "facebook",
            "utm_medium": "cpc",
            "utm_campaign": "summer",
            "utm_content": "hero",
            "utm_term": "shoes",
            "gclid": "g-1",
            "fbclid": "f-1"
        ])
    }

    func testHandleWithoutTrackingParametersClearsPreviousValues() {
        manager.handle(url: URL(string: "myapp://open?utm_source=facebook")!)
        manager.handle(url: URL(string: "myapp://product/123")!)
        XCTAssertNil(manager.getStoredUTMParams())
    }

    func testSessionSourceHintsCoverPaidOrganicAndDeepLink() {
        manager.handle(url: URL(string: "myapp://open?gclid=abc")!)
        XCTAssertEqual(sourceHint(), CypienSessionSource.paid.rawValue)

        manager.handle(url: URL(string: "myapp://open?utm_source=newsletter")!)
        XCTAssertEqual(sourceHint(), CypienSessionSource.organic.rawValue)

        manager.handle(url: URL(string: "myapp://product/123")!)
        XCTAssertEqual(sourceHint(), CypienSessionSource.deepLink.rawValue)
    }

    func testQueryOverrideRequiresEveryKey() {
        let keys = ["utm_source": "facebook", "utm_campaign": "summer"]
        XCTAssertTrue(manager.matchQueryOverride(
            keys,
            components: URLComponents(string: "myapp://open?utm_source=facebook&utm_campaign=summer")
        ))
        XCTAssertFalse(manager.matchQueryOverride(
            keys,
            components: URLComponents(string: "myapp://open?utm_source=facebook")
        ))
    }

    func testQueryOverrideRejectsMismatches() {
        XCTAssertFalse(manager.matchQueryOverride(
            ["utm_source": "facebook"],
            components: URLComponents(string: "myapp://open?utm_source=google")
        ))
    }

    func testQueryOverrideSupportsCaseInsensitiveRegex() {
        XCTAssertTrue(manager.matchQueryOverride(
            ["utm_campaign": "/^SUMMER.*/i"],
            components: URLComponents(string: "myapp://open?utm_campaign=summer_sale")
        ))
    }

    func testPathOverrideMatchesIndexedSegmentsAndRejectsMissingIndexes() {
        XCTAssertTrue(manager.matchPathOverride(
            ["0": "campaign", "1": "summer"],
            path: "/campaign/summer/2026"
        ))
        XCTAssertFalse(manager.matchPathOverride(["5": "missing"], path: "/campaign/summer"))
    }

    func testMatchingOverrideAppliesSegment() {
        Cypien.shared.workspaceSettings = settings(overrides: [
            .init(
                uid: "segment",
                segment: "QUICK_SCANNER",
                interest: nil,
                type: "QUERY",
                keys: ["utm_campaign": "flash"]
            )
        ])

        manager.handle(url: URL(string: "myapp://open?utm_campaign=flash")!)
        XCTAssertEqual(ProcessorManager.shared.latestSegment?.dominantSegment, .quickScanner)
    }

    func testOnlyFirstMatchingOverrideApplies() {
        Cypien.shared.workspaceSettings = settings(overrides: [
            .init(uid: "first", segment: "DETAIL_ORIENTED", interest: nil, type: "QUERY", keys: ["utm_source": "google"]),
            .init(uid: "second", segment: "SIMPLE_VISITOR", interest: nil, type: "QUERY", keys: ["utm_source": "google"])
        ])

        manager.handle(url: URL(string: "myapp://open?utm_source=google")!)
        XCTAssertEqual(ProcessorManager.shared.latestSegment?.dominantSegment, .detailOriented)
    }

    func testInterestOverrideRequiresAndAppliesChildInterest() {
        let hierarchy = CypienInterestHierarchy(interests: [
            .init(id: "30", name: "Parent"),
            .init(id: "31", name: "Child", parentId: "30")
        ])
        let settings = CypienWorkspaceSettings(
            pageSettings: .init(excludePaths: [], pages: []),
            conversionSettings: .init(),
            interestHierarchy: hierarchy,
            overrides: [
                .init(uid: "interest", segment: nil, interest: "31", type: "QUERY", keys: ["utm_source": "email"])
            ]
        )
        Cypien.shared.workspaceSettings = settings
        let interestManager = InterestManager(
            storage: storage,
            config: testConfig(),
            settingsProvider: { settings }
        )
        interestManager.setOverride(interest: "30", durationDays: 30)
        Cypien.shared.interestManager = interestManager

        manager.handle(url: URL(string: "myapp://open?utm_source=email")!)
        XCTAssertEqual(interestManager.effectiveInterest, "31")
    }

    private func sourceHint() -> String? {
        storage.memory.get(key: "cypien_session_source_hint")
    }

    private func settings(overrides: [CypienUTMOverrideRule]) -> CypienWorkspaceSettings {
        CypienWorkspaceSettings(
            pageSettings: .init(excludePaths: [], pages: []),
            conversionSettings: .init(),
            overrides: overrides
        )
    }

    private func testConfig() -> CypienConfig {
        CypienConfig(workspaceId: "test", workspaceSettings: .empty, debugMode: true)
    }
}
