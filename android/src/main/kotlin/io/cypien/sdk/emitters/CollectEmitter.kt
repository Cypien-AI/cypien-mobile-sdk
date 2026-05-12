package io.cypien.sdk.emitters

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import io.cypien.sdk.core.CypienConfig
import io.cypien.sdk.core.CypienSDK
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Sends GA4-style events to `POST {collectBaseURL}/collect`.
 *
 * Parity goal: mirror `cypien-cro-client-script/src/trackers/collectTracker.ts` so the
 * backend's `ga4_events` ingest treats web and Android rows identically.
 *
 * Android counterpart of iOS `CollectEmitter.swift`. Same guarantees:
 *  - Disk persistence via [CollectQueue] (process kill survivable)
 *  - Lifecycle flush (`onBackground`, `flushSync` on terminate)
 *  - Exponential backoff retry (1s, 4s, 16s) on network/5xx; 4xx → ack (terminal)
 *  - Reachability-driven flush via `ConnectivityManager.NetworkCallback`
 *  - Server dedups by `eventId` → retries do not duplicate
 */
internal object CollectEmitter {

    // MARK: - Config

    private const val BATCH_MAX = 20
    private const val BATCH_INTERVAL_SECONDS = 2L
    private const val MAX_RETRIES = 3
    private const val REQUEST_TIMEOUT_MS = 15_000

    // MARK: - State

    @Volatile private var config: CypienConfig? = null
    @Volatile private var clientId: String = ""
    @Volatile private var userIdOverride: String? = null
    private val userProperties = HashMap<String, Any?>()

    @Volatile private var queue: CollectQueue? = null
    @Volatile private var appContext: Context? = null
    private val executor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor()
    @Volatile private var timerFuture: ScheduledFuture<*>? = null
    @Volatile private var connectivityManager: ConnectivityManager? = null
    @Volatile private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val isReachable = AtomicBoolean(true)
    private val isFlushing = AtomicBoolean(false)
    private val started = AtomicBoolean(false)

    private val lastEventAtMs = AtomicReference<Long?>(null)
    private val eventCounter = AtomicInteger(0)
    @Volatile private var landingScreen: String? = null

    // MARK: - Lifecycle

    fun start(context: Context, config: CypienConfig, clientId: String) {
        executor.submit {
            this.appContext = context.applicationContext
            this.config = config
            this.clientId = clientId
            if (queue == null) queue = CollectQueue(this.appContext!!)
            if (started.compareAndSet(false, true)) {
                startTimer()
                startReachability()
            }
            log("started — endpoint=${endpointUrl()?.toString() ?: "?"} pending=${queue?.count ?: 0}")
            // Drain any pending events from previous launches
            if ((queue?.count ?: 0) > 0) flushInternal("startup")
        }
    }

    fun setUserId(userId: String?) {
        executor.submit { userIdOverride = userId }
    }

    fun setUserProperties(props: Map<String, Any>) {
        executor.submit {
            for ((k, v) in props) userProperties[k] = v
        }
    }

    /** Called from `SessionManager` on new session — resets per-session counters. */
    fun onNewSession() {
        executor.submit {
            lastEventAtMs.set(null)
            eventCounter.set(0)
            landingScreen = null
        }
    }

    // MARK: - Enqueue

