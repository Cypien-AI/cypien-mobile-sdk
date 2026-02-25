import Foundation

/// Detects whether the SDK is running in a simulator or test environment.
/// When detected, all tracking is disabled to prevent polluting production data.
/// Mirror of bot/automation detection in the web script.
internal enum Environment {

    // MARK: - Detection

    /// Returns true if running on a simulator (compile-time flag)
    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// Returns true if running under XCTest
    static var isRunningTests: Bool {
        NSClassFromString("XCTestCase") != nil
    }

    /// Returns true if tracking should be suppressed entirely
    static var shouldSuppressTracking: Bool {
        isSimulator || isRunningTests
    }

    // MARK: - Debug info

    static var description: String {
        if isSimulator    { return "simulator" }
        if isRunningTests { return "test" }
        return "device"
    }
}
