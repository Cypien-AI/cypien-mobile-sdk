package io.cypien.sdk.trackers

import android.util.DisplayMetrics
import io.cypien.sdk.core.CypienSDK
import io.cypien.sdk.core.CypienTouchTrack
import io.cypien.sdk.core.CypienTouchType
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Records touch move and tap events.
 * Android mirror of iOS `TouchTracker.swift`.
 *
 * Platform difference:
 *   iOS: UIWindow.sendEvent swizzle (automatic, global)
 *   Android: Manual — app must call [onTouchEvent] from Activity/Fragment,
 *   OR use [CypienTouchListener] attached to the root view.
 *
 * Throttle: max 1 TOUCH_MOVE per 100ms (same as iOS).
 */
object TouchTracker {

    private val tracks = CopyOnWriteArrayList<CypienTouchTrack>()
    private var lastMoveTime = 0L
    private const val THROTTLE_MS = 100L

    @Volatile private var isTracking = false
    private var screenWidth  = 1f
    private var screenHeight = 1f
    /** Hard cap on stored MOVE events — prevents OOM on long sessions. */
    private const val MAX_MOVES = 2000

    private var lastInteractionTime = System.currentTimeMillis()
    private var lastTapTime = 0L
    private var lastTapX = 0f
    private var lastTapY = 0f
    private var consecutiveTaps = 0
    @Volatile private var _rageTapCount = 0

    /** Time in seconds since the last touch interaction. */
    val timeSinceLastInteraction: Double
        get() = (System.currentTimeMillis() - lastInteractionTime) / 1000.0

    /** Number of rage taps detected during the session. */
    val rageTapCount: Int
        get() = _rageTapCount

    // MARK: - Start

    fun start(metrics: DisplayMetrics? = null) {
        metrics?.let { screenWidth = it.widthPixels.toFloat(); screenHeight = it.heightPixels.toFloat() }
        isTracking = true
    }

    fun stop() { isTracking = false }

    // MARK: - Touch event (call from Activity.dispatchTouchEvent or root View.onTouchEvent)

    fun onTouchEvent(event: android.view.MotionEvent) {
        if (!isTracking) return

        val now = System.currentTimeMillis()
        lastInteractionTime = now

        when (event.actionMasked) {
            android.view.MotionEvent.ACTION_MOVE -> {
                if (now - lastMoveTime >= THROTTLE_MS) {
                    lastMoveTime = now
                    record(event, CypienTouchType.TOUCH_MOVE)
                }
            }
            android.view.MotionEvent.ACTION_UP -> {
                if (event.pointerCount == 1) {
                    record(event, CypienTouchType.TOUCH_TAP)
                    detectRageTap(now, event.x, event.y)
                    CypienSDK.sessionManager?.updateEngagementTime()
                }
            }
        }
    }

    private fun detectRageTap(now: Long, x: Float, y: Float) {
        val dx = kotlin.math.abs(x - lastTapX)
        val dy = kotlin.math.abs(y - lastTapY)
        val withinWindow = now - lastTapTime <= 300L
        val withinDistance = dx <= 50f && dy <= 50f

        if (withinWindow && withinDistance) {
            consecutiveTaps++
            if (consecutiveTaps >= 2) {
                _rageTapCount++
            }
        } else {
            consecutiveTaps = 1
            lastTapX = x
            lastTapY = y
        }
        lastTapTime = now
    }

    private fun record(event: android.view.MotionEvent, type: CypienTouchType) {
        val x = event.x
        val y = event.y

        val track = CypienTouchTrack(
            type        = type,
            x           = x,
            y           = y,
            elementId   = null,   // resolved by view hit-test in Activity if needed
            viewClass   = null,
            timestamp   = System.currentTimeMillis(),
            normalizedX = if (screenWidth  > 0) x / screenWidth  else 0f,
            normalizedY = if (screenHeight > 0) y / screenHeight else 0f
        )

        // Drop oldest MOVE events when cap is reached (bulk removal to amortize cost)
        if (type == CypienTouchType.TOUCH_MOVE) {
            var overflow = tracks.count { it.type == CypienTouchType.TOUCH_MOVE } - MAX_MOVES + 1
            for (existing in tracks) {
                if (overflow <= 0) break
                if (existing.type == CypienTouchType.TOUCH_MOVE && tracks.remove(existing)) overflow--
            }
        }
        tracks.add(track)
    }

    // MARK: - Data access

    fun getTracks(): List<CypienTouchTrack> = tracks.toList()

    fun clearTracks(upTo: Long) {
        for (track in tracks) {
            if (track.timestamp <= upTo) tracks.remove(track)
        }
    }

    fun clearAll() = tracks.clear()
}
