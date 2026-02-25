import Foundation
import UIKit
import Network

/// Collects static and dynamic device information.
/// Mobile equivalent of `DeviceTrack` population in the web script
/// (browser/OS/screen info gathered at page load and sent with every payload).
///
/// In the web script this is inlined into the dataBuilder payload.
/// In the iOS SDK it is collected once at initialize and attached to the
/// emit payload via `DeviceTracker.shared.deviceTrack`.
///
/// Dynamic fields (networkType, isLowPowerMode) are refreshed on each read.
internal final class DeviceTracker {

    static let shared = DeviceTracker()
    private init() {
        startNetworkMonitor()
    }

    // MARK: - Network monitoring

    private let monitor = NWPathMonitor()
    private var currentNetworkType: CypienNetworkType = .unknown
    private let monitorQueue = DispatchQueue(label: "io.cypien.sdk.network")

    private func startNetworkMonitor() {
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .unsatisfied {
                self?.currentNetworkType = .none
            } else if path.usesInterfaceType(.wifi) {
                self?.currentNetworkType = .wifi
            } else if path.usesInterfaceType(.cellular) {
                self?.currentNetworkType = .cellular
            } else {
                self?.currentNetworkType = .unknown
            }
        }
        monitor.start(queue: monitorQueue)
    }

    // MARK: - Device info snapshot

    /// Returns a `CypienDeviceTrack` with current device state.
    /// Called once at SDK init and refreshed at each emit to capture network changes.
    var deviceTrack: CypienDeviceTrack {
        let device = UIDevice.current
        let screen = UIScreen.main
        let locale = Locale.current
        let bundle = Bundle.main

        let appVersion = bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let buildNumber = bundle.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"

        return CypienDeviceTrack(
            deviceType: resolveDeviceType(),
            model: resolveModelIdentifier(),
            osVersion: device.systemVersion,
            appVersion: appVersion,
            buildNumber: buildNumber,
            screenWidth: Int(screen.bounds.width * screen.scale),
            screenHeight: Int(screen.bounds.height * screen.scale),
            screenScale: Double(screen.scale),
            language: Locale.preferredLanguages.first ?? locale.languageCode ?? "unknown",
            locale: locale.identifier,
            timeZone: TimeZone.current.identifier,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            networkType: currentNetworkType
        )
    }

    // MARK: - Device type resolution
    // Mirror of `device_type: "DESKTOP" | "MOBILE" | "TABLET"` in DeviceTrack

    private func resolveDeviceType() -> CypienDeviceType {
        switch UIDevice.current.userInterfaceIdiom {
        case .phone:   return .phone
        case .pad:     return .tablet
        case .tv:      return .tv
        default:       return .phone
        }
    }

    // MARK: - Hardware model identifier (e.g. "iPhone15,3")

    private func resolveModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { identifier, element in
            guard let value = element.value as? Int8, value != 0 else { return identifier }
            return identifier + String(UnicodeScalar(UInt8(value)))
        }
        return identifier
    }

    // MARK: - Payload dict helper

    /// Returns device info as a flat `[String: Any]` to be merged into emit payloads.
    func payloadDict() -> [String: Any] {
        let d = deviceTrack
        return [
            "device_type":      d.deviceType.rawValue,
            "device_model":     d.model,
            "os_version":       d.osVersion,
            "app_version":      d.appVersion,
            "build_number":     d.buildNumber,
            "screen_width":     d.screenWidth,
            "screen_height":    d.screenHeight,
            "screen_scale":     d.screenScale,
            "language":         d.language,
            "locale":           d.locale,
            "timezone":         d.timeZone,
            "low_power_mode":   d.isLowPowerMode,
            "network_type":     d.networkType.rawValue
        ]
    }
}
