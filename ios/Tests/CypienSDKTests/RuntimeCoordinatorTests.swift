import XCTest
@testable import CypienSDK

final class RuntimeCoordinatorTests: XCTestCase {
    private var installedSettings = CypienWorkspaceSettings.empty
    private var deepLinkCalls: [(URL, Bool)] = []
    private var storage: StorageProvider!
    private var screenManager: ScreenManager!
    private var interestManager: InterestManager!
    private var searchManager: SearchManager!
    private var dynamicContentManager: DynamicContentManager!
    private var triggerManager: TriggerManager!
    private var runtime: RuntimeCoordinator!

    override func setUp() {
        super.setUp()
        Cypien.shared.optIn()

        let config = CypienConfig(
            workspaceId: "runtime-tests",
            endpointURL: URL(string: "https://example.test/v1/track")!
        )
        storage = StorageProvider(namespace: "io.cypien.sdk.runtime-tests.\(UUID().uuidString)")
        screenManager = ScreenManager { [weak self] in self?.installedSettings ?? .empty }
        interestManager = InterestManager(
            storage: storage,
            config: config,
            settingsProvider: { [weak self] in self?.installedSettings ?? .empty }
        )
        searchManager = SearchManager()
        dynamicContentManager = DynamicContentManager()
        triggerManager = TriggerManager()
        runtime = RuntimeCoordinator(
            screenManager: screenManager,
            interestManager: interestManager,
            searchManager: searchManager,
            contentManager: ContentManager(config: config),
            dynamicContentManager: dynamicContentManager,
            triggerManager: triggerManager,
            installSettings: { [weak self] settings in
                self?.installedSettings = settings
                Cypien.shared.workspaceSettings = settings
            },
            handleDeepLink: { [weak self] url, trackScreen in
                self?.deepLinkCalls.append((url, trackScreen))
            }
        )
        runtime.settingsDidInstall(.empty, pendingDeepLink: nil)
    }

    override func tearDown() {
        triggerManager.reset()
        dynamicContentManager.reset()
        interestManager.reset()
        searchManager.reset()
        runtime.settingsDidInstall(.empty, pendingDeepLink: nil)
        super.tearDown()
    }

    func testScreenReactionOrderAndSessionReset() {
        let settings = experienceSettings()
        var reactions: [String] = []
        triggerManager.onTrigger { _ in reactions.append("trigger") }
        dynamicContentManager.onAction { _ in reactions.append("dynamic") }
        runtime.settingsDidInstall(settings, pendingDeepLink: nil)

        screenManager.trackScreen("first", title: nil, params: nil)
        screenManager.trackScreen("home", title: nil, params: nil)
        searchManager.track(query: "boots", screenType: "SEARCH")
        runtime.screenDidChange("home", screenType: .home)

        XCTAssertEqual(reactions, ["trigger", "dynamic"])
        XCTAssertEqual(screenManager.currentScreen?.previousScreen, "first")
        XCTAssertEqual(searchManager.getSearchTracks().count, 1)

        runtime.sessionDidStart()

        XCTAssertNil(screenManager.currentScreen?.previousScreen)
        XCTAssertEqual(searchManager.getSearchTracks().count, 0)
        runtime.screenDidChange("home", screenType: .home)
        XCTAssertEqual(reactions, ["trigger", "dynamic", "trigger", "dynamic"])
    }

    func testSettingsInstallRefreshesDerivedStateReplaysLinkAndReevaluatesScreen() {
        runtime.settingsDidInstall(
            workspace(hierarchy: .init(interests: [.init(id: "parent", name: "Parent")])),
            pendingDeepLink: nil
        )
        interestManager.setOverride(interest: "parent", durationDays: 30)
        XCTAssertTrue(interestManager.subInterests.isEmpty)
        screenManager.trackScreen("home", title: nil, params: nil)

        var reactions: [String] = []
        triggerManager.onTrigger { _ in reactions.append("trigger") }
        dynamicContentManager.onAction { _ in reactions.append("dynamic") }
        let pending = URL(string: "myapp://home?utm_source=test")!

        runtime.settingsDidInstall(
            experienceSettings(hierarchy: .init(interests: [
                .init(id: "parent", name: "Parent"),
                .init(id: "child", name: "Child", parentId: "parent", priority: 0)
            ])),
            pendingDeepLink: pending
        )

        XCTAssertEqual(interestManager.subInterests, ["child"])
        XCTAssertEqual(deepLinkCalls.count, 1)
        XCTAssertEqual(deepLinkCalls.first?.0, pending)
        XCTAssertEqual(deepLinkCalls.first?.1, false)
        XCTAssertEqual(reactions, ["trigger", "dynamic"])
    }

    private func experienceSettings(hierarchy: CypienInterestHierarchy? = nil) -> CypienWorkspaceSettings {
        workspace(
            hierarchy: hierarchy,
            dynamicContents: [
                .init(uid: UUID().uuidString, action: "show", slotTag: "hero")
            ],
            triggers: [
                .init(
                    uid: UUID().uuidString,
                    type: "banner",
                    content: .init(title: "Hello"),
                    maxShowCount: 0,
                    cooldownHours: 0
                )
            ]
        )
    }

    private func workspace(
        hierarchy: CypienInterestHierarchy? = nil,
        dynamicContents: [CypienDynamicContentRule] = [],
        triggers: [CypienTriggerConfig] = []
    ) -> CypienWorkspaceSettings {
        CypienWorkspaceSettings(
            pageSettings: .init(pages: []),
            conversionSettings: .init(),
            interestHierarchy: hierarchy,
            dynamicContents: dynamicContents,
            triggers: triggers
        )
    }
}
