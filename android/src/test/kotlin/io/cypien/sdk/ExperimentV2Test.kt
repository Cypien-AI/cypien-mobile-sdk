package io.cypien.sdk

import android.content.Context
import android.net.Uri
import io.cypien.sdk.experiment.ExperimentV2Arm
import io.cypien.sdk.experiment.ExperimentV2BucketResult
import io.cypien.sdk.experiment.ExperimentV2Entry
import io.cypien.sdk.experiment.ExperimentV2Manager
import io.cypien.sdk.experiment.ExperimentV2Manifest
import io.cypien.sdk.experiment.MurmurHash3
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

@RunWith(RobolectricTestRunner::class)
class ExperimentV2Test {

    @Test
    fun murmur3_32MatchesWebClientScriptVectors() {
        data class Vector(val input: String, val expectedHash: Long, val expectedBucket: Int)
        val vectors = listOf(
            Vector("", 0L, 0),
            Vector("a", 1009084850L, 4850),
            Vector("ab", 2613040991L, 991),
            Vector("abc", 3017643002L, 3002),
            Vector("abcd", 1139631978L, 1978),
            Vector("hello", 613153351L, 3351),
            Vector("exp-1:rev-1:salt-1:visitor-123", 1882589876L, 9876),
            Vector("exp_pdp_cta:rev_2:s_abc:550e8400-e29b-41d4-a716-446655440000", 334234723L, 4723),
            Vector("exp-tr:rev-1:türkçe-ğüşöçıİ:visitor-42", 947583402L, 3402),
            Vector("cypien_mobile_test:rev_10:salt_xyz:user_999", 2873190306L, 306)
        )

        for (v in vectors) {
            assertEquals("Hash mismatch for '${v.input}'", v.expectedHash, MurmurHash3.hash32Utf8(v.input))
            assertEquals("Bucket mismatch for '${v.input}'", v.expectedBucket, MurmurHash3.bucketBps(v.input))
        }
    }

    @Test
    fun autoRevisionLineageSaltResolution() {
        assertEquals(
            "rev-origin" to "salt-origin",
            MurmurHash3.resolveAssignmentLineage("rev-new", "~cypien-auto-v1:rev-origin:salt-origin")
        )
        assertEquals(
            "rev-1" to "salt-1",
            MurmurHash3.resolveAssignmentLineage("rev-1", "salt-1")
        )
    }

    @Test
    fun deterministicAssignmentTrafficAllocationAndArms() {
        val control = ExperimentV2Arm(uid = "arm-c", key = "control", name = "Control", isControl = true, weightBps = 5000, sortOrder = 0)
        val variant = ExperimentV2Arm(uid = "arm-v", key = "variant", name = "Variant", isControl = false, weightBps = 5000, sortOrder = 1)

        val assigned = MurmurHash3.assign(
            experimentUid = "exp_pdp_cta",
            revisionUid = "rev_2",
            assignmentSalt = "s_abc",
            visitorId = "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps = 10_000,
            arms = listOf(control, variant)
        )
        assertEquals(
            ExperimentV2BucketResult.Assigned(hash = 334234723L, bucket = 4723, normalizedBucket = 4723, arm = control),
            assigned
        )

        val notEnrolled = MurmurHash3.assign(
            experimentUid = "exp_pdp_cta",
            revisionUid = "rev_2",
            assignmentSalt = "s_abc",
            visitorId = "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps = 4000,
            arms = listOf(control, variant)
        )
        assertEquals(ExperimentV2BucketResult.NotEnrolled(hash = 334234723L, bucket = 4723), notEnrolled)

        val scaled = MurmurHash3.assign(
            experimentUid = "exp_pdp_cta",
            revisionUid = "rev_2",
            assignmentSalt = "s_abc",
            visitorId = "550e8400-e29b-41d4-a716-446655440000",
            trafficAllocationBps = 5000,
            arms = listOf(control, variant)
        )
        assertEquals(
            ExperimentV2BucketResult.Assigned(hash = 334234723L, bucket = 4723, normalizedBucket = 9446, arm = variant),
            scaled
        )

        val noId = MurmurHash3.assign(
            experimentUid = "exp_pdp_cta",
            revisionUid = "rev_2",
            assignmentSalt = "s_abc",
            visitorId = "",
            trafficAllocationBps = 10_000,
            arms = listOf(control, variant)
        )
        assertEquals(ExperimentV2BucketResult.NoIdentity, noId)
    }

    @Test
    fun managerFetchesManifestCachesAndEmitsCanonicalEventsOncePerSession() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("exp_v2_test_${System.nanoTime()}", Context.MODE_PRIVATE)
        var fetchCalls = 0
        var capturedUrl: String? = null
        var capturedApiKey: String? = null
        val emitted = mutableListOf<Pair<String, Map<String, Any>>>()

