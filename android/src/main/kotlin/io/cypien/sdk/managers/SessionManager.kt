package io.cypien.sdk.managers

import io.cypien.sdk.core.*
import io.cypien.sdk.storage.StorageProvider
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.*

/**
 * Manages session lifecycle — mirror of iOS `SessionManager.swift`.
 * Platform differences:
 *   UIApplicationDelegate notifications → [AppLifecycleObserver] (ProcessLifecycleOwner)
 *   Date() → System.currentTimeMillis()
 */
internal class SessionManager(
    private val storage: StorageProvider,
    private val config: CypienConfig
) {
    companion object {
        private const val SESSION_TIMEOUT_MS = 30 * 60 * 1000L
    }

    var currentSession: CypienUserSession? = null
        private set

    /** Current session duration in seconds. */
    val sessionDurationSeconds: Double
        get() = currentSession?.let { (System.currentTimeMillis() - it.sessionStart) / 1000.0 } ?: 0.0

    private var backgroundedAt: Long = 0L

    // MARK: - Start / Restore

    fun startSession() {
        val saved = loadSession()
        if (saved != null && !isExpired(saved)) {
            currentSession = saved.copy(isNewSession = false)
            log("Session resumed: ${saved.sessionId}")
        } else {
            createNewSession(detectSource())
        }
    }

    // MARK: - New session

    private fun createNewSession(source: CypienSessionSource) {
        // Reset GA4Bridge session state for new session
        try { io.cypien.sdk.emitters.GA4Bridge.onNewSession() } catch (_: Exception) {}
        // Reset per-session counters (engagement, event_count, landing) for /collect emitter
        try { io.cypien.sdk.emitters.CollectEmitter.onNewSession() } catch (_: Exception) {}

        val now    = System.currentTimeMillis()
        val number = storage.incrementAndGetSessionNumber()

        val session = CypienUserSession(
            sessionId            = UUID.randomUUID().toString(),
            sessionStart         = now,
            isNewSession         = true,
            sessionSource        = source,
            timeZone             = TimeZone.getDefault().id,
            lastActivityTime     = now,
            lastEngagementTime   = now,
            lastGA4EventTime     = now,
            sessionNumber        = number,
            sessionStartDate     = todayString()
        )

        currentSession = session
        saveSession(session)
        log("New session: ${session.sessionId} source=${source.name} #$number")

        fireSessionEvents(isNewUser = number == 1)
    }

    fun forceNewSession() {
        currentSession?.let { s ->
            saveSession(s.copy(sessionEnd = System.currentTimeMillis()))
        }
        createNewSession(detectSource())
    }

    // MARK: - Engagement update

    fun updateEngagementTime() {
        val session = currentSession ?: return
        val now = System.currentTimeMillis()

        if (session.sessionStartDate != todayString()) {
            log("Midnight rollover → new session")
            createNewSession(CypienSessionSource.DIRECT)
            return
        }
        if (isExpired(session)) {
            log("Session timeout → new session")
            createNewSession(detectSource())
            return
        }

        val elapsed = now - session.lastEngagementTime
        currentSession = session.copy(
            engagementTimeMs    = session.engagementTimeMs + if (elapsed in 1..<SESSION_TIMEOUT_MS) elapsed.toDouble() else 0.0,
            lastEngagementTime  = now,
            engagementEventCount = session.engagementEventCount + 1,
            lastActivityTime    = now
        )
        saveSession(currentSession!!)
    }

    fun updateGA4EventTracking() {
        val s = currentSession ?: return
        currentSession = s.copy(
            lastGA4EventTime = System.currentTimeMillis(),
            ga4EventCount    = s.ga4EventCount + 1
        )
        saveSession(currentSession!!)
    }

    // MARK: - Lifecycle (called by AppLifecycleObserver)

    fun onForeground() {
        if (backgroundedAt == 0L) return
        val elapsed = System.currentTimeMillis() - backgroundedAt
        backgroundedAt = 0L
        if (elapsed >= SESSION_TIMEOUT_MS) {
            log("Resumed after ${elapsed/1000}s → new session")
            createNewSession(detectSource())
        } else {
            updateEngagementTime()
        }
    }

    fun onBackground() {
        backgroundedAt = System.currentTimeMillis()
        currentSession?.let { saveSession(it.copy(lastActivityTime = backgroundedAt)) }
    }

    // MARK: - Persistence (JSON via SharedPreferences)

    private fun saveSession(session: CypienUserSession) {
        val json = JSONObject().apply {
            put("session_id",            session.sessionId)
            put("session_start",         session.sessionStart)
            put("is_new_session",        session.isNewSession)
            put("session_source",        session.sessionSource.name)
            put("time_zone",             session.timeZone ?: "")
            put("last_activity_time",    session.lastActivityTime)
            put("engagement_time_ms",    session.engagementTimeMs)
            put("last_engagement_time",  session.lastEngagementTime)
            put("engagement_event_count", session.engagementEventCount)
            put("last_ga4_event_time",   session.lastGA4EventTime)
            put("ga4_event_count",       session.ga4EventCount)
            put("session_number",        session.sessionNumber)
            put("session_start_date",    session.sessionStartDate)
        }
        storage.saveSession(json.toString())
    }

    private fun loadSession(): CypienUserSession? {
        val raw = storage.loadSession() ?: return null
        return try {
            val j = JSONObject(raw)
            CypienUserSession(
                sessionId            = j.getString("session_id"),
                sessionStart         = j.getLong("session_start"),
                isNewSession         = j.getBoolean("is_new_session"),
                sessionSource        = runCatching { CypienSessionSource.valueOf(j.getString("session_source")) }.getOrDefault(CypienSessionSource.DIRECT),
                timeZone             = j.optString("time_zone").ifEmpty { null },
                lastActivityTime     = j.getLong("last_activity_time"),
                engagementTimeMs     = j.getDouble("engagement_time_ms"),
                lastEngagementTime   = j.getLong("last_engagement_time"),
                engagementEventCount = j.getInt("engagement_event_count"),
                lastGA4EventTime     = j.getLong("last_ga4_event_time"),
                ga4EventCount        = j.getInt("ga4_event_count"),
                sessionNumber        = j.getInt("session_number"),
                sessionStartDate     = j.getString("session_start_date")
            )
        } catch (_: Exception) { null }
    }

    // MARK: - Helpers

    private fun isExpired(session: CypienUserSession): Boolean =
        (System.currentTimeMillis() - session.lastActivityTime) >= SESSION_TIMEOUT_MS

    private fun todayString(): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())

    private fun detectSource(): CypienSessionSource {
        val hint = storage.memory.get<String>("cypien_session_source_hint")
        if (hint != null) {
            storage.memory.remove("cypien_session_source_hint")
            return runCatching { CypienSessionSource.valueOf(hint) }.getOrDefault(CypienSessionSource.DIRECT)
        }
        return CypienSessionSource.DIRECT
    }

    private fun fireSessionEvents(isNewUser: Boolean) {
        io.cypien.sdk.core.CypienSDK.track("session_start")
        if (isNewUser) io.cypien.sdk.core.CypienSDK.track("first_visit")
    }

    private fun log(msg: String) = io.cypien.sdk.core.CypienSDK.log("[SessionManager] $msg")
}
