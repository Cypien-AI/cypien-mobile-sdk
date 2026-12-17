import Foundation

// MARK: - Remote Module Identifiers

/// Remotely toggleable SDK feature modules controlled by `GET /sdk/v1/config`.
public enum CypienRemoteModule: String, CaseIterable, Codable {
    case tracking
    case experiments
    case recommendations
    case inAppGenUi
    case studioPairing

    /// Accepts camelCase or snake_case module names from JS/Dart bridges.
    public init?(wireName: String) {
        switch wireName.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "tracking":
            self = .tracking
        case "experiments":
            self = .experiments
        case "recommendations":
            self = .recommendations
        case "inAppGenUi", "in_app_gen_ui":
            self = .inAppGenUi
        case "studioPairing", "studio_pairing":
            self = .studioPairing
        default:
            return nil
        }
    }
}

// MARK: - Per-Module Toggles

public struct CypienRemoteModulesConfig: Equatable, Codable {
    public let tracking: Bool
    public let experiments: Bool
    public let recommendations: Bool
    public let inAppGenUi: Bool
    public let studioPairing: Bool

    public init(
        tracking: Bool = true,
        experiments: Bool = true,
        recommendations: Bool = true,
        inAppGenUi: Bool = true,
        studioPairing: Bool = true
    ) {
        self.tracking = tracking
        self.experiments = experiments
        self.recommendations = recommendations
        self.inAppGenUi = inAppGenUi
        self.studioPairing = studioPairing
    }

    public func isEnabled(_ module: CypienRemoteModule) -> Bool {
        switch module {
        case .tracking: return tracking
        case .experiments: return experiments
        case .recommendations: return recommendations
        case .inAppGenUi: return inAppGenUi
        case .studioPairing: return studioPairing
        }
    }

    public func toDictionary() -> [String: Bool] {
        [
            "tracking": tracking,
            "experiments": experiments,
            "recommendations": recommendations,
            "inAppGenUi": inAppGenUi,
            "studioPairing": studioPairing,
        ]
    }
}

// MARK: - Remote Config

/// Remote kill-switch, per-module toggles, version blocking, dynamic batching/sampling,
/// remote debug mode, and OTA WebView bridge override delivered by `GET /sdk/v1/config`.
public struct CypienRemoteConfig: Equatable, Codable {
    public let sdkEnabled: Bool
    public let effectiveEnabled: Bool
    public let modules: CypienRemoteModulesConfig
    public let disabledSdkVersions: [String]
    public let disabledAppVersions: [String]
    public let flushIntervalSec: Double
    public let maxBatchSize: Int
    public let sampleRate: Double
    public let inAppCooldownSec: Double
    public let debugDeviceIds: [String]
    public let webViewBridgeOverrideJs: String?

    public init(
        sdkEnabled: Bool = true,
        effectiveEnabled: Bool = true,
        modules: CypienRemoteModulesConfig = CypienRemoteModulesConfig(),
        disabledSdkVersions: [String] = [],
        disabledAppVersions: [String] = [],
        flushIntervalSec: Double = 15.0,
        maxBatchSize: Int = 50,
        sampleRate: Double = 1.0,
        inAppCooldownSec: Double = 0.0,
        debugDeviceIds: [String] = [],
        webViewBridgeOverrideJs: String? = nil
    ) {
        self.sdkEnabled = sdkEnabled
        self.effectiveEnabled = effectiveEnabled
        self.modules = modules
        self.disabledSdkVersions = disabledSdkVersions
        self.disabledAppVersions = disabledAppVersions
        self.flushIntervalSec = flushIntervalSec > 0 ? flushIntervalSec : 15.0
        self.maxBatchSize = maxBatchSize > 0 ? maxBatchSize : 50
        self.sampleRate = min(max(sampleRate, 0.0), 1.0)
        self.inAppCooldownSec = max(inAppCooldownSec, 0.0)
        self.debugDeviceIds = debugDeviceIds
        let trimmedOverride = webViewBridgeOverrideJs?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.webViewBridgeOverrideJs = (trimmedOverride?.isEmpty == false) ? trimmedOverride : nil
    }

    /// Global kill-switch and version-blocking check.
    public func isSdkEnabled(sdkVersion: String, appVersion: String) -> Bool {
        guard sdkEnabled, effectiveEnabled else { return false }
        if !sdkVersion.isEmpty && disabledSdkVersions.contains(sdkVersion) {
            return false
        }
        if !appVersion.isEmpty && disabledAppVersions.contains(appVersion) {
            return false
        }
        return true
    }

    /// Per-module gate — requires the global SDK kill-switch and version checks to pass as well.
    public func isModuleEnabled(
        _ module: CypienRemoteModule,
        sdkVersion: String,
        appVersion: String
    ) -> Bool {
        guard isSdkEnabled(sdkVersion: sdkVersion, appVersion: appVersion) else {
            return false
        }
        return modules.isEnabled(module)
    }

    /// Returns `true` when `deviceId` is whitelisted for remote verbose debug logging.
    public func isRemoteDebugEnabled(deviceId: String?) -> Bool {
        guard let id = deviceId, !id.isEmpty else { return false }
        return debugDeviceIds.contains(id)
    }

    /// Deterministic sampling decision by visitor/session ID using MurmurHash3.
    public func shouldSample(identifier: String) -> Bool {
        if sampleRate >= 1.0 { return true }
        if sampleRate <= 0.0 { return false }
        guard !identifier.isEmpty else { return false }
        let hash = MurmurHash3.hash32UTF8("cypien_sample:\(identifier)")
        let normalized = Double(hash % 10_000) / 10_000.0
        return normalized < sampleRate
    }

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "sdkEnabled": sdkEnabled,
            "effectiveEnabled": effectiveEnabled,
            "modules": modules.toDictionary(),
            "disabledSdkVersions": disabledSdkVersions,
            "disabledAppVersions": disabledAppVersions,
            "flushIntervalSec": flushIntervalSec,
            "maxBatchSize": maxBatchSize,
            "sampleRate": sampleRate,
            "inAppCooldownSec": inAppCooldownSec,
            "debugDeviceIds": debugDeviceIds,
        ]
        if let overrideJs = webViewBridgeOverrideJs {
            dict["webViewBridgeOverrideJs"] = overrideJs
        }
        return dict
    }
}