        val rawJson = """
            {
              "schemaVersion": 2,
              "assignmentVersion": 2,
              "experiments": [
                {
                  "experimentUid": "exp_pdp_cta",
                  "experimentKey": "pdp_cta_test",
                  "revisionUid": "rev_2",
                  "status": "RUNNING",
                  "assignmentAlgorithm": "MURMUR3_32_BPS_V1",
                  "assignmentSalt": "s_abc",
                  "trafficAllocationBps": 10000,
                  "arms": [
                    { "uid": "arm-c", "key": "control", "name": "Original App", "isControl": true, "weightBps": 5000, "sortOrder": 0 },
                    { "uid": "arm-v", "key": "variant", "name": "New CTA", "isControl": false, "weightBps": 5000, "sortOrder": 1 }
                  ]
                }
              ]
            }
        """.trimIndent()
        val parsed = ExperimentV2Manager.parseManifest(rawJson)!!

        val manager = ExperimentV2Manager(
            workspaceId = "66",
            apiKey = "cyp_sdk_android_key",
            baseURL = "https://gateway.cypien.ai/sdk/v1/collect",
            visitorIdProvider = { "550e8400-e29b-41d4-a716-446655440000" },
            sessionIdProvider = { "sess-1" },
            eventEmitter = { name, params -> emitted.add(name to params) },
            prefs = prefs,
            manifestFetcher = { url, apiKey, _ ->
                fetchCalls += 1
                capturedUrl = url
                capturedApiKey = apiKey
                ExperimentV2Manager.FetchOutcome.Manifest(parsed, rawJson, "\"etag-1\"")
            }
        )

        val arm1 = manager.getArm("pdp_cta_test")
        val arm2 = manager.getArm("pdp_cta_test")

        assertEquals(1, fetchCalls)
        assertEquals("cyp_sdk_android_key", capturedApiKey)
        assertTrue(capturedUrl!!.contains("/script/experiments/v2/manifest"))
        assertTrue(capturedUrl!!.contains("channel=mobile"))
        assertTrue(capturedUrl!!.contains("platform=android"))
        assertNotNull(arm1)
        assertEquals("control", arm1?.armKey)
        assertEquals(arm1, arm2)

        val assigned = emitted.filter { it.first == "cypien_experiment_assigned" }
        assertEquals(1, assigned.size)
        assertEquals("exp_pdp_cta", assigned.first().second["cypien_experiment_id"])
        assertEquals("control", assigned.first().second["cypien_variant_key"])
        assertEquals(2, assigned.first().second["cypien_assignment_version"])

        manager.trackExposure("pdp_cta_test", surface = "pdp", placementKey = "pdp_cta")
        manager.trackExposure("pdp_cta_test", surface = "pdp", placementKey = "pdp_cta")
        val exposed = emitted.filter { it.first == "cypien_experiment_exposed" }
        assertEquals(1, exposed.size)
        assertEquals("pdp", exposed.first().second["cypien_surface"])
        assertEquals("pdp_cta", exposed.first().second["cypien_placement_key"])
    }

    @Test
    fun deepLinkQAOverrideAndOffClear() = runBlocking {
        val prefs = RuntimeEnvironment.getApplication()
            .getSharedPreferences("exp_v2_override_${System.nanoTime()}", Context.MODE_PRIVATE)
        val emitted = mutableListOf<Pair<String, Map<String, Any>>>()
        val entry = ExperimentV2Entry(
            experimentUid = "exp_pdp_cta",
            experimentKey = "pdp_cta_test",
            revisionUid = "rev_2",
            assignmentSalt = "s_abc",
            trafficAllocationBps = 10_000,
            arms = listOf(
                ExperimentV2Arm(uid = "arm-c", key = "control", name = "Control", isControl = true, weightBps = 5000, sortOrder = 0),
                ExperimentV2Arm(uid = "arm-v", key = "variant", name = "Variant", isControl = false, weightBps = 5000, sortOrder = 1)
            )
        )
        val manifest = ExperimentV2Manifest(experiments = listOf(entry))

        val manager = ExperimentV2Manager(
            workspaceId = "66",
            apiKey = "key",
            baseURL = "https://gateway.cypien.ai",
            visitorIdProvider = { "550e8400-e29b-41d4-a716-446655440000" },
            eventEmitter = { name, params -> emitted.add(name to params) },
            prefs = prefs,
            manifestFetcher = { _, _, _ -> ExperimentV2Manager.FetchOutcome.Manifest(manifest, "{}", null) }
        )

        assertTrue(manager.applyDeepLinkOverride(Uri.parse("myapp://preview?cypien_ab_test_arm=variant")))
        val forced = manager.getArm("pdp_cta_test")
        assertEquals("variant", forced?.armKey)
        assertTrue(forced?.isPreviewOverride == true)
        assertTrue(emitted.isEmpty())

        assertTrue(manager.applyDeepLinkOverride(Uri.parse("myapp://preview?cypien_ab_test_arm=off")))
        val normal = manager.getArm("pdp_cta_test")
        assertEquals("control", normal?.armKey)
        assertFalse(normal?.isPreviewOverride == true)
        assertEquals(1, emitted.size)
    }
}
