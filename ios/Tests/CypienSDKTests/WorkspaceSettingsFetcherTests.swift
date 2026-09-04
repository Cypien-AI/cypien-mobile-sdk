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
        var installedSpaces: [String] = []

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

        let emptyLoad = fetcher.load(
            manualSettings: nil,
            installFreshSettings: { installedSpaces.append($0.workspaceSpace ?? "") }
        )
        let firstRefresh = await emptyLoad.refresh()
        XCTAssertNil(emptyLoad.initial.workspaceSpace)
        XCTAssertEqual(firstRefresh?.workspaceSpace, "cached")
        XCTAssertEqual(installedSpaces, ["cached"])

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
        let staleLoad = fetcher.load(
            manualSettings: nil,
            installFreshSettings: { installedSpaces.append($0.workspaceSpace ?? "") }
        )
        let staleRefresh = await staleLoad.refresh()
        XCTAssertEqual(staleLoad.initial.workspaceSpace, "cached")
        XCTAssertEqual(staleRefresh?.workspaceSpace, "fresh")
        XCTAssertEqual(installedSpaces, ["cached", "fresh"])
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

    func testRemoteGeoZonesDecodeFromDashboardSettings() throws {
        let data = Data(#"{"geoZones":[{"zone_id":"IST_AIRPORT","name":"İstanbul Havalimanı","type":"circle","latitude":41.2753,"longitude":28.7519,"radius_m":500,"priority":100,"triggers":["enter","exit","dwell"],"enabled":true}]}"#.utf8)

        let zone = try XCTUnwrap(WorkspaceSettingsFetcher.decode(data).geoZones.first)

        XCTAssertEqual(zone.zoneId, "IST_AIRPORT")
        XCTAssertEqual(zone.name, "İstanbul Havalimanı")
        XCTAssertEqual(zone.type, "circle")
        XCTAssertEqual(zone.latitude, 41.2753)
        XCTAssertEqual(zone.longitude, 28.7519)
        XCTAssertEqual(zone.radiusMeters, 500)
        XCTAssertEqual(zone.priority, 100)
        XCTAssertEqual(zone.triggers, ["enter", "exit", "dwell"])
        XCTAssertTrue(zone.enabled)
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

    func testVersionedTelemetrySettingsValidateAndExposeControls() throws {
        let data = Data(#"{"mobileSettings":{"revision":7,"checksum":"a1bd0e63da966556b84304f16d8d0d9d7306f1fae396da42463bb257dab6fb11","expiresAt":"2099-01-01T00:00:00.000Z","telemetryEnabled":false,"locationEnabled":true,"automaticEvents":{"app_first_open":true,"session_start":true,"app_foreground":true,"app_background":true,"screen_view":true,"sdk_initialized":true}}}"#.utf8)

        let settings = try WorkspaceSettingsFetcher.decode(data)

        XCTAssertEqual(settings.mobileSettings.revision, 7)
        XCTAssertFalse(settings.mobileSettings.telemetryEnabled)
        XCTAssertTrue(settings.mobileSettings.locationEnabled)
        XCTAssertTrue(settings.mobileSettings.isAutomaticEventEnabled("app_first_open"))
        XCTAssertTrue(settings.mobileSettings.isAutomaticEventEnabled("first_visit"))
    }

    func testPartialTelemetrySettingsAreRejected() {
        let data = Data(#"{"mobileSettings":{"revision":7,"checksum":"bad"}}"#.utf8)
        XCTAssertThrowsError(try WorkspaceSettingsFetcher.decode(data))
    }

    func testPropertySanitizerDropsSensitiveAndUnsupportedValues() {
        let result = PropertySanitizer.sanitize([
            "plan": "pro",
            "password": "secret",
            "accessToken": "secret",
            "date": Date(),
            "nested": ["ok": true]
        ])

        XCTAssertEqual(result["plan"] as? String, "pro")
        XCTAssertNil(result["password"])
        XCTAssertNil(result["accessToken"])
        XCTAssertNil(result["date"])
        XCTAssertEqual((result["nested"] as? [String: Any])?["ok"] as? Bool, true)
    }

    func testStaleOrExpiredRevisionsKeepLastKnownGoodSettings() async throws {
        let suite = "io.cypien.sdk.workspace-telemetry-revisions.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let activeData = telemetryData(revision: 8)
        defaults.set(activeData, forKey: WorkspaceSettingsFetcher.cacheDataKey(for: "66"))
        defaults.set(1_000.0, forKey: WorkspaceSettingsFetcher.cacheTTLKey(for: "66"))
        var remoteData = telemetryData(revision: 7)
        var remote = try WorkspaceSettingsFetcher.decode(remoteData)
        let fetcher = WorkspaceSettingsFetcher(
            workspaceId: "66",
            baseURL: URL(string: "https://example.test")!,
            defaults: defaults,
            now: { 10_000 },
            endpointLoader: { _ in .success(remote, remoteData) }
        )

        let staleResult = await fetcher.fetch()
        XCTAssertNil(staleResult)
        XCTAssertEqual(fetcher.cachedSettings()?.mobileSettings.revision, 8)

        remoteData = telemetryData(revision: 9, expiresAt: "2000-01-01T00:00:00.000Z")
        remote = try WorkspaceSettingsFetcher.decode(remoteData)
        let expiredResult = await fetcher.fetch()
        XCTAssertNil(expiredResult)
        XCTAssertEqual(fetcher.cachedSettings()?.mobileSettings.revision, 8)
    }

    private func telemetryData(revision: Int, expiresAt: String = "2099-01-01T00:00:00.000Z") -> Data {
        Data(#"{"mobileSettings":{"revision":\#(revision),"checksum":"a1bd0e63da966556b84304f16d8d0d9d7306f1fae396da42463bb257dab6fb11","expiresAt":"\#(expiresAt)","telemetryEnabled":false,"locationEnabled":true,"automaticEvents":{"app_first_open":true,"session_start":true,"app_foreground":true,"app_background":true,"screen_view":true,"sdk_initialized":true}}}"#.utf8)
    }

}
