import XCTest
@testable import CypienSDK

final class WorkspaceSettingsFetcherTests: XCTestCase {
    func testLifecycleOwnsPrecedenceFreshnessFallbackAndPersistence() async throws {
        let suite = "io.cypien.sdk.workspace-lifecycle.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let cachedData = Data(#"{"workspaceSpace":"cached"}"#.utf8)
        let cachedSettings = try WorkspaceSettingsFetcher.decode(cachedData)
        let freshData = Data(#"{"workspaceSpace":"fresh"}"#.utf8)
        let freshSettings = try WorkspaceSettingsFetcher.decode(freshData)
        let manualSettings = try WorkspaceSettingsFetcher.decode(Data(#"{"workspaceSpace":"manual"}"#.utf8))
        var currentTime: TimeInterval = 10_000
        var useFallback = false
        var paths: [String] = []

        let fetcher = WorkspaceSettingsFetcher(
            workspaceId: "lifecycle",
            baseURL: URL(string: "https://example.test")!,
            defaults: defaults,
            now: { currentTime },
            endpointLoader: { path in
                paths.append(path)
                if useFallback {
                    return path.hasSuffix("mobile-settings")
                        ? .unavailable
                        : .success(freshSettings, freshData)
                }
                return .success(cachedSettings, cachedData)
            }
        )

        let emptyLoad = fetcher.load(manualSettings: nil)
        let firstRefresh = await emptyLoad.refresh()
        XCTAssertNil(emptyLoad.initial.workspaceSpace)
        XCTAssertEqual(firstRefresh?.workspaceSpace, "cached")

        currentTime += 1
        let freshCacheLoad = fetcher.load(manualSettings: nil)
        let freshCacheRefresh = await freshCacheLoad.refresh()
        XCTAssertEqual(freshCacheLoad.initial.workspaceSpace, "cached")
        XCTAssertNil(freshCacheRefresh)

        let manualLoad = fetcher.load(manualSettings: manualSettings)
        let manualRefresh = await manualLoad.refresh()
        XCTAssertEqual(manualLoad.initial.workspaceSpace, "manual")
        XCTAssertNil(manualRefresh)

        currentTime += 3_601
        useFallback = true
        let staleLoad = fetcher.load(manualSettings: nil)
        let staleRefresh = await staleLoad.refresh()
        XCTAssertEqual(staleLoad.initial.workspaceSpace, "cached")
        XCTAssertEqual(staleRefresh?.workspaceSpace, "fresh")
        XCTAssertEqual(paths, [
            "/script/workspace/mobile-settings",
            "/script/workspace/mobile-settings",
            "/script/workspace/conversion-settings"
        ])

        var debugPaths: [String] = []
        let debugFetcher = WorkspaceSettingsFetcher(
            workspaceId: "lifecycle",
            baseURL: URL(string: "https://example.test")!,
            defaults: defaults,
            debugMode: true,
            now: { currentTime },
            endpointLoader: { path in
                debugPaths.append(path)
                return .unauthorized
            }
        )
        let debugLoad = debugFetcher.load(manualSettings: nil)
        let debugRefresh = await debugLoad.refresh()
        XCTAssertEqual(debugLoad.initial.workspaceSpace, "fresh")
        XCTAssertNil(debugRefresh)
        XCTAssertEqual(debugPaths, ["/script/workspace/mobile-settings"])
    }

    func testWrappedSettingsDecodeAndCacheKeysAreWorkspaceScoped() throws {
        let data = Data(#"{"status":"success","data":{"space":"shop","contentSettings":{"descriptionEnabled":true,"slots":{}},"dynamicListings":[{"uid":"listing-1","segmentId":"42","templateType":"SLIDER","code":"<section>Products</section>","conditions":{"page":{"equals":"/products"},"device":{"mobile":true},"audience":{"segmentIds":[42,"43"],"mode":"include"}}}]}}"#.utf8)

        let settings = try WorkspaceSettingsFetcher.decode(data)

        XCTAssertEqual(settings.workspaceSpace, "shop")
        XCTAssertTrue(settings.contentSettings.descriptionEnabled)
        XCTAssertEqual(settings.dynamicListings.first?.uid, "listing-1")
        XCTAssertEqual(settings.dynamicListings.first?.html, "<section>Products</section>")
        XCTAssertEqual(settings.dynamicListings.first?.conditions?.screenEquals, "/products")
        XCTAssertEqual(settings.dynamicListings.first?.audience?.segmentIds, ["42", "43"])
        XCTAssertNotEqual(
            WorkspaceSettingsFetcher.cacheDataKey(for: "66"),
            WorkspaceSettingsFetcher.cacheDataKey(for: "67")
        )
    }

    func testProductionContentUsesGateway() {
        XCTAssertEqual(
            ContentManager.contentBaseURL(for: CypienConfig(workspaceId: "66")).host,
            "gateway.cypien.ai"
        )
        XCTAssertEqual(ContentManager.encodedPathComponent("sku/one"), "sku%2Fone")
    }

    func testErrorWrapperIsNotCachedAsEmptySettings() {
        let data = Data(#"{"status":"error","message":"unavailable"}"#.utf8)
        XCTAssertThrowsError(try WorkspaceSettingsFetcher.decode(data))
    }

    func testDynamicListingAudienceIncludeExcludeAndAllSegments() {
        let include = CypienDynamicListing(
            uid: "include", html: "x",
            audience: .init(segmentIds: ["42"], mode: "include")
        )
        let exclude = CypienDynamicListing(
            uid: "exclude", html: "x",
            audience: .init(segmentIds: ["42"], mode: "exclude")
        )
        let all = CypienDynamicListing(
            uid: "all", html: "x",
            audience: .init(allSegments: true)
        )

        XCTAssertTrue(DynamicContentManager.matchesAudience(include, currentInterest: "42", subInterests: []))
        XCTAssertFalse(DynamicContentManager.matchesAudience(exclude, currentInterest: "42", subInterests: []))
        XCTAssertTrue(DynamicContentManager.matchesAudience(all, currentInterest: nil, subInterests: []))
    }
}
