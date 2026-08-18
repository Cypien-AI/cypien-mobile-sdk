import Foundation

/// Manages user interest data — mobile equivalent of `interestManager.ts` in web client script.
///
/// Responsibilities:
///   1. Fetch interest from backend: `GET {baseURL}/script/user/insterest-data/{userId}`
///   2. Cache interest in UserDefaults + memory for fast synchronous reads
///   3. Auto-refresh every 20 minutes (mirrors `USER_INTEREST_UPDATE_MINUTE`)
///   4. Compute sub-interests from workspace `interestHierarchy`
///   5. Support interest override (from A/B test or UTM, 30-day expiry)
///   6. Evaluate `interestDetectRules` for manual interest detection
///
/// Web equivalent: `src/managers/interestManager.ts`
internal final class InterestManager {

    // MARK: - Constants

    private static let refreshMinutes = 20.0        // USER_INTEREST_UPDATE_MINUTE
    private static let overrideExpirationDays = 30   // UTM_OVERRIDE_EXPIRATION_DAY

    // MARK: - Dependencies

    private let storage: StorageProvider
    private let workspaceBaseURL: URL
    private let workspaceId: String
    private let apiKey: String
    private let settingsProvider: () -> CypienWorkspaceSettings
    private var cacheKey: String { "cypien_interest_data_v2_\(workspaceId)" }

    // MARK: - State

    /// Current interest ID from backend (cached)
    private(set) var currentInterest: String?

    /// Sub-interests computed from interestHierarchy
    private(set) var subInterests: [String] = []

    /// Full interest data including metadata
    private(set) var interestData: InterestCacheData?

    /// Override interest (from A/B test or UTM deep link)
    private(set) var overrideInterest: String?
    private(set) var overrideExpiry: TimeInterval?

    /// Callbacks notified when interest changes
    private var callbacks: [(String?) -> Void] = []

    /// Prevents duplicate in-flight fetches (mirrors web's MemoryStorage "interest-data-call" flag)
    private var isFetching = false

    /// Continuations waiting for interest to be ready (resolved on first fetch or cache load)
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    /// Whether interest has been resolved at least once (cache or server)
    private(set) var isReady: Bool = false

    /// Async wait until interest is available (cache or first server fetch).
    /// Returns immediately if already resolved.
    func waitUntilReady() async {
        if isReady { return }
        await withCheckedContinuation { continuation in
            if isReady {
                continuation.resume()
            } else {
                readyWaiters.append(continuation)
            }
        }
    }

    private func markReady() {
        guard !isReady else { return }
        isReady = true
        for waiter in readyWaiters { waiter.resume() }
        readyWaiters.removeAll()
    }

    /// Last fetch timestamp for refresh logic
    private var lastFetchTime: TimeInterval = 0

    // MARK: - Cache Data Model

    struct InterestCacheData: Codable {
        let interest: String
        let subInterests: [String]
        let updatedAt: TimeInterval   // Unix timestamp (seconds)
        var lockedAt: TimeInterval?    // Override expiry timestamp
    }

    // MARK: - Init

    init(
        storage: StorageProvider,
        config: CypienConfig,
        settingsProvider: @escaping () -> CypienWorkspaceSettings
    ) {
        self.storage = storage
        self.workspaceId = config.workspaceId
        self.workspaceBaseURL = ContentManager.contentBaseURL(for: config)
        self.apiKey = config.apiKey
        self.settingsProvider = settingsProvider

        // Load cached data immediately (synchronous)
        loadFromCache()
    }

    // MARK: - Effective Interest (override > normal)

    /// Returns the active interest — override if valid, otherwise backend interest.
    /// This is what other managers should use (ContentManager, Emitter).
    var effectiveInterest: String? {
        if let override = overrideInterest,
           let expiry = overrideExpiry,
           Date().timeIntervalSince1970 < expiry {
            return override
        }
        return currentInterest
    }

    // MARK: - Public: Fetch Interest

