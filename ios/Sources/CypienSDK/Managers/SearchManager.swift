import Foundation

/// Tracks search events on the app.
/// Mobile equivalent of `searchManager.ts` in web client script.
///
/// Web creates a SearchTrack on page load when page_type is SEARCH and searchDetail has a query.
/// Mobile: developer calls `trackSearch(query:params:)` which internally calls this manager.
internal final class SearchManager {

    // MARK: - Types

    struct SearchTrack: Codable {
        let searchQuery: String     // "q" parameter or direct query
        let searchType: String      // screen type: SEARCH, PRODUCT, COLLECTION etc.
        let searchTimestamp: TimeInterval
        let searchLocation: String  // "header", "inline", "voice" etc.
    }

    // MARK: - State

    private var tracks: [SearchTrack] = []
    private let lock = NSLock()

    // MARK: - Track

    /// Create a search track entry.
    /// Web equivalent: `createSearchTrackData()` — called on page load if page is SEARCH type.
    func track(query: String, screenType: String, location: String = "header") {
        let entry = SearchTrack(
            searchQuery: query,
            searchType: screenType,
            searchTimestamp: Date().timeIntervalSince1970 * 1000,
            searchLocation: location
        )
        lock.lock()
        tracks.append(entry)
        lock.unlock()

        CypienSDK.shared.log("[SearchManager] Search tracked: '\(query)' type=\(screenType)")
    }

    /// Auto-track search when a SEARCH screen is viewed.
    /// Called by ScreenManager when screen type resolves to SEARCH.
    func autoTrack(forScreen screenName: String, params: [String: Any]?) {
        guard screenName.lowercased().contains("search") else { return }

        // Extract query from params (developer may pass "q" or "query")
        let query = params?["q"] as? String
            ?? params?["query"] as? String
            ?? params?["search_query"] as? String
            ?? ""

        track(query: query, screenType: "SEARCH")
    }

    // MARK: - Read

    func getSearchTracks() -> [[String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return tracks.map {
            [
                "search_query": $0.searchQuery,
                "search_type": $0.searchType,
                "search_timestamp": $0.searchTimestamp,
                "search_location": $0.searchLocation
            ]
        }
    }

    // MARK: - Clear

    /// Clear tracks up to a timestamp (mirrors web's clearSearchData).
    func clearBefore(timestamp: TimeInterval) {
        lock.lock()
        tracks.removeAll { $0.searchTimestamp <= timestamp }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        tracks.removeAll()
        lock.unlock()
    }
}
