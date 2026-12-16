package io.cypien.sdk.experiment

import android.content.SharedPreferences
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

data class ExperimentV2Binding(
    val uid: String,
    val moduleType: String,
    val resourceUid: String,
    val resourceRevision: String? = null,
    val placementKeys: List<String> = emptyList(),
    val sortOrder: Int = 0
)

data class ExperimentV2Arm(
    val uid: String,
    val key: String,
    val name: String = key,
    val isControl: Boolean,
    val weightBps: Int,
    val sortOrder: Int = 0,
    val bindings: List<ExperimentV2Binding> = emptyList()
)

data class ExperimentV2Entry(
    val experimentUid: String,
    val experimentKey: String? = null,
    val revisionUid: String,
    val status: String = "RUNNING",
    val startAt: String? = null,
    val endAt: String? = null,
    val assignmentAlgorithm: String = MurmurHash3.ASSIGNMENT_ALGORITHM,
    val assignmentSalt: String,
    val trafficAllocationBps: Int = MurmurHash3.BASIS_POINTS_TOTAL,
    val arms: List<ExperimentV2Arm>
) {
    val effectiveKey: String
        get() = if (!experimentKey.isNullOrEmpty()) experimentKey else experimentUid
}

data class ExperimentV2Manifest(
    val schemaVersion: Int = 2,
    val assignmentVersion: Int = 2,
    val serverTime: String? = null,
    val experiments: List<ExperimentV2Entry>
)

data class ExperimentV2ArmAssignment(
    val experimentUid: String,
    val experimentKey: String,
    val revisionUid: String,
    val armUid: String,
    val armKey: String,
    val armName: String,
    val isControl: Boolean,
    val bucket: Int,
    val normalizedBucket: Int,
    val isPreviewOverride: Boolean = false,
    val bindings: List<ExperimentV2Binding> = emptyList()
) {
    fun toMap(): Map<String, Any> = mapOf(
        "experimentUid" to experimentUid,
        "experimentKey" to experimentKey,
        "revisionUid" to revisionUid,
        "armUid" to armUid,
        "armKey" to armKey,
        "armName" to armName,
        "isControl" to isControl,
        "bucket" to bucket,
        "normalizedBucket" to normalizedBucket,
        "isPreviewOverride" to isPreviewOverride,
        "bindings" to bindings.map { b ->
            buildMap<String, Any> {
                put("uid", b.uid)
                put("moduleType", b.moduleType)
                put("resourceUid", b.resourceUid)
                b.resourceRevision?.let { put("resourceRevision", it) }
                put("placementKeys", b.placementKeys)
                put("sortOrder", b.sortOrder)
            }
        }
    )
}

/**
 * Experiment V2 manager with deterministic `MURMUR3_32_BPS_V1` bucketing,
 * manifest caching (ETag + TTL), canonical `cypien_experiment_assigned` &
 * `cypien_experiment_exposed` telemetry, and deep-link QA overrides (`cypien_ab_test_arm`).
 */
