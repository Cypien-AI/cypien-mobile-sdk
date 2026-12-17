import Foundation

public enum CypienDiagnosticSeverity: String, Codable, CaseIterable {
    case info
    case warn
    case error

    public init(wireValue: String) {
        switch wireValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "info": self = .info
        case "warn", "warning": self = .warn
        default: self = .error
        }
    }
}

public struct CypienDiagnosticReport: Equatable {
    public let module: String
    public let severity: CypienDiagnosticSeverity
    public let errorCode: String
    public let message: String
    public let sdkVersion: String
    public let appVersion: String
    public let osVersion: String
    public let deviceId: String
    public let screenName: String?

    public func toPayload() -> [String: Any] {
        var payload: [String: Any] = [
            "module": module,
            "severity": severity.rawValue,
            "errorCode": errorCode,
            "message": message,
            "sdkVersion": sdkVersion,
            "appVersion": appVersion,
            "osVersion": osVersion,
            "deviceId": deviceId,
        ]
        if let screenName, !screenName.isEmpty {
            payload["screenName"] = screenName
        }
        return payload
    }
}

/// Crash-proof, PII-free, rate-limited (max 10 reports / minute per device) remote diagnostics reporter.
/// Fire-and-forget `POST /sdk/v1/diagnostics` for internal SDK errors, timeouts, and WebView failures.
public final class CypienDiagnostics {

    public static let endpointPath = "/sdk/v1/diagnostics"
    public static let maxReportsPerMinute = 10
    public static let windowSeconds: TimeInterval = 60.0
    public static let maxMessageLength = 500

    private let baseURL: URL
    private let apiKey: String
    private let sdkVersion: String
    private let appVersion: String
    private let osVersion: String
    private let deviceIdProvider: () -> String
    private let screenNameProvider: () -> String?
    private let enabledProvider: () -> Bool
    private let now: () -> TimeInterval
    private let sender: ((URLRequest) -> Void)?

    private let lock = NSLock()
    private var recentTimestamps: [TimeInterval] = []

    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 5
        return URLSession(configuration: cfg)
    }()

    public init(
        baseURL: URL,
        apiKey: String = "",
        sdkVersion: String = CypienWebViewBridge.sdkVersion,
        appVersion: String = "unknown",
        osVersion: String = "unknown",
        deviceIdProvider: @escaping () -> String = { "" },
        screenNameProvider: @escaping () -> String? = { nil },
        enabledProvider: @escaping () -> Bool = { true },
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 },
        sender: ((URLRequest) -> Void)? = nil
    ) {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = ""
        comps?.query = nil
        comps?.fragment = nil
        self.baseURL = comps?.url ?? baseURL
        self.apiKey = apiKey
        self.sdkVersion = sdkVersion
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.deviceIdProvider = deviceIdProvider
        self.screenNameProvider = screenNameProvider
        self.enabledProvider = enabledProvider
        self.now = now
        self.sender = sender
    }

    /// Attempts to send a throttled, PII-free diagnostic report.
    /// Returns `true` if accepted within the rate limit and dispatched; `false` if throttled or disabled.
    @discardableResult
    public func report(
        module: String,
        severity: CypienDiagnosticSeverity = .error,
        errorCode: String,
        message: String,
        screenName: String? = nil
    ) -> Bool {
        guard enabledProvider() else { return false }
        guard tryAcquireRateLimitSlot() else { return false }

        let sanitizedModule = sanitize(module, maxLength: 64)
        let sanitizedCode = sanitize(errorCode, maxLength: 64)
        let sanitizedMessage = sanitize(message, maxLength: Self.maxMessageLength)
        let resolvedScreen = (screenName ?? screenNameProvider()).map { sanitize($0, maxLength: 128) }

        let report = CypienDiagnosticReport(
            module: sanitizedModule.isEmpty ? "sdk" : sanitizedModule,
            severity: severity,
            errorCode: sanitizedCode.isEmpty ? "UNKNOWN" : sanitizedCode,
            message: sanitizedMessage,
            sdkVersion: sdkVersion,
            appVersion: appVersion,
            osVersion: osVersion,
            deviceId: deviceIdProvider(),
            screenName: resolvedScreen?.isEmpty == true ? nil : resolvedScreen
        )

        guard let request = buildRequest(for: report) else { return false }

        if let sender {
            sender(request)
            return true
        }

        // Fire-and-forget; never throws or blocks caller
        let task = session.dataTask(with: request) { _, _, _ in }
        task.resume()
        return true
    }

    internal func buildRequest(for report: CypienDiagnosticReport) -> URLRequest? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.path = Self.endpointPath
        guard let url = comps?.url else { return nil }
        guard let data = try? JSONSerialization.data(withJSONObject: report.toPayload()) else { return nil }

        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("mobile_sdk", forHTTPHeaderField: "X-Cypien-Client")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Cypien-Api-Key")
        }
        if let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty {
            request.setValue(bundleId, forHTTPHeaderField: "X-Cypien-App-Id")
        }
        request.httpBody = data
        return request
    }

    private func tryAcquireRateLimitSlot() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let current = now()
        let cutoff = current - Self.windowSeconds
        recentTimestamps.removeAll { $0 <= cutoff }
        guard recentTimestamps.count < Self.maxReportsPerMinute else {
            return false
        }
        recentTimestamps.append(current)
        return true
    }

    private func sanitize(_ value: String, maxLength: Int) -> String {
        let trimmed = value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLength {
            return trimmed
        }
        return String(trimmed.prefix(maxLength))
    }
}