    /// Fetch interest from backend. Called on SDK init and periodically.
    /// Mirrors web's `getInterestData()` logic:
    ///   - If no cache -> fetch from server
    ///   - If cache exists but >20 min old -> refresh from server
    ///   - If cache exists but override expired (lockedAt passed) -> refresh
    @discardableResult
    func fetchInterest() async -> String? {
        // Check if refresh is needed
        if let cached = interestData {
            let minutesSinceUpdate = (Date().timeIntervalSince1970 - cached.updatedAt) / 60
            let overrideExpired = cached.lockedAt.map { Date().timeIntervalSince1970 >= $0 } ?? false

            if minutesSinceUpdate <= Self.refreshMinutes && !overrideExpired {
                markReady()
                Cypien.shared.log("[InterestManager] Using cached interest: \(cached.interest) age=\(Int(minutesSinceUpdate))min")
                return cached.interest
            }
        }

        // Fetch from server
        guard let serverInterest = await fetchFromServer() else {
            markReady() // Unblock content fetch even on failure
            return currentInterest
        }

        // Update state
        let hierarchy = settingsProvider().interestHierarchy
        let subs = Self.computeSubInterests(interestId: serverInterest, hierarchy: hierarchy)

        let data = InterestCacheData(
            interest: serverInterest,
            subInterests: subs,
            updatedAt: Date().timeIntervalSince1970,
            lockedAt: nil
        )

        self.currentInterest = serverInterest
        self.subInterests = subs
        self.interestData = data
        saveToCache(data)
        markReady()

        // Notify listeners
        notifyCallbacks(serverInterest)

        Cypien.shared.log("[InterestManager] Interest updated: \(serverInterest) subInterests=\(subs.joined(separator: ","))")
        return serverInterest
    }

    // MARK: - Public: Interest Detect (Manual)

    /// Evaluate `interestDetectRules` from remote config.
    /// Developer calls: `Cypien.shared.interestDetect(source:userType:trigger:)`
    ///
    /// Matches `source + userType + trigger` against rules. If found, sets interest + caches.
    /// Returns the matched interest name, or nil if no match.
    ///
    /// Web equivalent: No direct equivalent — this is a mobile-only API.
    func detectInterest(source: String, userType: String, trigger: String) -> String? {
        let rules = settingsProvider().interestDetectRules

        guard let match = rules.first(where: {
            $0.source == source && $0.userType == userType && $0.trigger == trigger
        }) else {
            Cypien.shared.log("[InterestManager] interestDetect: no matching rule for source=\(source) userType=\(userType) trigger=\(trigger)")
            return nil
        }

        // Set the detected interest with 30-day override
        setOverride(
            interest: match.interestId,
            durationDays: Self.overrideExpirationDays
        )

        Cypien.shared.log("[InterestManager] interestDetect matched: \(match.interestName) (id=\(match.interestId))")
        return match.interestName
    }

    // MARK: - Public: Override (A/B test, UTM)

    /// Set an interest override. Used by:
    ///   - A/B test variant assignment (FAZ 3)
    ///   - UTM deep link override (FAZ 4)
    ///
    /// Web equivalent: `setInterestData(interest, endTime)` in interestManager.ts
    func setOverride(interest: String, durationDays: Int) {
        let expiry = Date().timeIntervalSince1970 + Double(durationDays * 24 * 3600)
        self.overrideInterest = interest
        self.overrideExpiry = expiry

        // Compute sub-interests for the override too
        let hierarchy = settingsProvider().interestHierarchy
        let subs = Self.computeSubInterests(interestId: interest, hierarchy: hierarchy)

        let data = InterestCacheData(
            interest: interest,
            subInterests: subs,
            updatedAt: Date().timeIntervalSince1970,
            lockedAt: expiry
        )
        self.interestData = data
        self.subInterests = subs
        saveToCache(data)

        notifyCallbacks(interest)
        Cypien.shared.log("[InterestManager] Override set: \(interest) expires in \(durationDays) days")
    }

    /// Clear override (e.g. when A/B test ends)
    func clearOverride() {
        overrideInterest = nil
        overrideExpiry = nil
        Cypien.shared.log("[InterestManager] Override cleared")
    }

    // MARK: - Public: Callbacks

    /// Register a callback for interest changes.
    /// Web equivalent: `registerInterestCallback("UPDATE", callback)`
    func onInterestUpdated(_ callback: @escaping (String?) -> Void) {
        callbacks.append(callback)
    }

