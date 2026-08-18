import XCTest
@testable import CypienSDK

final class WorkspaceSettingsFetcherTests: XCTestCase {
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
