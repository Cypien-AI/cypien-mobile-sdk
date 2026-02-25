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
                    CypienSDK.sessionManager?.updateEngagementTime()
                }
            }
        }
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

        tracks.add(track)
    }

    // MARK: - Data access

    fun getTracks(): List<CypienTouchTrack> = tracks.toList()

    fun clearTracks(upTo: Long) {
        tracks.removeIf { it.timestamp <= upTo }
    }

    fun clearAll() = tracks.clear()
}