    /**
     * Enqueue an event. [rawParams] come from `ConversionManager.buildPayload` (screen_name,
     * session_id, session_number, items, etc. already included).
     */
    fun enqueue(eventName: String, rawParams: Map<String, Any>, extraUserProps: Map<String, Any>? = null) {
        executor.submit {
            val cfg = config ?: return@submit
            if (!cfg.collectEnabled) return@submit
            if (clientId.isEmpty()) return@submit
            val ctx = appContext ?: return@submit
            val q = queue ?: return@submit

            val now = System.currentTimeMillis()
            val engagementMs: Int = lastEventAtMs.get()?.let { last ->
                val delta = now - last
                if (delta < 0) 0 else if (delta > 30_000) 30_000 else delta.toInt()
            } ?: 0
            lastEventAtMs.set(now)
            val counter = eventCounter.incrementAndGet()

            // First screen_view in session becomes landing_page
            if (landingScreen == null && eventName == "screen_view") {
                (rawParams["screen_name"] as? String)?.takeIf { it.isNotEmpty() }?.let {
                    landingScreen = it
                }
            }

            val workspaceIdStr = cfg.workspaceId
            val builtParams: Map<String, Any> = CollectParamBuilder.build(
                ctx = ctx,
                eventName = eventName,
                rawParams = rawParams,
                clientId = clientId,
                workspaceId = workspaceIdStr,
                engagementTimeMsec = engagementMs,
                eventCount = counter,
                landingScreen = landingScreen
            )

            @Suppress("UNCHECKED_CAST")
            val sanitized = CollectParamSanitizer.sanitize(builtParams as Map<String, Any?>)

            // Merge user properties (stored + per-call)
            val mergedUp: Map<String, Any?>? = if (userProperties.isEmpty() && extraUserProps.isNullOrEmpty()) {
                null
            } else {
                val merged = HashMap<String, Any?>()
                merged.putAll(userProperties)
                extraUserProps?.let { merged.putAll(it) }
                merged
            }

            // Wire-out event_name transform — calc-aggregator filters by these names.
            // SDK internal code keeps mobile GA4 standard (screen_view, search); only the
            // /collect wire is renamed so backend aggregations work.
            val wireEventName = mapEventName(eventName)

            val event = CollectEvent(
                eventId = newEventId(),
                name = wireEventName,
                timestampMicros = (now * 1000L).toString(),
                params = sanitized,
                userProperties = mergedUp
            )

            q.append(event)

            // Web parity: every tracked event also emits a `cypien_behavioral_summary`
            // alongside, so calc_daily_stats_by_interest's showing-interest aggregation
            // (event_name = 'cypien_behavioral_summary' + event_params->>'cypien_interest_id')
            // gets populated for mobile traffic. Skip recursion for the summary event itself.
            if (eventName != "cypien_behavioral_summary") {
                val summaryParams = buildBehavioralSummaryParams(
                    ctx = ctx,
                    clientId = clientId,
                    workspaceId = workspaceIdStr,
                    engagementTimeMsec = engagementMs,
                    eventCount = counter,
                    landingScreen = landingScreen
                )
                @Suppress("UNCHECKED_CAST")
                val summarySanitized = CollectParamSanitizer.sanitize(summaryParams as Map<String, Any?>)
                val summary = CollectEvent(
                    eventId = newEventId(),
                    name = "cypien_behavioral_summary",
                    timestampMicros = (now * 1000L).toString(),
                    params = summarySanitized,
                    userProperties = mergedUp
                )
                q.append(summary)
            }

            if (q.count >= BATCH_MAX) flushInternal("batchFull")
        }
    }

    /** Maps SDK-internal event names to the names calc-aggregator filters on. */
    private fun mapEventName(name: String): String = when (name) {
        "screen_view" -> "page_view"
        "search"      -> "site_search"
        else          -> name
    }

