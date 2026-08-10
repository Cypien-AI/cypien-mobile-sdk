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

    private var storedSession: CypienUserSession?
    private let lock = NSLock()
    var onNewSession: (() -> Void)?

    var currentSession: CypienUserSession? {
        lock.lock(); defer { lock.unlock() }
        return storedSession
    }

    private let storage: StorageProvider

    private var backgroundedAt: Date?

    /// Seconds elapsed since session start. Used by TriggerManager and DynamicContentManager.
    var sessionDurationSeconds: TimeInterval {
        guard let session = currentSession else { return 0 }
        return (Date().timeIntervalSince1970 * 1000 - session.sessionStart) / 1000
    }

    // MARK: - Init

    init(storage: StorageProvider) {
        self.storage = storage
    }

    // MARK: - Start / Restore

    func startSession() {
        var created: CypienUserSession?
        var resumedId: String?
        lock.lock()
        if let saved = storage.loadSession(), !isSessionExpired(saved) {
            var session = saved
            session.isNewSession = false
            storedSession = session
            storage.saveSession(session)
            resumedId = session.sessionId
        } else {
            created = createNewSessionLocked(source: detectSessionSource())
        }
        lock.unlock()

        if let created { finishNewSession(created) }
        if let resumedId { log("Session resumed: \(resumedId)") }
    }

    // MARK: - Session Creation

    private func createNewSessionLocked(source: CypienSessionSource) -> CypienUserSession {
        GA4Bridge.shared.onNewSession()

        let now = Date().timeIntervalSince1970 * 1000
        let sessionNumber = storage.incrementAndGetSessionNumber()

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

        storedSession = session
        storage.saveSession(session)
        onNewSession?()
        return session
    }

    private func finishNewSession(_ session: CypienUserSession) {
        guard currentSession?.sessionId == session.sessionId else { return }
        log("New session started: \(session.sessionId) source=\(session.sessionSource.rawValue) #\(session.sessionNumber)")
        fireSessionEvents(session: session, isNewUser: session.sessionNumber == 1)
    }

    // MARK: - Force new session (e.g. after login)

    func forceNewSession() {
        lock.lock()
        if var session = storedSession {
            session.sessionEnd = Date().timeIntervalSince1970 * 1000
            storage.saveSession(session)
        }
        let created = createNewSessionLocked(source: detectSessionSource())
        lock.unlock()
        finishNewSession(created)
    }

    // MARK: - Activity / Engagement Updates

    /// Call on every user interaction to keep session alive and track engagement.
    /// Mirror of `updateEngagementTime()` in sessionManager.ts
    func updateEngagementTime() {
        lock.lock()
        let result = updateEngagementLocked()
        lock.unlock()
        if let reason = result.reason { log(reason) }
        if let created = result.created { finishNewSession(created) }
    }

    /// Call when an event is sent to the server (GA4 event tracking).
    func updateGA4EventTracking() {
        lock.lock(); defer { lock.unlock() }
        guard var session = storedSession else { return }
        let now = Date().timeIntervalSince1970 * 1000
        session.lastGA4EventTime = now
        session.ga4EventCount += 1
        storedSession = session
        storage.saveSession(session)
    }

    // MARK: - App Lifecycle (mirror visibility tracking in sessionManager.ts)

    func applicationDidBecomeActive() {
        lock.lock()
        guard let bg = backgroundedAt else {
            lock.unlock()
            return
        }
        backgroundedAt = nil

        let elapsed = Date().timeIntervalSince(bg) * 1000
        let result: (created: CypienUserSession?, reason: String?)
        if elapsed >= sessionTimeoutMs {
            result = (
                createNewSessionLocked(source: detectSessionSource()),
                "Returned from background after \(Int(elapsed / 1000))s — new session"
            )
        } else {
            let update = updateEngagementLocked()
            result = (
                update.created,
                update.reason ?? "Returned from background after \(Int(elapsed / 1000))s — session resumed"
            )
        }
        lock.unlock()
        if let reason = result.reason { log(reason) }
        if let created = result.created { finishNewSession(created) }
    }

    func applicationDidEnterBackground() {
        lock.lock(); defer { lock.unlock() }
        backgroundedAt = Date()
        if var session = storedSession {
            session.lastActivityTime = Date().timeIntervalSince1970 * 1000
            storedSession = session
            storage.saveSession(session)
        }
    }

    // MARK: - Private helpers

    private func isSessionExpired(_ session: CypienUserSession) -> Bool {
        let now = Date().timeIntervalSince1970 * 1000
        return (now - session.lastActivityTime) >= sessionTimeoutMs
    }

    private func updateEngagementLocked() -> (created: CypienUserSession?, reason: String?) {
        guard var session = storedSession else { return (nil, nil) }
        let now = Date().timeIntervalSince1970 * 1000

        if session.sessionStartDate != todayDateString() {
            return (createNewSessionLocked(source: .direct), "Midnight rollover — starting new session")
        }
        if isSessionExpired(session) {
            return (createNewSessionLocked(source: detectSessionSource()), "Session timeout — starting new session")
        }

        let elapsed = now - session.lastEngagementEventTime
        if elapsed > 0 && elapsed < sessionTimeoutMs {
            session.engagementTimeMs += elapsed
        }
        session.lastEngagementEventTime = now
        session.engagementEventCount += 1
        session.lastActivityTime = now
        storedSession = session
        storage.saveSession(session)
        return (nil, nil)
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
    private func fireSessionEvents(session: CypienUserSession, isNewUser: Bool) {
        NotificationCenter.default.post(
            name: .cypienSessionStarted,
            object: nil,
            userInfo: ["isNewUser": isNewUser, "session": session]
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
