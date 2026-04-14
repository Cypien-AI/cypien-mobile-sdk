package io.cypien.sdk.managers

import io.cypien.sdk.core.CypienSDK

/**
 * Tracks search events on the app.
 * Android equivalent of iOS SearchManager / web's searchManager.ts.
 */
internal object SearchManager {

    private data class SearchTrack(
        val searchQuery: String,
        val searchType: String,
        val searchTimestamp: Long,
        val searchLocation: String
    )

    private val tracks = mutableListOf<SearchTrack>()

    /** Create a search track. Developer calls CypienSDK.trackSearch(). */
    fun track(query: String, screenType: String, location: String = "header") {
        synchronized(tracks) {
            tracks.add(SearchTrack(
                searchQuery = query,
                searchType = screenType,
                searchTimestamp = System.currentTimeMillis(),
                searchLocation = location
            ))
        }
        CypienSDK.log("[SearchManager] Search tracked: '$query' type=$screenType")
    }

    /** Auto-track when a SEARCH screen is viewed. */
    fun autoTrack(screenName: String, params: Map<String, Any>?) {
        if (!screenName.lowercase().contains("search")) return

        val query = params?.get("q")?.toString()
            ?: params?.get("query")?.toString()
            ?: params?.get("search_query")?.toString()
            ?: ""

        track(query, "SEARCH")
    }

    fun getSearchTracks(): List<Map<String, Any>> {
        synchronized(tracks) {
            return tracks.map {
                mapOf(
                    "search_query" to it.searchQuery,
                    "search_type" to it.searchType,
                    "search_timestamp" to it.searchTimestamp,
                    "search_location" to it.searchLocation
                )
            }
        }
    }

    fun clearBefore(timestamp: Long) {
        synchronized(tracks) {
            tracks.removeAll { it.searchTimestamp <= timestamp }
        }
    }

    fun reset() {
        synchronized(tracks) { tracks.clear() }
    }
}