    /**
     * Build params for `cypien_behavioral_summary` event — mirrors web's
     * `dataBuilderManager.ts#L308` payload. Pulls from ProcessorManager + SessionManager +
     * ScreenManager + InterestManager + DeepLinkManager (all already running).
     */
    private fun buildBehavioralSummaryParams(
        ctx: android.content.Context,
        clientId: String,
        workspaceId: String,
        engagementTimeMsec: Int,
        eventCount: Int,
        landingScreen: String?
    ): Map<String, Any> {
        // Start from the same hot-column base as a regular event.
        val p = HashMap<String, Any>()
        p.putAll(CollectParamBuilder.build(
            ctx = ctx,
            eventName = "cypien_behavioral_summary",
            rawParams = emptyMap(),
            clientId = clientId,
            workspaceId = workspaceId,
            engagementTimeMsec = engagementTimeMsec,
            eventCount = eventCount,
            landingScreen = landingScreen
        ))

        val proc = io.cypien.sdk.processors.ProcessorManager
        val analytics = proc.analyticsPayload()
        val segPay = proc.segmentPayload()
        val patPay = proc.patternPayload()

        // Segment
        (segPay?.get("dominant_segment") as? String)?.takeIf { it.isNotEmpty() }
            ?.let { p["cypien_dominant_segment"] = it }
        (segPay?.get("confidence") as? Double)?.let { p["cypien_segment_confidence"] = round2(it) }
        (segPay?.get("count") as? Int)?.let { p["cypien_segment_count"] = it }

        // Pattern
        (patPay?.get("dominant_pattern") as? String)?.takeIf { it.isNotEmpty() }
            ?.let { p["cypien_dominant_pattern"] = it }
        (patPay?.get("confidence") as? Double)?.let { p["cypien_pattern_confidence"] = round2(it) }

        // Predictive scores (0–1, 2dp)
        (analytics["bounce_risk"] as? Double)?.let       { p["cypien_bounce_risk_score"]       = round2(it) }
        (analytics["conversion_intent"] as? Double)?.let { p["cypien_conversion_intent_score"] = round2(it) }
        (analytics["cart_abdomen"] as? Double)?.let      { p["cypien_cart_abandonment_score"]  = round2(it) }

        // Session metrics
        io.cypien.sdk.core.CypienSDK.sessionManager?.currentSession?.let { session ->
            val durationSec = io.cypien.sdk.core.CypienSDK.sessionManager?.sessionDurationSeconds ?: 0.0
            p["cypien_session_duration_ms"] = (durationSec * 1000).toLong()
            p["cypien_engagement_time_ms"]  = session.engagementTimeMs.toLong()
            p["cypien_ga4_event_count"]     = session.ga4EventCount
        }
        val pageCount = io.cypien.sdk.core.CypienSDK.screenManager?.screenHistory?.size ?: 0
        p["cypien_page_count"] = pageCount
        p["cypien_is_bounce"]  = pageCount <= 1

        // Interest — CRITICAL: showing-interest aggregation requires this exact key.
        io.cypien.sdk.core.CypienSDK.interestManager?.effectiveInterest
            ?.takeIf { it.isNotEmpty() && it != "-1" }
            ?.let { p["cypien_interest_id"] = it }

        // UTM (latest deep link)
        io.cypien.sdk.managers.DeepLinkManager.getStoredUTMParams()?.let { utm ->
            utm["utm_source"]?.let   { p["cypien_utm_source"]   = it }
            utm["utm_medium"]?.let   { p["cypien_utm_medium"]   = it }
            utm["utm_campaign"]?.let { p["cypien_utm_campaign"] = it }
            utm["utm_term"]?.let     { p["cypien_utm_term"]     = it }
            utm["utm_content"]?.let  { p["cypien_utm_content"]  = it }
        }

        return p
    }

    private fun round2(d: Double): Double = Math.round(d * 100.0) / 100.0

    // MARK: - Flush

    fun flush(reason: String) {
        executor.submit { flushInternal(reason) }
    }

    /** Synchronous flush — used on app terminate. Blocks up to [timeoutMs]. */
    fun flushSync(timeoutMs: Long = 5_000) {
        val latch = CountDownLatch(1)
        executor.submit { flushInternal("terminate") { latch.countDown() } }
        try { latch.await(timeoutMs, TimeUnit.MILLISECONDS) } catch (_: InterruptedException) {}
    }

    private fun flushInternal(reason: String, completion: (() -> Unit)? = null) {
        val cfg = config
        val q = queue
        if (cfg == null || q == null || !cfg.collectEnabled) { completion?.invoke(); return }
        if (!isReachable.get()) {
            log("flush($reason) skipped — offline (${q.count} pending)")
            completion?.invoke(); return
        }
        if (!isFlushing.compareAndSet(false, true)) { completion?.invoke(); return }

        val batch = q.peek(BATCH_MAX)
        if (batch.isEmpty()) {
            isFlushing.set(false)
            completion?.invoke()
            return
        }

        send(batch, attempt = 0) { success ->
            executor.submit {
                if (success) {
                    q.ack(batch)
                    log("✅ flush($reason) sent=${batch.size} remaining=${q.count}")
                }
                isFlushing.set(false)
                if (success && q.count > 0) flushInternal("drain", completion)
                else completion?.invoke()
            }
        }
    }

    // MARK: - HTTP send

