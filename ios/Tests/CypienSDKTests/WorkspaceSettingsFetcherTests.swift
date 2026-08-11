import XCTest
@testable import CypienSDK

final class WorkspaceSettingsFetcherTests: XCTestCase {
    func testWrappedSettingsDecodeAndCacheKeysAreWorkspaceScoped() throws {
        let data = Data(#"{"status":"success","data":{"space":"shop","contentSettings":{"descriptionEnabled":true,"slots":{}}}}"#.utf8)

        let settings = try WorkspaceSettingsFetcher.decode(data)

        XCTAssertEqual(settings.workspaceSpace, "shop")
        XCTAssertTrue(settings.contentSettings.descriptionEnabled)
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
}
