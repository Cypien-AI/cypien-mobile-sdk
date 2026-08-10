package io.cypien.sdk.trackers

import io.cypien.sdk.core.*
import java.util.concurrent.ConcurrentHashMap

/**
 * Tracks scroll depth and milestones per screen.
 * Android mirror of iOS `ScrollTracker.swift`.
 *
 * Integration:
 *   RecyclerView   — attach [CypienRecyclerScrollListener]
 *   NestedScrollView — override onScrollChanged or call [notifyScroll] manually
 *   ScrollView     — same as NestedScrollView
 */
object ScrollTracker {

    private val tracks = ConcurrentHashMap<String, CypienScrollTrack>()
    @Volatile var isTracking = false

    /** Maximum scroll depth across all tracked screens (0.0 - 100.0). */
    val currentScrollDepth: Double
        get() = tracks.values.maxOfOrNull { it.scrollDepthPercent } ?: 0.0

    fun start() { isTracking = true }
    fun stop()  { isTracking = false }

    // MARK: - Notify scroll
    // Mirror of `createScrollTrackData()` in scrollManager.ts

    fun notifyScroll(screenName: String, scrolledPx: Int, totalContentPx: Int, viewportPx: Int) {
        if (!isTracking) return

        val scrollable = (totalContentPx - viewportPx).coerceAtLeast(1)
        val depthPct   = ((scrolledPx.toDouble() / scrollable) * 100.0).coerceIn(0.0, 100.0)
        val now = System.currentTimeMillis()

        synchronized(tracks) {
            val existing = tracks[screenName]
            val direction = if (scrolledPx >= (existing?.scrollDepthPercent ?: 0.0) * scrollable / 100)
                CypienScrollDirection.DOWN else CypienScrollDirection.UP

            tracks[screenName] = if (existing != null) {
                existing.also { t ->
                    if (depthPct > t.scrollDepthPercent) t.scrollDepthPercent = depthPct
                    t.totalScrollEvents++
                    t.scrollDirection = direction
                    if (depthPct >= 25  && t.scrollMilestones.percent25  == null) t.scrollMilestones.percent25  = now
                    if (depthPct >= 50  && t.scrollMilestones.percent50  == null) t.scrollMilestones.percent50  = now
                    if (depthPct >= 75  && t.scrollMilestones.percent75  == null) t.scrollMilestones.percent75  = now
                    if (depthPct >= 100 && t.scrollMilestones.percent100 == null) t.scrollMilestones.percent100 = now
                }
            } else {
                CypienScrollTrack(
                    screenName         = screenName,
                    scrollDepthPercent = depthPct,
                    totalScrollEvents  = 1,
                    scrollMilestones   = CypienScrollMilestones(
                        percent25  = if (depthPct >= 25)  now else null,
                        percent50  = if (depthPct >= 50)  now else null,
                        percent75  = if (depthPct >= 75)  now else null,
                        percent100 = if (depthPct >= 100) now else null
                    ),
                    scrollDirection = direction
                )
            }
        }
        CypienSDK.sessionManager?.updateEngagementTime()
    }

    fun getTracks(): List<CypienScrollTrack>          = tracks.values.toList()
    fun getTrack(screenName: String): CypienScrollTrack? = tracks[screenName]
    fun clearTrack(screenName: String)                { tracks.remove(screenName) }
    fun clearAll()                                    { tracks.clear() }
}

// MARK: - RecyclerView scroll listener helper

class CypienRecyclerScrollListener(
    private val screenName: String? = null,
    private val recyclerView: androidx.recyclerview.widget.RecyclerView? = null
) : androidx.recyclerview.widget.RecyclerView.OnScrollListener() {

    override fun onScrolled(rv: androidx.recyclerview.widget.RecyclerView, dx: Int, dy: Int) {
        val lm = rv.layoutManager ?: return
        val name = screenName ?: CypienSDK.screenManager?.currentScreen?.screen ?: "unknown"

        val scrolledPx = when (lm) {
            is androidx.recyclerview.widget.LinearLayoutManager -> {
                val firstPos = lm.findFirstVisibleItemPosition()
                val firstView = lm.findViewByPosition(firstPos) ?: return
                (firstPos * (firstView.height + rv.paddingTop)) - firstView.top
            }
            else -> rv.computeVerticalScrollOffset()
        }
        val totalPx   = rv.computeVerticalScrollRange()
        val viewportPx = rv.computeVerticalScrollExtent()

        ScrollTracker.notifyScroll(name, scrolledPx, totalPx, viewportPx)
    }
}
