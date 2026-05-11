import Foundation
import UIKit

/// Manages session lifecycle — creation, timeout, midnight rollover,
/// engagement time tracking and foreground/background transitions.
///
/// Direct mirror of `sessionManager.ts` logic adapted for iOS app lifecycle.
internal final class SessionManager {

    // MARK: - Constants (mirror sessionManager.ts)

    /// Session timeout: 30 minutes of inactivity
    private let sessionTimeoutMs: Double = 30 * 60 * 1000

    // MARK: - State

    private(set) var currentSession: CypienUserSession?

    private let storage: StorageProvider
    private let config: CypienConfig

    private var backgroundedAt: Date?

    /// Seconds elapsed since session start. Used by TriggerManager and DynamicContentManager.
    var sessionDurationSeconds: TimeInterval {
        guard let session = currentSession else { return 0 }
        return (Date().timeIntervalSince1970 * 1000 - session.sessionStart) / 1000
    }

    // MARK: - Init

    init(storage: StorageProvider, config: CypienConfig) {
        self.storage = storage
        self.config = config
    }

    // MARK: - Start / Restore

    func startSession() {
        if let saved = storage.loadSession(), !isSessionExpired(saved) {
            // Resume existing valid session
            var session = saved
            session.isNewSession = false
            currentSession = session
            log("Session resumed: \(session.sessionId)")
        } else {
            createNewSession(source: detectSessionSource())
        }
    }

    // MARK: - Session Creation

    private func createNewSession(source: CypienSessionSource) {
        // Reset GA4Bridge session state for new session
        GA4Bridge.shared.onNewSession()
        // Reset per-session counters (engagement, event_count, landing) for /collect emitter
        CollectEmitter.shared.onNewSession()

        let now = Date().timeIntervalSince1970 * 1000
        let sessionNumber = storage.incrementAndGetSessionNumber()
        let userId = storage.getOrCreateUserId()

        let session = CypienUserSession(
            sessionId: UUID().uuidString,
            sessionStart: now,
            sessionEnd: nil,
            isNewSession: true,
            sessionSource: source,
            timeZone: TimeZone.current.identifier,
            lastActivityTime: now,
            engagementTimeMs: 0,
            lastEngagementEventTime: now,
            engagementEventCount: 0,
            lastGA4EventTime: now,
            ga4EventCount: 0,
            sessionNumber: sessionNumber,
            sessionStartDate: todayDateString()
        )

        currentSession = session
        storage.saveSession(session)
        log("New session started: \(session.sessionId) source=\(source.rawValue) #\(sessionNumber)")

        // Fire session_start event (GA4 standard)
        fireSessionEvents(isNewUser: sessionNumber == 1)
    }

    // MARK: - Force new session (e.g. after login)

    func forceNewSession() {
        currentSession?.sessionEnd = Date().timeIntervalSince1970 * 1000
        if let session = currentSession {
            storage.saveSession(session)
        }
        createNewSession(source: detectSessionSource())
    }

    // MARK: - Activity / Engagement Updates

    /// Call on every user interaction to keep session alive and track engagement.
    /// Mirror of `updateEngagementTime()` in sessionManager.ts
    func updateEngagementTime() {
        guard var session = currentSession else { return }

        let now = Date().timeIntervalSince1970 * 1000

        // Midnight rollover check
        if session.sessionStartDate != todayDateString() {
            log("Midnight rollover — starting new session")
            createNewSession(source: .direct)
            return
        }

        // Session timeout check
        if isSessionExpired(session) {
            log("Session timeout — starting new session")
            createNewSession(source: detectSessionSource())
            return
        }

        // Update engagement time
        let elapsed = now - session.lastEngagementEventTime
        if elapsed > 0 && elapsed < sessionTimeoutMs {
            session.engagementTimeMs += elapsed
        }
        session.lastEngagementEventTime = now
        session.engagementEventCount += 1
        session.lastActivityTime = now

        currentSession = session
        storage.saveSession(session)
    }

    /// Call when an event is sent to the server (GA4 event tracking).
    func updateGA4EventTracking() {
        guard var session = currentSession else { return }
        let now = Date().timeIntervalSince1970 * 1000
        session.lastGA4EventTime = now
        session.ga4EventCount += 1
        currentSession = session
        storage.saveSession(session)
    }

    // MARK: - App Lifecycle (mirror visibility tracking in sessionManager.ts)

    func applicationDidBecomeActive() {
        guard let bg = backgroundedAt else {
            // Cold start already handled in startSession()
            return
        }
        backgroundedAt = nil

        let elapsed = Date().timeIntervalSince(bg) * 1000
        if elapsed >= sessionTimeoutMs {
            log("Returned from background after \(Int(elapsed / 1000))s — new session")
            createNewSession(source: detectSessionSource())
        } else {
            log("Returned from background after \(Int(elapsed / 1000))s — session resumed")
            updateEngagementTime()
        }
    }

    func applicationDidEnterBackground() {
        backgroundedAt = Date()
        // Save current timestamp as the end marker for engagement time calculation
        if var session = currentSession {
            session.lastActivityTime = Date().timeIntervalSince1970 * 1000
            currentSession = session
            storage.saveSession(session)
        }
    }

    // MARK: - Private helpers

    private func isSessionExpired(_ session: CypienUserSession) -> Bool {
        let now = Date().timeIntervalSince1970 * 1000
        return (now - session.lastActivityTime) >= sessionTimeoutMs
    }

    private func todayDateString() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = .current
        return df.string(from: Date())
    }

    /// Determine session source from launch options / deep link context.
    /// Mobile equivalent of UTM/referrer detection in sessionManager.ts.
    private func detectSessionSource() -> CypienSessionSource {
        // Check memory for source hint set externally (e.g. from push notification handler)
        if let hint: String = storage.memory.get(key: "cypien_session_source_hint") {
            storage.memory.remove(key: "cypien_session_source_hint")
            return CypienSessionSource(rawValue: hint) ?? .direct
        }
        return .direct
    }

    /// Fire session_start and optionally first_visit events via NotificationCenter
    /// (ConversionManager listens for these to emit them through the 3-tier system)
    private func fireSessionEvents(isNewUser: Bool) {
        NotificationCenter.default.post(
            name: .cypienSessionStarted,
            object: nil,
            userInfo: ["isNewUser": isNewUser, "session": currentSession as Any]
        )
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[SessionManager] \(msg)")
    }
}

// MARK: - Notification names

extension Notification.Name {
    static let cypienSessionStarted = Notification.Name("io.cypien.sdk.sessionStarted")
}

// MARK: - Public hint API (for push / deep link source tracking)

extension Cypien {

    /// Hint to the session manager what source the next session was opened from.
    /// Call this before the session starts — typically in push/deep link handlers.
    ///
    /// - Parameter source: One of `.push`, `.deepLink`, `.paid`, `.organic`, etc.
    public func setNextSessionSource(_ source: CypienSessionSource) {
        storage?.memory.set(key: "cypien_session_source_hint", value: source.rawValue)
    }
}