    // MARK: - Sub-Interest Computation

    /// Compute child interests from the hierarchy tree.
    /// Web equivalent: `computeSubInterests()` in interestManager.ts
    ///
    /// Logic: Find parent node by id or secondId, then collect all children sorted by priority.
    static func computeSubInterests(interestId: String, hierarchy: CypienInterestHierarchy?) -> [String] {
        guard let interests = hierarchy?.interests, !interests.isEmpty else { return [] }

        // Find parent node (match by id or secondId — mirrors web logic)
        let parentNode = interests.first { node in
            if let secondId = node.secondId, String(secondId) == String(interestId) { return true }
            return String(node.id) == String(interestId)
        }

        guard let parent = parentNode else { return [] }

        // Collect children, sorted by priority
        return interests
            .filter { $0.parentId != nil && String($0.parentId!) == String(parent.id) }
            .sorted { $0.priority < $1.priority }
            .map { $0.secondId ?? $0.id }
    }

    func refreshSubInterests() {
        guard let interest = effectiveInterest else {
            subInterests = []
            return
        }

        let refreshed = Self.computeSubInterests(
            interestId: interest,
            hierarchy: settingsProvider().interestHierarchy
        )
        subInterests = refreshed

        guard let cached = interestData else { return }
        let overrideIsActive = overrideInterest != nil
            && overrideExpiry.map { Date().timeIntervalSince1970 < $0 } == true
        let updated = InterestCacheData(
            interest: interest,
            subInterests: refreshed,
            updatedAt: cached.updatedAt,
            lockedAt: overrideIsActive ? overrideExpiry : nil
        )
        interestData = updated
        saveToCache(updated)
    }

    // MARK: - Private: Network

    /// Fetch interest from backend server.
    /// Endpoint: `GET {baseURL}/script/user/insterest-data/{userId}`
    /// Response: `{ "audience": "interest_id" }`
    ///
    /// Note: URL path has "insterest" typo — matches web endpoint exactly.
    private func fetchFromServer() async -> String? {
        guard !isFetching else { return nil }
        isFetching = true
        defer { isFetching = false }

        let userId = storage.getOrCreateUserId()

        // Use workspaceBaseURL (gateway) which resolves space from workspaceId
        var comps = URLComponents(url: workspaceBaseURL, resolvingAgainstBaseURL: false)
        comps?.path = "/script/mobile/interest/\(userId)"
        comps?.queryItems = [URLQueryItem(name: "workspaceId", value: workspaceId)]

        guard let url = comps?.url else { return nil }
        Cypien.shared.log("[InterestManager] → GET \(url.absoluteString)")

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !apiKey.isEmpty {
            req.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
            if statusCode == 401 {
                Cypien.shared.log("[InterestManager] 🔑 HTTP 401 — invalid API key, skipping")
                return nil
            }
            guard statusCode == 200 else { return nil }

            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let audience = json?["audience"] as? String
            return audience
        } catch {
            Cypien.shared.log("[InterestManager] Fetch error: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - Private: Cache (UserDefaults)

    private func loadFromCache() {
        guard let data = storage.defaults.getData(key: cacheKey) else { return }
        guard let cached = try? JSONDecoder().decode(InterestCacheData.self, from: data) else { return }

        self.interestData = cached
        self.currentInterest = cached.interest
        self.subInterests = cached.subInterests

        // Restore override if lockedAt is still in the future
        if let lockedAt = cached.lockedAt, Date().timeIntervalSince1970 < lockedAt {
            self.overrideInterest = cached.interest
            self.overrideExpiry = lockedAt
        }

        markReady()
    }

    private func saveToCache(_ data: InterestCacheData) {
        guard let encoded = try? JSONEncoder().encode(data) else { return }
        storage.defaults.setData(key: cacheKey, value: encoded)
    }

    // MARK: - Private: Notify

    private func notifyCallbacks(_ interest: String?) {
        callbacks.forEach { $0(interest) }
    }

    // MARK: - Reset (for GDPR deleteUserData)

    func reset() {
        currentInterest = nil
        subInterests = []
        interestData = nil
        overrideInterest = nil
        overrideExpiry = nil
        isFetching = false
        storage.defaults.remove(key: cacheKey)
    }

}
