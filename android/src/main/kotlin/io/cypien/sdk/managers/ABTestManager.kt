package io.cypien.sdk.managers

import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.storage.StorageProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL

/**
 * Manages A/B test evaluation and variant assignment.
 * Android equivalent of iOS `ABTestManager`.
 * Mobile mirror of web's `abtestManager.ts`.
 *
 * Flow:
 *   1. On screen view -> evaluate abTests from workspace settings
 *   2. Filter by fromInterest + fromSegment + productSku
 *   3. Random assignment: random(0-100) < percent -> variant/control
 *   4. If variant: override interest/segment, save to backend
 *   5. Track exposure for GA4/emit
 */
internal class ABTestManager(
    private val storage: StorageProvider,
    config: CypienConfig
) {

    companion object {
        private const val CACHE_KEY = "cypien_ab_tests_v1"
    }

    private val baseURL: String

    init {
        val url = config.endpointURL
        baseURL = "${url.protocol}://${url.host}" +
            (if (url.port != -1 && url.port != url.defaultPort) ":${url.port}" else "")
        loadFromCache()
    }

    // State
    private data class ABTestResult(
        val uid: String,
        val isHit: Boolean,
        val assignedAt: Long,   // millis
        val expiresAt: Long     // millis
    )

    private val results = mutableMapOf<String, ABTestResult>()
    val exposures = mutableListOf<Map<String, Any>>()

    // MARK: - Public API

    fun isInVariant(testUid: String): Boolean? {
        val result = results[testUid] ?: return null
        if (System.currentTimeMillis() > result.expiresAt) return null
        return result.isHit
    }

    fun getVariant(testUid: String): String? {
        return when (isInVariant(testUid)) {
            true -> "variant"
            false -> "control"
            null -> null
        }
    }

    /** For emit payload: cyVariant field */
    val variantAssignments: List<Map<String, String>>
        get() = results.mapNotNull { (uid, result) ->
            if (System.currentTimeMillis() > result.expiresAt) return@mapNotNull null
            mapOf("experiment_id" to uid, "variant_id" to if (result.isHit) "variant" else "control")
        }

    // MARK: - Evaluation

    fun evaluate(screenName: String, sku: String? = null) {
        val tests = CypienSDK.workspaceSettings.abTests
        if (tests.isEmpty()) return

        val currentInterest = CypienSDK.interestManager?.effectiveInterest
        val currentSegment = ProcessorManager.latestSegmentName()

        for (test in tests) {
            // Skip if already evaluated and not expired
            val existing = results[test.uid]
            if (existing != null && System.currentTimeMillis() <= existing.expiresAt) continue

            // Filter: fromInterest
            if (test.fromInterest.isNotEmpty() && currentInterest != test.fromInterest) continue

            // Filter: fromSegment
            if (test.fromSegment.isNotEmpty() && currentSegment != test.fromSegment) continue

            // Filter: productSku
            if (test.productSku.isNotEmpty()) {
                if (sku == null || !test.productSku.contains(sku)) continue
            }

            // Random assignment
            val isHit = Math.random() * 100 < test.percent

            val now = System.currentTimeMillis()
            val expiresAt = now + test.days * 24L * 3600L * 1000L

            results[test.uid] = ABTestResult(test.uid, isHit, now, expiresAt)
            CypienSDK.log("[ABTestManager] Test ${test.uid} '${test.name}': ${if (isHit) "VARIANT" else "CONTROL"} (percent=${test.percent})")

            if (isHit) {
                if (test.toInterest.isNotEmpty()) {
                    CypienSDK.interestManager?.setOverride(test.toInterest, test.days)
                }
                // Save to backend async
                CypienSDK.sdkScope.launch(Dispatchers.IO) {
                    saveToBackend(test.uid)
                }
            }

            // Record exposure (kept for legacy /user-watch/register payload)
            val variantId = if (isHit) "variant" else "control"
            val exposure = mutableMapOf<String, Any>(
                "experiment_id" to test.uid,
                "variant_id" to variantId,
                "exposed_at" to now,
                "page_path" to screenName
            )
            sku?.let { exposure["sku"] = it }
            exposures.add(exposure)

            // Fire GA4-style events (parity with web `pushAbTestToDataLayer()`):
            //  1) cypien_variant_assigned — fires once per new assignment
            //  2) cypien_ab_test_exposure  — fires alongside; backend ga4_events relies on these.
            // Both flow through ConversionManager.track → CollectEmitter fan-out.
            val params = mutableMapOf<String, Any>(
                "cypien_experiment_id" to test.uid,
                "cypien_variant_id"    to variantId,
                "cypien_exposed_at"    to now,
                "cypien_page_path"     to screenName
            )
            sku?.let { params["cypien_sku"] = it }
            CypienSDK.conversionManager?.track("cypien_variant_assigned", params)
            CypienSDK.conversionManager?.track("cypien_ab_test_exposure", params)
            CypienSDK.log("[ABTestManager] Fired exposure events for ${test.uid} → $variantId")
        }

        saveToCache()
    }

    // MARK: - Backend Save

    private suspend fun saveToBackend(testUid: String) {
        val userId = storage.getOrCreateUserId()
        try {
            val conn = URL("$baseURL/script/ab-test/save").openConnection() as HttpURLConnection
            conn.requestMethod = "POST"
            conn.setRequestProperty("Content-Type", "application/json")
            conn.connectTimeout = 10_000
            conn.readTimeout = 10_000
            conn.doOutput = true

            val body = JSONObject().apply {
                put("uid", testUid)
                put("userId", userId)
            }
            OutputStreamWriter(conn.outputStream).use { it.write(body.toString()) }

            val code = conn.responseCode
            conn.disconnect()
            CypienSDK.log("[ABTestManager] Saved test $testUid (status=$code)")
        } catch (e: Exception) {
            CypienSDK.log("[ABTestManager] Save error: ${e.message}")
        }
    }

    // MARK: - Cache

    private fun loadFromCache() {
        val json = storage.prefs.getString(CACHE_KEY) ?: return
        try {
            val obj = JSONObject(json)
            val now = System.currentTimeMillis()
            for (key in obj.keys()) {
                val item = obj.getJSONObject(key)
                val expiresAt = item.getLong("expiresAt")
                if (now > expiresAt) continue // Expired
                results[key] = ABTestResult(
                    uid = key,
                    isHit = item.getBoolean("isHit"),
                    assignedAt = item.getLong("assignedAt"),
                    expiresAt = expiresAt
                )
            }
        } catch (_: Exception) {}
    }

    private fun saveToCache() {
        val obj = JSONObject()
        results.forEach { (uid, result) ->
            obj.put(uid, JSONObject().apply {
                put("isHit", result.isHit)
                put("assignedAt", result.assignedAt)
                put("expiresAt", result.expiresAt)
            })
        }
        storage.prefs.setString(CACHE_KEY, obj.toString())
    }

    /** Manually record an exposure for a test. Fires `cypien_ab_test_exposure`. */
    fun trackExposure(testUid: String, screen: String, sku: String? = null) {
        val now = System.currentTimeMillis()
        val variantId = getVariant(testUid) ?: "control"
        val exposure = mutableMapOf<String, Any>(
            "experiment_id" to testUid,
            "variant_id" to variantId,
            "exposed_at" to now,
            "page_path" to screen
        )
        sku?.let { exposure["sku"] = it }
        exposures.add(exposure)

        val params = mutableMapOf<String, Any>(
            "cypien_experiment_id" to testUid,
            "cypien_variant_id"    to variantId,
            "cypien_exposed_at"    to now,
            "cypien_page_path"     to screen
        )
        sku?.let { params["cypien_sku"] = it }
        CypienSDK.conversionManager?.track("cypien_ab_test_exposure", params)
    }

    fun reset() {
        results.clear()
        exposures.clear()
        storage.prefs.remove(CACHE_KEY)
    }
}
