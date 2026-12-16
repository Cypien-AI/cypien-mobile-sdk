import XCTest
@testable import CypienSDK

final class ExperimentV2Tests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "io.cypien.sdk.tests.expv2.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: - Cross-Platform Murmur3_32 Vectors (Web cypien-cro-client-script parity)

    func testMurmur3_32MatchesWebClientScriptVectors() {
        let vectors: [(input: String, expectedHash: UInt32, expectedBucket: Int)] = [
            ("", 0, 0),
            ("a", 1009084850, 4850),
            ("ab", 2613040991, 991),
            ("abc", 3017643002, 3002),
            ("abcd", 1139631978, 1978),
            ("hello", 613153351, 3351),
            ("exp-1:rev-1:salt-1:visitor-123", 1882589876, 9876),
            ("exp_pdp_cta:rev_2:s_abc:550e8400-e29b-41d4-a716-446655440000", 334234723, 4723),
            ("exp-tr:rev-1:türkçe-ğüşöçıİ:visitor-42", 947583402, 3402),
            ("cypien_mobile_test:rev_10:salt_xyz:user_999", 2873190306, 306),
        ]

        for vector in vectors {
            let actualHash = MurmurHash3.hash32UTF8(vector.input)
            let actualBucket = MurmurHash3.bucketBps(vector.input)
            XCTAssertEqual(actualHash, vector.expectedHash, "Hash mismatch for input '\(vector.input)'")
            XCTAssertEqual(actualBucket, vector.expectedBucket, "Bucket mismatch for input '\(vector.input)'")
        }
    }

    func testAutoRevisionLineageSaltResolution() {
        let resolved = MurmurHash3.resolveAssignmentLineage(
            revisionUid: "rev-new",
            assignmentSalt: "~cypien-auto-v1:rev-origin:salt-origin"
        )
        XCTAssertEqual(resolved.revisionUid, "rev-origin")
        XCTAssertEqual(resolved.assignmentSalt, "salt-origin")

        let plain = MurmurHash3.resolveAssignmentLineage(
            revisionUid: "rev-1",
            assignmentSalt: "salt-1"
        )
        XCTAssertEqual(plain.revisionUid, "rev-1")
        XCTAssertEqual(plain.assignmentSalt, "salt-1")
    }

    func testDeterministicAssignmentTrafficAllocationAndArms() {
        let control = ExperimentV2Arm(uid: "arm-c", key: "control", name: "Control", isControl: true, weightBps: 5000, sortOrder: 0)
        let variant = ExperimentV2Arm(uid: "arm-v", key: "variant", name: "Variant", isControl: false, weightBps: 5000, sortOrder: 1)

        // "exp_pdp_cta:rev_2:s_abc:550e8400-e29b-41d4-a716-446655440000" -> bucket 4723
        let assigned = MurmurHash3.assign(
            experimentUid: "exp_pdp_cta",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            visitorId: "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps: 10_000,
            arms: [control, variant]
        )
        XCTAssertEqual(
            assigned,
            .assigned(hash: 334234723, bucket: 4723, normalizedBucket: 4723, arm: control)
        )

        // Traffic allocation 4000 -> bucket 4723 >= 4000 -> notEnrolled
        let notEnrolled = MurmurHash3.assign(
            experimentUid: "exp_pdp_cta",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            visitorId: "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps: 4000,
            arms: [control, variant]
        )
        XCTAssertEqual(notEnrolled, .notEnrolled(hash: 334234723, bucket: 4723))

        // Traffic allocation 5000 -> normalizedBucket = (4723 * 10000) / 5000 = 9446 -> variant
        let scaled = MurmurHash3.assign(
            experimentUid: "exp_pdp_cta",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            visitorId: "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps: 5000,
            arms: [control, variant]
        )
        XCTAssertEqual(
            scaled,
            .assigned(hash: 334234723, bucket: 4723, normalizedBucket: 9446, arm: variant)
        )

        // Empty visitorId -> noIdentity
        let noId = MurmurHash3.assign(
            experimentUid: "exp_pdp_cta",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            visitorId: "",
            trafficAllocationBps: 10_000,
            arms: [control, variant]
        )
        XCTAssertEqual(noId, .noIdentity)
    }

    // MARK: - ExperimentV2Manager Fetch, Events & Deep-Link Override

    func testManagerFetchesManifestCachesAndEmitsCanonicalEventsOncePerSession() async {
        var fetchCalls = 0
        var capturedURL: URL?
        var capturedApiKey: String?
        var emittedEvents: [(String, [String: Any])] = []

        let entry = ExperimentV2Entry(
            experimentUid: "exp_pdp_cta",
            experimentKey: "pdp_cta_test",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            trafficAllocationBps: 10_000,
            arms: [
                ExperimentV2Arm(uid: "arm-c", key: "control", name: "Original App", isControl: true, weightBps: 5000, sortOrder: 0),
                ExperimentV2Arm(uid: "arm-v", key: "variant", name: "New CTA", isControl: false, weightBps: 5000, sortOrder: 1),
            ]
        )
        let manifest = ExperimentV2Manifest(experiments: [entry])

        let manager = ExperimentV2Manager(
            workspaceId: "66",
            apiKey: "cyp_sdk_test_key",
            baseURL: URL(string: "https://gateway.cypien.ai/sdk/v1/collect")!,
            visitorIdProvider: { "550e8400-e29b-41d4-a716-446655440000" },
            sessionIdProvider: { "sess-1" },
            eventEmitter: { name, params in emittedEvents.append((name, params)) },
            defaults: defaults,
            manifestFetcher: { url, apiKey, _ in
                fetchCalls += 1
                capturedURL = url
                capturedApiKey = apiKey
                return .manifest(manifest, etag: "\"etag-1\"")
            }
        )

        let arm1 = await manager.getArm(experimentKey: "pdp_cta_test")
        let arm2 = await manager.getArm(experimentKey: "pdp_cta_test")

        XCTAssertEqual(fetchCalls, 1)
        XCTAssertEqual(capturedApiKey, "cyp_sdk_test_key")
        XCTAssertEqual(capturedURL?.path, "/script/experiments/v2/manifest")
        XCTAssertTrue(capturedURL?.query?.contains("channel=mobile") == true)
        XCTAssertTrue(capturedURL?.query?.contains("platform=ios") == true)

        XCTAssertEqual(arm1?.armKey, "control")
        XCTAssertEqual(arm1, arm2)

        // cypien_experiment_assigned emitted once per session
        let assignedEvents = emittedEvents.filter { $0.0 == "cypien_experiment_assigned" }
        XCTAssertEqual(assignedEvents.count, 1)
        XCTAssertEqual(assignedEvents.first?.1["cypien_experiment_id"] as? String, "exp_pdp_cta")
        XCTAssertEqual(assignedEvents.first?.1["cypien_variant_key"] as? String, "control")
        XCTAssertEqual(assignedEvents.first?.1["cypien_assignment_version"] as? Int, 2)

        // Exposure tracking deduplicates per session
        manager.trackExposure(experimentKey: "pdp_cta_test", surface: "pdp", placementKey: "pdp_cta")
        manager.trackExposure(experimentKey: "pdp_cta_test", surface: "pdp", placementKey: "pdp_cta")
        let exposedEvents = emittedEvents.filter { $0.0 == "cypien_experiment_exposed" }
        XCTAssertEqual(exposedEvents.count, 1)
        XCTAssertEqual(exposedEvents.first?.1["cypien_surface"] as? String, "pdp")
        XCTAssertEqual(exposedEvents.first?.1["cypien_placement_key"] as? String, "pdp_cta")
    }

    func testDeepLinkQAOverrideAndOffClear() async {
        var emittedEvents: [(String, [String: Any])] = []
        let entry = ExperimentV2Entry(
            experimentUid: "exp_pdp_cta",
            experimentKey: "pdp_cta_test",
            revisionUid: "rev_2",
            assignmentSalt: "s_abc",
            trafficAllocationBps: 10_000,
            arms: [
                ExperimentV2Arm(uid: "arm-c", key: "control", name: "Control", isControl: true, weightBps: 5000, sortOrder: 0),
                ExperimentV2Arm(uid: "arm-v", key: "variant", name: "Variant", isControl: false, weightBps: 5000, sortOrder: 1),
            ]
        )

        let manager = ExperimentV2Manager(
            workspaceId: "66",
            apiKey: "key",
            baseURL: URL(string: "https://gateway.cypien.ai")!,
            visitorIdProvider: { "550e8400-e29b-41d4-a716-446655440000" },
            eventEmitter: { name, params in emittedEvents.append((name, params)) },
            defaults: defaults,
            manifestFetcher: { _, _, _ in
                .manifest(ExperimentV2Manifest(experiments: [entry]), etag: nil)
            }
        )

        // Apply deep-link QA override to force variant (natural bucket is control)
        let applied = manager.applyDeepLinkOverride(url: URL(string: "myapp://preview?cypien_ab_test_arm=variant")!)
        XCTAssertTrue(applied)

        let forcedArm = await manager.getArm(experimentKey: "pdp_cta_test")
        XCTAssertEqual(forcedArm?.armKey, "variant")
        XCTAssertEqual(forcedArm?.isPreviewOverride, true)
        // Preview override must NOT pollute analytics events
        XCTAssertTrue(emittedEvents.isEmpty)

        // Clear with cypien_ab_test_arm=off
        _ = manager.applyDeepLinkOverride(url: URL(string: "myapp://preview?cypien_ab_test_arm=off")!)
        let normalArm = await manager.getArm(experimentKey: "pdp_cta_test")
        XCTAssertEqual(normalArm?.armKey, "control")
        XCTAssertEqual(normalArm?.isPreviewOverride, false)
        XCTAssertEqual(emittedEvents.count, 1)
    }
}
