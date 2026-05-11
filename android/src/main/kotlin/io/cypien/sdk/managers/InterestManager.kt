package io.cypien.sdk.managers

import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienInterestHierarchy
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienWorkspaceSettings
import io.cypien.sdk.storage.StorageProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Manages user interest data — Android equivalent of iOS `InterestManager`.
 * Mobile mirror of web's `interestManager.ts`.
 *
 * Responsibilities:
 *   1. Fetch interest: `GET {baseURL}/script/user/insterest-data/{userId}`
 *   2. Cache in SharedPreferences + memory for fast synchronous reads
 *   3. Auto-refresh every 20 minutes
 *   4. Compute sub-interests from workspace interestHierarchy
 *   5. Interest override support (A/B test, UTM deep link — 30 day expiry)
 *   6. Evaluate interestDetectRules for manual detection
 */
internal class InterestManager(
    private val storage: StorageProvider,
    config: CypienConfig
) {

    companion object {
        private const val CACHE_KEY = "cypien_interest_data_v1"
        private const val REFRESH_MINUTES = 20.0
        private const val OVERRIDE_EXPIRATION_DAYS = 30

        /**
         * Compute child interests from the hierarchy tree.
         * Web equivalent: `computeSubInterests()` in interestManager.ts
         */
        fun computeSubInterests(interestId: String, hierarchy: CypienInterestHierarchy?): List<String> {
            val interests = hierarchy?.interests ?: return emptyList()
            if (interests.isEmpty()) return emptyList()

            // Find parent node (match by id or secondId — mirrors web logic)
            val parentNode = interests.find { node ->
                (node.secondId != null && node.secondId == interestId) ||
                    node.id == interestId
            } ?: return emptyList()

            // Collect children, sorted by priority
            return interests
                .filter { it.parentId != null && it.parentId == parentNode.id }
                .sortedBy { it.priority }
                .map { it.secondId ?: it.id }
        }
    }

    // Base URL derived from endpointURL
    private val baseURL: String

    init {
        val endpoint = config.endpointURL.toString()
        val url = URL(endpoint)
        baseURL = "${url.protocol}://${url.host}" +
            (if (url.port != -1 && url.port != url.defaultPort) ":${url.port}" else "")

        // Load cached data immediately
        loadFromCache()
    }

    // MARK: - State

    /** Current interest ID from backend (cached) */
    var currentInterest: String? = null
        private set

    /** Sub-interests computed from interestHierarchy */
    var subInterests: List<String> = emptyList()
        private set

    /** Full interest data including metadata */
    private var interestData: InterestCacheData? = null

    /** Override interest (from A/B test or UTM deep link) */
    var overrideInterest: String? = null
        private set
    private var overrideExpiry: Long = 0L

    /** Callbacks notified when interest changes */
    private val callbacks = mutableListOf<(String?) -> Unit>()

    /** Prevents duplicate in-flight fetches */
    @Volatile
    private var isFetching = false

    // MARK: - Cache Data

    private data class InterestCacheData(
        val interest: String,
        val subInterests: List<String>,
        val updatedAt: Long,     // Unix millis
        val lockedAt: Long? = null // Override expiry (millis)
    )

    // MARK: - Effective Interest

    /**
     * Returns the active interest — override if valid, otherwise backend interest.
     * Other managers should use this (ContentManager, GA4Bridge, Emitter).
     */
    val effectiveInterest: String?
        get() {
            val override = overrideInterest
            if (override != null && overrideExpiry > 0 && System.currentTimeMillis() < overrideExpiry) {
                return override
            }
            return currentInterest
        }

    // MARK: - Fetch Interest

    /**
     * Fetch interest from backend. Called on SDK init and periodically.
     * Mirrors web's `getInterestData()`:
     *   - No cache -> fetch from server
     *   - Cache >20 min old -> refresh
     *   - Override expired (lockedAt passed) -> refresh
     */
    suspend fun fetchInterest(): String? {
        // Check if refresh needed
        val cached = interestData
        if (cached != null) {
            val minutesSinceUpdate = (System.currentTimeMillis() - cached.updatedAt) / 60_000.0
            val overrideExpired = cached.lockedAt?.let { System.currentTimeMillis() >= it } ?: false

            if (minutesSinceUpdate <= REFRESH_MINUTES && !overrideExpired) {
                return cached.interest
            }
        }

        // Fetch from server
        val serverInterest = fetchFromServer() ?: return currentInterest

        // Update state
        val hierarchy = CypienSDK.workspaceSettings.interestHierarchy
        val subs = computeSubInterests(serverInterest, hierarchy)

        val data = InterestCacheData(
            interest = serverInterest,
            subInterests = subs,
            updatedAt = System.currentTimeMillis(),
            lockedAt = null
        )

        currentInterest = serverInterest
        subInterests = subs
        interestData = data
        saveToCache(data)

        notifyCallbacks(serverInterest)
        CypienSDK.log("[InterestManager] Interest updated: $serverInterest")
        return serverInterest
    }

    // MARK: - Interest Detect (Manual)

    /**
     * Evaluate interestDetectRules from remote config.
     * Developer calls: CypienSDK.interestDetect(source, userType, trigger)
     *
     * Returns matched interest name, or null if no match.
     */
    fun detectInterest(source: String, userType: String, trigger: String): String? {
        val rules = CypienSDK.workspaceSettings.interestDetectRules

        val match = rules.firstOrNull {
            it.source == source && it.userType == userType && it.trigger == trigger
        }

        if (match == null) {
            CypienSDK.log("[InterestManager] interestDetect: no matching rule for source=$source userType=$userType trigger=$trigger")
            return null
        }

        setOverride(match.interestId, OVERRIDE_EXPIRATION_DAYS)
        CypienSDK.log("[InterestManager] interestDetect matched: ${match.interestName} (id=${match.interestId})")
        return match.interestName
    }

    // MARK: - Override (A/B test, UTM)

    /**
     * Set an interest override.
     * Web equivalent: `setInterestData(interest, endTime)` in interestManager.ts
     */
    fun setOverride(interest: String, durationDays: Int) {
        val expiry = System.currentTimeMillis() + durationDays * 24L * 3600L * 1000L
        overrideInterest = interest
        overrideExpiry = expiry

        val hierarchy = CypienSDK.workspaceSettings.interestHierarchy
        val subs = computeSubInterests(interest, hierarchy)

        val data = InterestCacheData(
            interest = interest,
            subInterests = subs,
            updatedAt = System.currentTimeMillis(),
            lockedAt = expiry
        )
        interestData = data
        subInterests = subs
        saveToCache(data)

        notifyCallbacks(interest)
        CypienSDK.log("[InterestManager] Override set: $interest expires in $durationDays days")
    }

    fun clearOverride() {
        overrideInterest = null
        overrideExpiry = 0L
        CypienSDK.log("[InterestManager] Override cleared")
    }

    // MARK: - Callbacks

    fun onInterestUpdated(callback: (String?) -> Unit) {
        callbacks.add(callback)
    }

    // MARK: - Network

    /**
     * Fetch from: GET {workspaceBaseURL}/script/mobile/interest/{userId}?workspaceId={workspaceId}
     * Response: { "audience": "interest_id" }
     */
    private suspend fun fetchFromServer(): String? {
        if (isFetching) return null
        isFetching = true

        return try {
            withContext(Dispatchers.IO) {
                val userId = storage.getOrCreateUserId()
                val workspaceId = CypienSDK.config?.workspaceId
                val wsBaseURL = CypienSDK.config?.workspaceBaseURL?.toString() ?: baseURL
                val url = URL("$wsBaseURL/script/mobile/interest/$userId?workspaceId=$workspaceId")
                val conn = url.openConnection() as HttpURLConnection
                conn.requestMethod = "GET"
                conn.setRequestProperty("Content-Type", "application/json")
                val apiKey = CypienSDK.config?.apiKey
                if (!apiKey.isNullOrEmpty()) {
                    conn.setRequestProperty("X-Cypien-Api-Key", apiKey)
                }
                conn.connectTimeout = 10_000
                conn.readTimeout = 10_000

                try {
                    val code = conn.responseCode
                    if (code == 401) {
                        CypienSDK.log("[InterestManager] 🔑 HTTP 401 — invalid API key, skipping")
                        return@withContext null
                    }
                    if (code != 200) return@withContext null

                    val body = conn.inputStream.bufferedReader().readText()
                    val json = JSONObject(body)
                    val audience = json.optString("audience", "")
                    if (audience.isNotEmpty()) audience else null
                } finally {
                    conn.disconnect()
                }
            }
        } catch (e: Exception) {
            CypienSDK.log("[InterestManager] Fetch error: ${e.message}")
            null
        } finally {
            isFetching = false
        }
    }

    // MARK: - Cache (SharedPreferences)

    private fun loadFromCache() {
        val json = storage.prefs.getString(CACHE_KEY) ?: return
        try {
            val obj = JSONObject(json)
            val data = InterestCacheData(
                interest = obj.getString("interest"),
                subInterests = obj.optJSONArray("subInterests")?.let { arr ->
                    (0 until arr.length()).map { arr.getString(it) }
                } ?: emptyList(),
                updatedAt = obj.getLong("updatedAt"),
                lockedAt = if (obj.has("lockedAt") && !obj.isNull("lockedAt")) obj.getLong("lockedAt") else null
            )

            interestData = data
            currentInterest = data.interest
            subInterests = data.subInterests

            // Restore override if lockedAt is still in the future
            if (data.lockedAt != null && System.currentTimeMillis() < data.lockedAt) {
                overrideInterest = data.interest
                overrideExpiry = data.lockedAt
            }
        } catch (_: Exception) { /* Corrupted cache, ignore */ }
    }

    private fun saveToCache(data: InterestCacheData) {
        val json = JSONObject().apply {
            put("interest", data.interest)
            put("subInterests", org.json.JSONArray(data.subInterests))
            put("updatedAt", data.updatedAt)
            data.lockedAt?.let { put("lockedAt", it) }
        }
        storage.prefs.setString(CACHE_KEY, json.toString())
    }

    /** Last interest value broadcast — used to avoid duplicate `cypien_interest_update` events. */
    private var lastNotifiedInterest: String? = null
    private var hasNotified: Boolean = false

    private fun notifyCallbacks(interest: String?) {
        callbacks.forEach { it(interest) }

        // Fan out a GA4-style `cypien_interest_update` event on every actual change.
        // Flows through ConversionManager.track → CollectEmitter.
        val changed = if (!hasNotified) (interest != null) else (lastNotifiedInterest != interest)
        lastNotifiedInterest = interest
        hasNotified = true

        if (!changed || interest.isNullOrEmpty() || interest == "-1") return

        val params = mutableMapOf<String, Any>(
            "cypien_interest" to interest,
            "cypien_sub_interests" to subInterests,
            "cypien_override_active" to (overrideInterest != null)
        )
        CypienSDK.conversionManager?.track("cypien_interest_update", params)
    }

    // MARK: - Reset (GDPR deleteUserData)

    fun reset() {
        currentInterest = null
        subInterests = emptyList()
        interestData = null
        overrideInterest = null
        overrideExpiry = 0L
        isFetching = false
        storage.prefs.remove(CACHE_KEY)
    }
}
