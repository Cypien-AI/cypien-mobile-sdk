import XCTest
import WebKit
@testable import CypienSDK

final class RemoteControlAndDiagnosticsTests: XCTestCase {

    // MARK: - RemoteConfig Decoding & Defaults

    func testRemoteConfigDefaultsWhenOmitted() throws {
        let settings = try WorkspaceSettingsFetcher.decode(Data(#"{"workspaceSpace":"shop"}"#.utf8))
        let rc = settings.remoteConfig

        XCTAssertTrue(rc.sdkEnabled)
        XCTAssertTrue(rc.effectiveEnabled)
        XCTAssertTrue(rc.modules.tracking)
        XCTAssertTrue(rc.modules.experiments)
        XCTAssertTrue(rc.modules.recommendations)
        XCTAssertTrue(rc.modules.inAppGenUi)
        XCTAssertTrue(rc.modules.studioPairing)
        XCTAssertEqual(rc.disabledSdkVersions, [])
        XCTAssertEqual(rc.disabledAppVersions, [])
        XCTAssertEqual(rc.flushIntervalSec, 15.0)
        XCTAssertEqual(rc.maxBatchSize, 50)
        XCTAssertEqual(rc.sampleRate, 1.0)
        XCTAssertEqual(rc.inAppCooldownSec, 0.0)
        XCTAssertEqual(rc.debugDeviceIds, [])
        XCTAssertNil(rc.webViewBridgeOverrideJs)
    }

    func testRemoteConfigDecodesFullPayloadAndEffectiveEnabled() throws {
        let json = """
        {
          "status": "success",
          "data": {
            "effectiveEnabled": false,
            "remoteConfig": {
              "sdkEnabled": true,
              "modules": {
                "tracking": true,
                "experiments": false,
                "recommendations": true,
                "inAppGenUi": false,
                "studioPairing": false
              },
              "disabledSdkVersions": ["1.9.0", "2.0.0-beta"],
              "disabledAppVersions": ["3.1.4"],
              "flushIntervalSec": 30,
              "maxBatchSize": 25,
              "sampleRate": 0.25,
              "inAppCooldownSec": 120,
              "debugDeviceIds": ["dev-abc", "dev-xyz"],
              "webViewBridgeOverrideJs": "window.cypienGenUi.v2 = true;"
            }
          }
        }
        """
        let settings = try WorkspaceSettingsFetcher.decode(Data(json.utf8))
        let rc = settings.remoteConfig

        XCTAssertTrue(rc.sdkEnabled)
        XCTAssertFalse(rc.effectiveEnabled)
        XCTAssertTrue(rc.modules.tracking)
        XCTAssertFalse(rc.modules.experiments)
        XCTAssertTrue(rc.modules.recommendations)
        XCTAssertFalse(rc.modules.inAppGenUi)
        XCTAssertFalse(rc.modules.studioPairing)
        XCTAssertEqual(rc.disabledSdkVersions, ["1.9.0", "2.0.0-beta"])
        XCTAssertEqual(rc.disabledAppVersions, ["3.1.4"])
        XCTAssertEqual(rc.flushIntervalSec, 30.0)
        XCTAssertEqual(rc.maxBatchSize, 25)
        XCTAssertEqual(rc.sampleRate, 0.25)
        XCTAssertEqual(rc.inAppCooldownSec, 120.0)
        XCTAssertEqual(rc.debugDeviceIds, ["dev-abc", "dev-xyz"])
        XCTAssertEqual(rc.webViewBridgeOverrideJs, "window.cypienGenUi.v2 = true;")
    }

    // MARK: - Kill-Switch, Version Blocking, Per-Module Toggles

    func testKillSwitchAndVersionBlocking() {
        let disabledSdk = CypienRemoteConfig(sdkEnabled: false)
        XCTAssertFalse(disabledSdk.isSdkEnabled(sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertFalse(disabledSdk.isModuleEnabled(.tracking, sdkVersion: "2.0.0", appVersion: "1.0.0"))

        let disabledEffective = CypienRemoteConfig(effectiveEnabled: false)
        XCTAssertFalse(disabledEffective.isSdkEnabled(sdkVersion: "2.0.0", appVersion: "1.0.0"))

        let blockedVersions = CypienRemoteConfig(
            disabledSdkVersions: ["2.0.0"],
            disabledAppVersions: ["4.2.0"]
        )
        XCTAssertFalse(blockedVersions.isSdkEnabled(sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertFalse(blockedVersions.isSdkEnabled(sdkVersion: "2.1.0", appVersion: "4.2.0"))
        XCTAssertTrue(blockedVersions.isSdkEnabled(sdkVersion: "2.1.0", appVersion: "4.2.1"))
    }

    func testPerModuleTogglesAndRemoteDebugMode() {
        let rc = CypienRemoteConfig(
            modules: CypienRemoteModulesConfig(
                tracking: true,
                experiments: false,
                recommendations: true,
                inAppGenUi: false,
                studioPairing: true
            ),
            debugDeviceIds: ["qa-device-1"]
        )

        XCTAssertTrue(rc.isModuleEnabled(.tracking, sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertFalse(rc.isModuleEnabled(.experiments, sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertTrue(rc.isModuleEnabled(.recommendations, sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertFalse(rc.isModuleEnabled(.inAppGenUi, sdkVersion: "2.0.0", appVersion: "1.0.0"))
        XCTAssertTrue(rc.isModuleEnabled(.studioPairing, sdkVersion: "2.0.0", appVersion: "1.0.0"))

        XCTAssertTrue(rc.isRemoteDebugEnabled(deviceId: "qa-device-1"))
        XCTAssertFalse(rc.isRemoteDebugEnabled(deviceId: "prod-device-9"))
        XCTAssertFalse(rc.isRemoteDebugEnabled(deviceId: nil))
    }

    func testDeterministicSampling() {
        let full = CypienRemoteConfig(sampleRate: 1.0)
        XCTAssertTrue(full.shouldSample(identifier: "visitor-1"))

        let zero = CypienRemoteConfig(sampleRate: 0.0)
        XCTAssertFalse(zero.shouldSample(identifier: "visitor-1"))

        let half = CypienRemoteConfig(sampleRate: 0.5)
        let first = half.shouldSample(identifier: "visitor-stable-42")
        for _ in 0..<20 {
            XCTAssertEqual(half.shouldSample(identifier: "visitor-stable-42"), first)
        }
        // Across 200 distinct visitors at 0.5 rate, roughly half should be sampled
        let sampledCount = (0..<200).filter { half.shouldSample(identifier: "visitor-\($0)") }.count
        XCTAssertGreaterThan(sampledCount, 60)
        XCTAssertLessThan(sampledCount, 140)
    }

    // MARK: - Config URL Query Params

    func testConfigEndpointAppendsVersionAndDeviceQueryParams() throws {
        let fetcher = WorkspaceSettingsFetcher(
            workspaceId: "66",
            endpointURL: URL(string: "https://gateway.cypien.ai/sdk/v1/collect")!,
            sdkVersion: "2.0.0",
            appVersion: "3.4.5",
            deviceId: "anon-device-99"
        )
        let url = try XCTUnwrap(fetcher.buildEndpointURL(for: "/sdk/v1/config"))
        let comps = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let items = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })

        XCTAssertEqual(comps.path, "/sdk/v1/config")
        XCTAssertEqual(items["sdkVersion"], "2.0.0")
        XCTAssertEqual(items["appVersion"], "3.4.5")
        XCTAssertEqual(items["deviceId"], "anon-device-99")
    }

    // MARK: - OTA WebView Bridge Override & Cooldown

    private final class DummyHandler: NSObject, WKScriptMessageHandler {
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
    }

    func testOtaWebViewBridgeOverrideInjectedAfterBuiltInShim() {
        let handler = DummyHandler()
        let defaultWebView = CypienGenUiWebViewFactory.makeWebView(handler: handler)
        XCTAssertEqual(defaultWebView.configuration.userContentController.userScripts.count, 1)

        let overrideJs = "window.cypienGenUi.hotfix = function() { return 'patched'; };"
        let patchedWebView = CypienGenUiWebViewFactory.makeWebView(
            handler: handler,
            bridgeOverrideJs: overrideJs
        )
        let scripts = patchedWebView.configuration.userContentController.userScripts
        XCTAssertEqual(scripts.count, 2)
        XCTAssertTrue(scripts[0].source.contains("window.cypienGenUi"))
        XCTAssertEqual(scripts[1].source, overrideJs)
    }

    func testInAppModuleGatingAndGlobalCooldown() {
        var enabled = false
        var nowSec: TimeInterval = 1_000
        var emittedEvents: [String] = []
        let presenter = CypienInAppPresenter(
            workspaceId: "66",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            eventEmitter: { event, _ in emittedEvents.append(event) },
            isEnabledProvider: { enabled },
            cooldownSecProvider: { 60.0 },
            now: { nowSec }
        )

        let msg = CypienInAppMessage(layerUid: "layer-1", name: "Promo", presentation: .popup, html: "<p>Hi</p>", maxShowCount: 0, cooldownHours: 0)
        presenter.present(msg)
        XCTAssertTrue(emittedEvents.isEmpty, "Disabled inAppGenUi module must block presentation")

        enabled = true
        presenter.present(msg)
        XCTAssertEqual(emittedEvents.count, 1)

        // Within 60s global cooldown -> suppressed
        nowSec += 30
        presenter.present(msg)
        XCTAssertEqual(emittedEvents.count, 1)

        // After 60s cooldown -> allowed
        nowSec += 35
        presenter.present(msg)
        XCTAssertEqual(emittedEvents.count, 2)
    }

    func testStudioPairingModuleGating() {
        var enabled = false
        let studio = CypienStudioPairing(
            workspaceId: "66",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            presenter: nil,
            isEnabledProvider: { enabled }
        )

        XCTAssertFalse(studio.handleDeepLink(URL(string: "cypien-studio?session=tok-1")!))
        XCTAssertFalse(studio.isPaired)

        enabled = true
        XCTAssertTrue(studio.handleDeepLink(URL(string: "cypien-studio?session=tok-1")!))
        XCTAssertTrue(studio.isPaired)
        studio.unpair()
    }

    // MARK: - Throttled Remote Diagnostics

    func testDiagnosticsRateLimitsToTenPerMinuteAndBuildsPiiFreePayload() throws {
        var currentTime: TimeInterval = 5_000
        var capturedRequests: [URLRequest] = []
        let diagnostics = CypienDiagnostics(
            baseURL: URL(string: "https://gateway.cypien.ai/sdk/v1/collect")!,
            apiKey: "test-key",
            sdkVersion: "2.0.0",
            appVersion: "1.2.3",
            osVersion: "18.0",
            deviceIdProvider: { "device-hash-1" },
            screenNameProvider: { "CheckoutScreen" },
            now: { currentTime },
            sender: { capturedRequests.append($0) }
        )

        // First 10 reports within 60s succeed
        for i in 0..<10 {
            XCTAssertTrue(diagnostics.report(
                module: "emitter",
                severity: .error,
                errorCode: "HTTP_500",
                message: "Batch \(i) failed"
            ))
        }
        // 11th within same minute is throttled
        XCTAssertFalse(diagnostics.report(
            module: "emitter",
            severity: .error,
            errorCode: "HTTP_500",
            message: "Batch 10 should be dropped"
        ))
        XCTAssertEqual(capturedRequests.count, 10)

        // Verify payload fields on first request
        let firstReq = try XCTUnwrap(capturedRequests.first)
        XCTAssertEqual(firstReq.url?.absoluteString, "https://gateway.cypien.ai/sdk/v1/diagnostics")
        XCTAssertEqual(firstReq.httpMethod, "POST")
        XCTAssertEqual(firstReq.value(forHTTPHeaderField: "X-Cypien-Api-Key"), "test-key")
        let body = try XCTUnwrap(firstReq.httpBody)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["module"] as? String, "emitter")
        XCTAssertEqual(json["severity"] as? String, "error")
        XCTAssertEqual(json["errorCode"] as? String, "HTTP_500")
        XCTAssertEqual(json["message"] as? String, "Batch 0 failed")
        XCTAssertEqual(json["sdkVersion"] as? String, "2.0.0")
        XCTAssertEqual(json["appVersion"] as? String, "1.2.3")
        XCTAssertEqual(json["osVersion"] as? String, "18.0")
        XCTAssertEqual(json["deviceId"] as? String, "device-hash-1")
        XCTAssertEqual(json["screenName"] as? String, "CheckoutScreen")

        // Advance past 60s sliding window -> next report accepted
        currentTime += 61
        XCTAssertTrue(diagnostics.report(
            module: "inAppGenUi",
            severity: .warn,
            errorCode: "WEBVIEW_TIMEOUT",
            message: "Timed out loading HTML"
        ))
        XCTAssertEqual(capturedRequests.count, 11)
    }
}
