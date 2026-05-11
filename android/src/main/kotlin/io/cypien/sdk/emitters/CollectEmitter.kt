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
 * Sends GA4-style events to `POST {collectBaseURL}/script/collect`.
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

            val event = CollectEvent(
                eventId = newEventId(),
                name = eventName,
                timestampMicros = (now * 1000L).toString(),
                params = sanitized,
                userProperties = mergedUp
            )

            q.append(event)

            if (q.count >= BATCH_MAX) flushInternal("batchFull")
        }
    }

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
                conn.disconnect()
                when {
                    code in 200..299 -> onResult(true)
                    code in 400..499 -> {
                        log("⚠️ HTTP $code — terminal (ack'd to avoid loop)")
                        onResult(true)
                    }
                    else -> {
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
        return try { URL("$base/script/collect") } catch (_: Exception) { null }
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
