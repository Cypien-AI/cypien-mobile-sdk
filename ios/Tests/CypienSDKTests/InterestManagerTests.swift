import XCTest
@testable import CypienSDK

final class InterestManagerTests: XCTestCase {
    private var storage: StorageProvider!
    private var manager: InterestManager!
    private var settings = CypienWorkspaceSettings.empty

    override func setUp() {
        super.setUp()
        storage = StorageProvider(namespace: "io.cypien.sdk.interest-tests.\(UUID().uuidString)")
        manager = makeManager()
    }

    override func tearDown() {
        manager.reset()
        super.tearDown()
    }

    func testOverrideBecomesEffectiveAndComputesChildren() {
        settings = workspace(hierarchy: .init(interests: [
            .init(id: "30", name: "Parent"),
            .init(id: "31", name: "Second", parentId: "30", priority: 1),
            .init(id: "32", name: "First", parentId: "30", priority: 0)
        ]))

        manager.setOverride(interest: "30", durationDays: 30)

        XCTAssertEqual(manager.effectiveInterest, "30")
        XCTAssertEqual(manager.subInterests, ["32", "31"])
    }

    func testExpiredOverrideFallsBackToBackendInterest() {
        storeCache(.init(
            interest: "15",
            subInterests: [],
            updatedAt: Date().timeIntervalSince1970,
            lockedAt: nil
        ))
        manager = makeManager()
        manager.setOverride(interest: "30", durationDays: -1)

        XCTAssertEqual(manager.effectiveInterest, "15")
    }

    func testFreshCacheReturnsWithoutNetworkAndMarksReady() async {
        storeCache(.init(
            interest: "25",
            subInterests: ["26", "27"],
            updatedAt: Date().timeIntervalSince1970,
            lockedAt: nil
        ))
        manager = makeManager()

        let interest = await manager.fetchInterest()
        XCTAssertEqual(interest, "25")
        XCTAssertEqual(manager.subInterests, ["26", "27"])
        XCTAssertTrue(manager.isReady)
    }

    func testDetectInterestUsesInjectedLiveRules() {
        settings = workspace(rules: [
            .init(
                source: "onboarding",
                userType: "new_user",
                trigger: "category_selected",
                interestId: "35",
                interestName: "Tech Enthusiasts"
            )
        ])

        XCTAssertEqual(
            manager.detectInterest(source: "onboarding", userType: "new_user", trigger: "category_selected"),
            "Tech Enthusiasts"
        )
        XCTAssertEqual(manager.effectiveInterest, "35")
        XCTAssertNil(manager.detectInterest(source: "unknown", userType: "unknown", trigger: "unknown"))
    }

    func testComputeSubInterestsHandlesPrioritySecondIdsAndMissingHierarchy() {
        let hierarchy = CypienInterestHierarchy(interests: [
            .init(id: "10", secondId: "100", name: "Parent"),
            .init(id: "11", secondId: "110", name: "Second", parentId: "10", priority: 1),
            .init(id: "12", name: "First", parentId: "10", priority: 0)
        ])

        XCTAssertEqual(
            InterestManager.computeSubInterests(interestId: "100", hierarchy: hierarchy),
            ["12", "110"]
        )
        XCTAssertTrue(InterestManager.computeSubInterests(interestId: "10", hierarchy: nil).isEmpty)
    }

    func testOverrideNotifiesRegisteredCallbacks() {
        let callback = expectation(description: "interest callback")
        var received: String?
        manager.onInterestUpdated {
            received = $0
            callback.fulfill()
        }

        manager.setOverride(interest: "40", durationDays: 30)

        wait(for: [callback], timeout: 1)
        XCTAssertEqual(received, "40")
    }

    func testResetClearsRuntimeAndPersistedState() {
        manager.setOverride(interest: "50", durationDays: 30)
        manager.reset()
        let reloaded = makeManager()

        XCTAssertNil(manager.effectiveInterest)
        XCTAssertTrue(manager.subInterests.isEmpty)
        XCTAssertNil(reloaded.effectiveInterest)
        XCTAssertFalse(reloaded.isReady)
    }

    private func makeManager() -> InterestManager {
        InterestManager(
            storage: storage,
            config: CypienConfig(workspaceId: "test", debugMode: true),
            settingsProvider: { [weak self] in self?.settings ?? .empty }
        )
    }

    private func storeCache(_ data: InterestManager.InterestCacheData) {
        storage.defaults.setData(
            key: "cypien_interest_data_v2_test",
            value: try! JSONEncoder().encode(data)
        )
    }

    private func workspace(
        hierarchy: CypienInterestHierarchy? = nil,
        rules: [CypienInterestDetectRule] = []
    ) -> CypienWorkspaceSettings {
        CypienWorkspaceSettings(
            pageSettings: .init(excludePaths: [], pages: []),
            conversionSettings: .init(),
            interestHierarchy: hierarchy,
            interestDetectRules: rules
        )
    }
}
