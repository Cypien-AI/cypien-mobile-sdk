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
        // Objective-C uncaught exception handler
        NSSetUncaughtExceptionHandler { exception in
            guard ErrorTracker.shared.isTracking else { return }
            ErrorTracker.shared.saveCrash(
                name: exception.name.rawValue,
                reason: exception.reason ?? "unknown",
                stack: exception.callStackSymbols.prefix(10).joined(separator: "\n")
            )
        }

        // Signal handlers for Swift crashes
        for sig in [SIGABRT, SIGSEGV, SIGFPE, SIGBUS, SIGILL] {
            signal(sig) { _ in
                guard ErrorTracker.shared.isTracking else { return }
                ErrorTracker.shared.saveCrash(
                    name: "SIGNAL",
                    reason: "Fatal signal received",
                    stack: ""
                )
            }
        }
    }

    // MARK: - Save crash synchronously (called from signal/exception context)

    private func saveCrash(name: String, reason: String, stack: String) {
        let entry: [String: Any] = [
            "error_name":    name,
            "error_message": reason,
            "stack_trace":   stack,
            "timestamp":     Date().timeIntervalSince1970 * 1000
        ]
        // UserDefaults.synchronize is synchronous — safe in crash context
        UserDefaults.standard.set(entry, forKey: pendingErrorKey)
        UserDefaults.standard.synchronize()
    }

    // MARK: - Check pending crash on launch

    private func checkPendingCrash() {
        guard let entry = UserDefaults.standard.dictionary(forKey: pendingErrorKey) else { return }
        UserDefaults.standard.removeObject(forKey: pendingErrorKey)

        // Fire app_error event through ConversionManager on next runloop tick
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            Cypien.shared.track(event: "app_error", parameters: entry)
            Cypien.shared.log("[ErrorTracker] Replayed crash: \(entry["error_name"] ?? "")")
        }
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
