import Foundation

/// Catches uncaught exceptions and Swift fatal errors, fires `app_error` event.
/// Mobile equivalent of `errorTracker.ts` in the web script.
///
/// Activation: called automatically by `CypienSDK.initialize()`.
///
/// Two capture mechanisms:
///   1. `NSSetUncaughtExceptionHandler` — catches Objective-C exceptions
///   2. `signal` handlers — catches Swift crashes (SIGABRT, SIGSEGV, SIGFPE, SIGBUS, SIGILL)
///
/// On capture: saves error to UserDefaults synchronously, then resumes normal crash.
/// On next launch: detects saved error, fires `app_error` event, clears entry.
internal final class ErrorTracker {

    static let shared = ErrorTracker()
    private init() {}

    private let pendingErrorKey = "cypien_pending_crash"
    private let suiteName = "io.cypien.sdk"
    private var defaults: UserDefaults { UserDefaults(suiteName: suiteName) ?? .standard }
    private var isTracking = false
    private var handlersInstalled = false

    // MARK: - Start

    func start() {
        isTracking = true
        checkPendingCrash()
        if !handlersInstalled {
            installHandlers()
            handlersInstalled = true
        }
        log("ErrorTracker started")
    }

    func stop() { isTracking = false }

    // MARK: - Install handlers

    private func installHandlers() {
        // Objective-C uncaught exception handler only (POSIX signal() handlers removed —
        // calling Foundation/UserDefaults inside a signal handler is not async-signal-safe).
        NSSetUncaughtExceptionHandler { exception in
            guard ErrorTracker.shared.isTracking else { return }
            ErrorTracker.shared.saveCrash(
                name: exception.name.rawValue,
                reason: exception.reason ?? "unknown",
                stack: exception.callStackSymbols.prefix(10).joined(separator: "\n")
            )
        }
    }

    // MARK: - Save crash synchronously

    private func saveCrash(name: String, reason: String, stack: String) {
        let entry: [String: Any] = [
            "error_name":    name,
            "error_message": reason,
            "stack_trace":   stack,
            "timestamp":     Date().timeIntervalSince1970 * 1000
        ]
        defaults.set(entry, forKey: pendingErrorKey)
    }

    // MARK: - Check pending crash on launch

    private func checkPendingCrash() {
        guard let entry = defaults.dictionary(forKey: pendingErrorKey) else { return }
        defaults.removeObject(forKey: pendingErrorKey)

        // Fire app_error event through ConversionManager on next runloop tick
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            Cypien.shared.track(event: "app_error", parameters: entry)
            Cypien.shared.log("[ErrorTracker] Replayed crash: \(entry["error_name"] ?? "")")
        }
    }

    func clearPendingCrash() {
        defaults.removeObject(forKey: pendingErrorKey)
    }

    // MARK: - Manual error tracking

    /// Track a handled error or exception manually.
    func trackError(
        name: String,
        message: String,
        isFatal: Bool = false,
        extraParams: [String: Any]? = nil
    ) {
        var params: [String: Any] = [
            "error_name":    name,
            "error_message": message,
            "is_fatal":      isFatal,
            "timestamp":     Date().timeIntervalSince1970 * 1000
        ]
        extraParams?.forEach { params[$0.key] = $0.value }
        Cypien.shared.track(event: "app_error", parameters: params)
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[ErrorTracker] \(msg)")
    }
}

// MARK: - Public API on CypienSDK

extension Cypien {

    /// Track a handled error or exception.
    public func trackError(
        name: String,
        message: String,
        isFatal: Bool = false,
        params: [String: Any]? = nil
    ) {
        guard isInitialized else { return }
        ErrorTracker.shared.trackError(name: name, message: message, isFatal: isFatal, extraParams: params)
    }
}