    private fun send(batch: List<CollectEvent>, attempt: Int, onResult: (Boolean) -> Unit) {
        val cfg = config ?: return onResult(false)
        val url = endpointUrl() ?: return onResult(false)

        val workspaceIdInt = cfg.workspaceId.toIntOrNull() ?: run {
            log("❌ workspaceId is not numeric: '${cfg.workspaceId}' — dropping batch")
            onResult(true) // ack (terminal — never recoverable)
            return
        }

        val payload = CollectBatch(
            workspaceId = workspaceIdInt,
            clientId = clientId,
            userId = userIdOverride ?: CypienSDK.storage?.getUserId(),
            events = batch
        )
        val bodyStr = payload.toJson().toString()

        log("📦 payload: $bodyStr")
        log("📤 POST ${url} batch=${batch.size} attempt=${attempt + 1}")

        executor.submit {
            try {
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    setRequestProperty("Content-Type", "application/json")
                    doOutput = true
                    connectTimeout = REQUEST_TIMEOUT_MS
                    readTimeout = REQUEST_TIMEOUT_MS
                }
                OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { it.write(bodyStr) }
                val code = conn.responseCode
                when {
                    code in 200..299 -> {
                        val respBody = runCatching {
                            conn.inputStream.bufferedReader().use { it.readText() }
                        }.getOrDefault("")
                        log("✅ HTTP $code — batch=${batch.size} accepted response=$respBody")
                        conn.disconnect()
                        onResult(true)
                    }
                    code in 400..499 -> {
                        conn.disconnect()
                        log("⚠️ HTTP $code — terminal (ack'd to avoid loop)")
                        onResult(true)
                    }
                    else -> {
                        conn.disconnect()
                        log("❌ HTTP $code attempt=${attempt + 1}")
                        scheduleRetry(batch, attempt, onResult)
                    }
                }
            } catch (e: Exception) {
                log("❌ network error: ${e.message} attempt=${attempt + 1}")
                scheduleRetry(batch, attempt, onResult)
            }
        }
    }

    private fun scheduleRetry(batch: List<CollectEvent>, attempt: Int, onResult: (Boolean) -> Unit) {
        if (attempt + 1 >= MAX_RETRIES) {
            log("⏸️ retries exhausted — leaving ${batch.size} event(s) on disk for next flush")
            onResult(false)
            return
        }
        val delaySec = Math.pow(4.0, attempt.toDouble()).toLong() // 1, 4, 16
        executor.schedule({ send(batch, attempt + 1, onResult) }, delaySec, TimeUnit.SECONDS)
    }

    private fun endpointUrl(): URL? {
        val cfg = config ?: return null
        val base = cfg.collectBaseURL.toString().trimEnd('/')
        // collectBaseURL already includes `/api/v1` — append only `/collect`.
        return try { URL("$base/collect") } catch (_: Exception) { null }
    }

    // MARK: - Timer

    private fun startTimer() {
        timerFuture?.cancel(false)
        timerFuture = executor.scheduleWithFixedDelay(
            { flushInternal("timer") },
            BATCH_INTERVAL_SECONDS,
            BATCH_INTERVAL_SECONDS,
            TimeUnit.SECONDS
        )
    }

    // MARK: - Reachability

    private fun startReachability() {
        val ctx = appContext ?: return
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        connectivityManager = cm

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                val wasReachable = isReachable.getAndSet(true)
                if (!wasReachable) {
                    log("🌐 reachable again — forcing flush")
                    flush("reachability")
                }
            }
            override fun onLost(network: Network) {
                isReachable.set(false)
            }
        }

        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                cm.registerDefaultNetworkCallback(callback)
            } else {
                val req = NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .build()
                cm.registerNetworkCallback(req, callback)
            }
            networkCallback = callback
            // Initialize current state
            @Suppress("DEPRECATION")
            val initiallyOnline = cm.activeNetworkInfo?.isConnected ?: true
            isReachable.set(initiallyOnline)
        } catch (e: Exception) {
            log("reachability monitor failed: ${e.message} — assuming online")
            isReachable.set(true)
        }
    }

    private fun log(msg: String) = CypienSDK.log("[CollectEmitter] $msg")
}