class ExperimentV2Manager(
    private val workspaceId: String,
    private val apiKey: String = "",
    baseURL: String,
    private val visitorIdProvider: () -> String?,
    private val sessionIdProvider: () -> String? = { "default-session" },
    private val eventEmitter: (String, Map<String, Any>) -> Unit,
    private val prefs: SharedPreferences? = null,
    private val cacheTtlMs: Long = 5 * 60 * 1000L,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
    private val manifestFetcher: (suspend (url: String, apiKey: String, etag: String?) -> FetchOutcome)? = null
) {

    sealed class FetchOutcome {
        data class Manifest(val manifest: ExperimentV2Manifest, val rawJson: String, val etag: String?) : FetchOutcome()
        object NotModified : FetchOutcome()
        object Failure : FetchOutcome()
    }

    companion object {
        const val MANIFEST_PATH = "/script/experiments/v2/manifest"
        const val PREVIEW_QUERY_PARAM = "cypien_ab_test_arm"
        const val ASSIGNED_EVENT_NAME = "cypien_experiment_assigned"
        const val EXPOSED_EVENT_NAME = "cypien_experiment_exposed"

        fun parseManifest(rawJson: String): ExperimentV2Manifest? = try {
            val root = JSONObject(rawJson)
            val expArray = root.optJSONArray("experiments") ?: JSONArray()
            val experiments = mutableListOf<ExperimentV2Entry>()
            for (i in 0 until expArray.length()) {
                val obj = expArray.optJSONObject(i) ?: continue
                val uid = obj.optString("experimentUid", "")
                val rev = obj.optString("revisionUid", "")
                val salt = obj.optString("assignmentSalt", "")
                if (uid.isEmpty() || rev.isEmpty()) continue
                val key = obj.optString("experimentKey", "").ifEmpty {
                    obj.optString("key", "").ifEmpty { null }
                }
                val armsArr = obj.optJSONArray("arms") ?: JSONArray()
                val arms = mutableListOf<ExperimentV2Arm>()
                for (j in 0 until armsArr.length()) {
                    val a = armsArr.optJSONObject(j) ?: continue
                    val armUid = a.optString("uid", "")
                    val armKey = a.optString("key", "")
                    if (armUid.isEmpty() || armKey.isEmpty()) continue
                    val bindingsArr = a.optJSONArray("bindings") ?: JSONArray()
                    val bindings = mutableListOf<ExperimentV2Binding>()
                    for (k in 0 until bindingsArr.length()) {
                        val b = bindingsArr.optJSONObject(k) ?: continue
                        val bUid = b.optString("uid", "")
                        val mod = b.optString("moduleType", "")
                        val res = b.optString("resourceUid", "")
                        if (bUid.isEmpty() || mod.isEmpty() || res.isEmpty()) continue
                        val pKeysArr = b.optJSONArray("placementKeys") ?: JSONArray()
                        val pKeys = (0 until pKeysArr.length()).mapNotNull { idx ->
                            pKeysArr.optString(idx, null)?.takeIf { it.isNotEmpty() }
                        }
                        bindings.add(
                            ExperimentV2Binding(
                                uid = bUid,
                                moduleType = mod,
                                resourceUid = res,
                                resourceRevision = b.optString("resourceRevision", "").ifEmpty { null },
                                placementKeys = pKeys,
                                sortOrder = b.optInt("sortOrder", 0)
                            )
                        )
                    }
                    arms.add(
                        ExperimentV2Arm(
                            uid = armUid,
                            key = armKey,
                            name = a.optString("name", armKey),
                            isControl = a.optBoolean("isControl", false),
                            weightBps = a.optInt("weightBps", 0),
                            sortOrder = a.optInt("sortOrder", 0),
                            bindings = bindings
                        )
                    )
                }
                experiments.add(
                    ExperimentV2Entry(
                        experimentUid = uid,
                        experimentKey = key,
                        revisionUid = rev,
                        status = obj.optString("status", "RUNNING"),
                        startAt = obj.optString("startAt", "").ifEmpty { null },
                        endAt = obj.optString("endAt", "").ifEmpty { null },
                        assignmentAlgorithm = obj.optString("assignmentAlgorithm", MurmurHash3.ASSIGNMENT_ALGORITHM),
                        assignmentSalt = salt,
                        trafficAllocationBps = obj.optInt("trafficAllocationBps", MurmurHash3.BASIS_POINTS_TOTAL),
                        arms = arms
                    )
                )
            }
            ExperimentV2Manifest(
                schemaVersion = root.optInt("schemaVersion", 2),
                assignmentVersion = root.optInt("assignmentVersion", 2),
                serverTime = root.optString("serverTime", "").ifEmpty { null },
                experiments = experiments
            )
        } catch (_: Exception) {
            null
        }

        internal fun deriveOrigin(rawUrl: String): String = try {
            val u = URL(rawUrl)
            val portPart = if (u.port != -1) ":${u.port}" else ""
            "${u.protocol}://${u.host}$portPart"
        } catch (_: Exception) {
            rawUrl.trimEnd('/')
        }
    }

    private val origin: String = deriveOrigin(baseURL)
    private val lock = Any()
    private var cachedManifest: ExperimentV2Manifest? = null
    private var cachedAtMs: Long = 0L
    private var cachedETag: String? = null
    private var previewOverride: String? = null
    private val scopedPreviewOverrides = mutableMapOf<String, String>()
    private val emittedAssignments = mutableSetOf<String>()
    private val emittedExposures = mutableSetOf<String>()

    private val cacheDataKey get() = "cypien_exp_v2_manifest_$workspaceId"
    private val cacheETagKey get() = "cypien_exp_v2_etag_$workspaceId"
    private val cacheTimeKey get() = "cypien_exp_v2_ts_$workspaceId"
    private val previewStorageKey get() = "cypien_exp_v2_preview_$workspaceId"

    init {
        loadPersistedCache()
    }

    fun manifestUrl(): String {
        val params = mutableListOf(
            "channel=mobile",
            "platform=android"
        )
        if (workspaceId.isNotEmpty()) {
            params.add("workspaceId=${URLEncoder.encode(workspaceId, "UTF-8")}")
        }
        return "$origin$MANIFEST_PATH?${params.joinToString("&")}"
    }

    suspend fun refreshManifest(force: Boolean = false): ExperimentV2Manifest? {
        if (!force) {
            freshCachedManifest()?.let { return it }
        }
        val url = manifestUrl()
        val etag = synchronized(lock) { cachedETag }

        val outcome = if (manifestFetcher != null) {
            manifestFetcher.invoke(url, apiKey, etag)
        } else {
            defaultFetch(url, apiKey, etag)
        }

        return when (outcome) {
            is FetchOutcome.Manifest -> {
                storeManifest(outcome.manifest, outcome.rawJson, outcome.etag)
                outcome.manifest
            }
            is FetchOutcome.NotModified -> {
                val ts = nowMs()
                synchronized(lock) { cachedAtMs = ts }
                prefs?.edit()?.putLong(cacheTimeKey, ts)?.apply()
                synchronized(lock) { cachedManifest }
            }
            is FetchOutcome.Failure -> synchronized(lock) { cachedManifest }
        }
    }

    suspend fun getArm(experimentKey: String): ExperimentV2ArmAssignment? {
        if (freshCachedManifest() == null) {
            refreshManifest(force = false)
        }
        return cachedArm(experimentKey)
    }

    fun cachedArm(experimentKey: String): ExperimentV2ArmAssignment? {
        val manifest = synchronized(lock) { cachedManifest } ?: return null
        val entry = manifest.experiments.firstOrNull {
            it.experimentKey == experimentKey || it.experimentUid == experimentKey
        } ?: return null
        return evaluate(entry, emitAssignment = true)
    }

    fun allAssignedArms(): List<ExperimentV2ArmAssignment> {
        val manifest = synchronized(lock) { cachedManifest } ?: return emptyList()
        return manifest.experiments.mapNotNull { evaluate(it, emitAssignment = false) }
    }

    fun trackExposure(
        experimentKey: String,
        surface: String = "mobile_app",
        placementKey: String? = null,
        bindingUid: String? = null,
        moduleType: String? = null
    ) {
        val assignment = cachedArm(experimentKey) ?: return
        trackExposure(assignment, surface, placementKey, bindingUid, moduleType)
    }

    fun trackExposure(
        assignment: ExperimentV2ArmAssignment,
        surface: String = "mobile_app",
        placementKey: String? = null,
        bindingUid: String? = null,
        moduleType: String? = null
    ) {
        if (assignment.isPreviewOverride) return
        val sessionKey = sessionIdProvider() ?: "no-session"
        val dedupKey = "$sessionKey|${assignment.experimentUid}|${assignment.revisionUid}|${assignment.armUid}|$surface|${placementKey.orEmpty()}"

        val inserted = synchronized(lock) { emittedExposures.add(dedupKey) }
        if (!inserted) return

        val params = baseEventParams(assignment).toMutableMap()
        params["cypien_surface"] = surface
        params["cypien_exposed_at"] = nowMs()
        if (!placementKey.isNullOrEmpty()) params["cypien_placement_key"] = placementKey
        if (!bindingUid.isNullOrEmpty()) {
            params["cypien_binding_id"] = bindingUid
            params["cypien_binding_uid"] = bindingUid
        }
        if (!moduleType.isNullOrEmpty()) params["cypien_module_type"] = moduleType
        eventEmitter(EXPOSED_EVENT_NAME, params)
    }

    // MARK: - Deep-Link QA Override (`cypien_ab_test_arm`)

    val activePreviewOverride: String?
        get() = synchronized(lock) { previewOverride }

    fun applyDeepLinkOverride(uri: Uri): Boolean {
        val rawValue = uri.getQueryParameter(PREVIEW_QUERY_PARAM)?.trim()
        if (rawValue.isNullOrEmpty()) return false
        val explicitExperiment = (uri.getQueryParameter("ab_test")
            ?: uri.getQueryParameter("cypien_ab_test_experiment"))?.trim()
        return applyRawOverride(rawValue, explicitExperiment)
    }

    fun applyDeepLinkOverride(rawUrl: String): Boolean {
        val queryIndex = rawUrl.indexOf('?')
        if (queryIndex < 0) return false
        val query = rawUrl.substring(queryIndex + 1).substringBefore('#')
        val params = query.split('&').mapNotNull { pair ->
            val eq = pair.indexOf('=')
            if (eq <= 0) null
            else pair.substring(0, eq) to java.net.URLDecoder.decode(pair.substring(eq + 1), "UTF-8")
        }.toMap()
        val rawValue = params[PREVIEW_QUERY_PARAM]?.trim()
        if (rawValue.isNullOrEmpty()) return false
        val explicitExperiment = (params["ab_test"] ?: params["cypien_ab_test_experiment"])?.trim()
        return applyRawOverride(rawValue, explicitExperiment)
    }

    private fun applyRawOverride(rawValue: String, explicitExperiment: String?): Boolean {
        if (rawValue.equals("off", ignoreCase = true)) {
            if (!explicitExperiment.isNullOrEmpty()) {
                synchronized(lock) { scopedPreviewOverrides.remove(explicitExperiment) }
            } else {
                clearPreviewOverride()
            }
            return true
        }

        if (!explicitExperiment.isNullOrEmpty()) {
            synchronized(lock) { scopedPreviewOverrides[explicitExperiment] = rawValue }
            return true
        }

        val colon = rawValue.indexOf(':')
        if (colon > 0 && colon < rawValue.length - 1) {
            val expKey = rawValue.substring(0, colon).trim()
            val armKey = rawValue.substring(colon + 1).trim()
            if (expKey.isNotEmpty() && armKey.isNotEmpty()) {
                synchronized(lock) { scopedPreviewOverrides[expKey] = armKey }
                return true
            }
        }

        setPreviewOverride(rawValue)
        return true
    }

    fun setPreviewOverride(armOverride: String?) {
        val normalized = armOverride?.trim()
        if (normalized.isNullOrEmpty() || normalized.equals("off", ignoreCase = true)) {
            clearPreviewOverride()
            return
        }
        synchronized(lock) { previewOverride = normalized }
        prefs?.edit()?.putString(previewStorageKey, normalized)?.apply()
    }

    fun clearPreviewOverride() {
        synchronized(lock) {
            previewOverride = null
            scopedPreviewOverrides.clear()
        }
        prefs?.edit()?.remove(previewStorageKey)?.apply()
    }

    fun reset() {
        synchronized(lock) {
            cachedManifest = null
            cachedAtMs = 0L
            cachedETag = null
            previewOverride = null
            scopedPreviewOverrides.clear()
            emittedAssignments.clear()
            emittedExposures.clear()
        }
        prefs?.edit()
            ?.remove(cacheDataKey)
            ?.remove(cacheETagKey)
            ?.remove(cacheTimeKey)
            ?.remove(previewStorageKey)
            ?.apply()
    }

    // MARK: - Internal Evaluation

    private fun evaluate(entry: ExperimentV2Entry, emitAssignment: Boolean): ExperimentV2ArmAssignment? {
        if (entry.arms.isEmpty()) return null

        val overrideArm = resolvePreviewArm(entry)
        if (overrideArm != null) {
            return ExperimentV2ArmAssignment(
                experimentUid = entry.experimentUid,
                experimentKey = entry.effectiveKey,
                revisionUid = entry.revisionUid,
                armUid = overrideArm.uid,
                armKey = overrideArm.key,
                armName = overrideArm.name,
                isControl = overrideArm.isControl,
                bucket = 0,
                normalizedBucket = 0,
                isPreviewOverride = true,
                bindings = overrideArm.bindings
            )
        }

        val visitorId = visitorIdProvider()?.takeIf { it.isNotEmpty() } ?: return null
        val sortedArms = entry.arms.sortedBy { it.sortOrder }
        val result = MurmurHash3.assign(
            experimentUid = entry.experimentUid,
            revisionUid = entry.revisionUid,
            assignmentSalt = entry.assignmentSalt,
            visitorId = visitorId,
            trafficAllocationBps = entry.trafficAllocationBps,
            arms = sortedArms
        )

        val assigned = result as? ExperimentV2BucketResult.Assigned ?: return null
        val assignment = ExperimentV2ArmAssignment(
            experimentUid = entry.experimentUid,
            experimentKey = entry.effectiveKey,
            revisionUid = entry.revisionUid,
            armUid = assigned.arm.uid,
            armKey = assigned.arm.key,
            armName = assigned.arm.name,
            isControl = assigned.arm.isControl,
            bucket = assigned.bucket,
            normalizedBucket = assigned.normalizedBucket,
            isPreviewOverride = false,
            bindings = assigned.arm.bindings
        )

        if (emitAssignment) {
            emitAssignmentIfNeeded(assignment)
        }
        return assignment
    }

    private fun resolvePreviewArm(entry: ExperimentV2Entry): ExperimentV2Arm? {
        val target = synchronized(lock) {
            scopedPreviewOverrides[entry.effectiveKey]
                ?: scopedPreviewOverrides[entry.experimentUid]
                ?: previewOverride
        }?.takeIf { it.isNotEmpty() } ?: return null

        val lower = target.lowercase()
        entry.arms.firstOrNull {
            it.key.lowercase() == lower || it.uid.lowercase() == lower
        }?.let { return it }

        if (lower == "control") {
            return entry.arms.firstOrNull { it.isControl } ?: entry.arms.firstOrNull()
        }
        if (lower == "variant") {
            return entry.arms.firstOrNull { !it.isControl } ?: entry.arms.firstOrNull()
        }
        return null
    }

    private fun emitAssignmentIfNeeded(assignment: ExperimentV2ArmAssignment) {
        val sessionKey = sessionIdProvider() ?: "no-session"
        val dedupKey = "$sessionKey|${assignment.experimentUid}|${assignment.revisionUid}|${assignment.armUid}"
        val inserted = synchronized(lock) { emittedAssignments.add(dedupKey) }
        if (!inserted) return
        eventEmitter(ASSIGNED_EVENT_NAME, baseEventParams(assignment))
    }

    private fun baseEventParams(assignment: ExperimentV2ArmAssignment): Map<String, Any> = mapOf(
        "cypien_experiment_id" to assignment.experimentUid,
        "cypien_experiment_key" to assignment.experimentKey,
        "cypien_experiment_revision_id" to assignment.revisionUid,
        "cypien_variant_id" to assignment.armUid,
        "cypien_variant_key" to assignment.armKey,
        "cypien_is_control" to assignment.isControl,
        "cypien_assignment_version" to 2,
        "cypien_assignment_algorithm" to MurmurHash3.ASSIGNMENT_ALGORITHM
    )

    private fun loadPersistedCache() {
        val p = prefs ?: return
        val storedPreview = p.getString(previewStorageKey, null)
        if (!storedPreview.isNullOrEmpty()) previewOverride = storedPreview
        val raw = p.getString(cacheDataKey, null) ?: return
        val parsed = parseManifest(raw) ?: return
        cachedManifest = parsed
        cachedETag = p.getString(cacheETagKey, null)
        cachedAtMs = p.getLong(cacheTimeKey, 0L)
    }

    private fun storeManifest(manifest: ExperimentV2Manifest, rawJson: String, etag: String?) {
        val ts = nowMs()
        synchronized(lock) {
            cachedManifest = manifest
            cachedETag = etag
            cachedAtMs = ts
        }
        prefs?.edit()?.apply {
            putString(cacheDataKey, rawJson)
            if (etag != null) putString(cacheETagKey, etag) else remove(cacheETagKey)
            putLong(cacheTimeKey, ts)
            apply()
        }
    }

    private fun freshCachedManifest(): ExperimentV2Manifest? = synchronized(lock) {
        val m = cachedManifest ?: return null
        if (nowMs() - cachedAtMs < cacheTtlMs) m else null
    }

    private suspend fun defaultFetch(url: String, apiKey: String, etag: String?): FetchOutcome =
        withContext(Dispatchers.IO) {
            var conn: HttpURLConnection? = null
            try {
                conn = (URL(url).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 8_000
                    readTimeout = 8_000
                    setRequestProperty("Accept", "application/json")
                    if (apiKey.isNotEmpty()) setRequestProperty("X-Cypien-Api-Key", apiKey)
                    if (!etag.isNullOrEmpty()) setRequestProperty("If-None-Match", etag)
                }
                val code = conn.responseCode
                if (code == HttpURLConnection.HTTP_NOT_MODIFIED) return@withContext FetchOutcome.NotModified
                if (code !in 200..299) return@withContext FetchOutcome.Failure
                val body = conn.inputStream.bufferedReader().use { it.readText() }
                val parsed = parseManifest(body) ?: return@withContext FetchOutcome.Failure
                FetchOutcome.Manifest(parsed, body, conn.getHeaderField("ETag"))
            } catch (_: Exception) {
                FetchOutcome.Failure
            } finally {
                conn?.disconnect()
            }
        }
}
