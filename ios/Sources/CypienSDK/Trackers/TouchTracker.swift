import Foundation
import UIKit

/// Captures touch move and tap positions across the app.
/// Mobile equivalent of `mouseManager.ts` + `MouseMoveTracker` / `MouseClickTracker`.
///
/// How it works:
/// - Swizzles `UIWindow.sendEvent(_:)` to intercept all touch events globally
/// - Converts UITouch coords to both absolute px and normalized (0.0–1.0) values
/// - Throttles move events (max 1 per 100ms) — equivalent of mousemove throttling on web
/// - Taps (touchesEnded single touch) are recorded as TOUCH_TAP
/// - Feeds recorded tracks to `SegmentProcessor` and `PatternProcessor`
///
/// Activation: call `TouchTracker.shared.start()` after SDK init.
/// No UIViewController subclassing required — purely window-level.
internal final class TouchTracker {

    static let shared = TouchTracker()
    private init() {}

    // MARK: - State

    private var tracks: [CypienTouchTrack] = []
    private let lock = NSLock()
    private var lastMoveTime: TimeInterval = 0
    private let moveThrottleMs: TimeInterval = 0.1  // 100ms — mirror of web mousemove throttle

    private var isTracking = false
    private var didSwizzle = false
    /// Hard cap on stored MOVE events — prevents OOM on long sessions.
    private let maxMoves = 2000

    // MARK: - Start / Stop

    func start() {
        guard !isTracking else { return }
        isTracking = true
        swizzleUIWindow()
        log("TouchTracker started")
    }

    func stop() {
        isTracking = false
    }

    // MARK: - UIWindow swizzle

    /// Swizzle UIWindow.sendEvent to intercept all touch events.
    /// This is the mobile equivalent of `addEventListener('mousemove')` and `addEventListener('click')`.
    private func swizzleUIWindow() {
        guard !didSwizzle else { return }
        let original = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.sendEvent(_:)))
        let swizzled = class_getInstanceMethod(UIWindow.self, #selector(UIWindow.cypien_sendEvent(_:)))
        if let o = original, let s = swizzled {
            method_exchangeImplementations(o, s)
            didSwizzle = true
        }
    }

    // MARK: - Handle touch event (called from swizzled method)

    func handleEvent(_ event: UIEvent) {
        guard isTracking, event.type == .touches else { return }

        for touch in event.allTouches ?? [] {
            switch touch.phase {
            case .moved:
                throttledMove(touch: touch)
            case .ended:
                if event.allTouches?.count == 1 {
                    recordTap(touch: touch)
                }
            default:
                break
            }
        }
    }

    // MARK: - Move recording (throttled)

    private func throttledMove(touch: UITouch) {
        let now = Date().timeIntervalSince1970
        guard (now - lastMoveTime) >= moveThrottleMs else { return }
        lastMoveTime = now
        record(touch: touch, touchType: .touchMove)
    }

    // MARK: - Tap recording

    private func recordTap(touch: UITouch) {
        record(touch: touch, touchType: .touchTap)
        // Taps update engagement time — mirror of click handler in mouseManager.ts
        Cypien.shared.sessionManager?.updateEngagementTime()
        Cypien.shared.triggerManager?.reevaluate()
    }

    // MARK: - Build and store track

    private func record(touch: UITouch, touchType: CypienTouchType) {
        guard let window = touch.window else { return }

        let point = touch.location(in: window)
        let bounds = window.bounds

        let normalized_x = Float(point.x / bounds.width)
        let normalized_y = Float(point.y / bounds.height)

        // Get topmost view for element identification
        let hitView = window.hitTest(point, with: nil)
        let elementId = hitView?.accessibilityIdentifier
        let viewClass = hitView.map { String(describing: Swift.type(of: $0)) }

        let track = CypienTouchTrack(
            type: touchType,
            x: Float(point.x),
            y: Float(point.y),
            elementId: elementId,
            viewClass: viewClass,
            timestamp: Date().timeIntervalSince1970 * 1000,
            normalizedX: normalized_x,
            normalizedY: normalized_y
        )

        lock.lock()
        if touchType == .touchMove && tracks.count >= maxMoves {
            // Drop oldest move events in bulk to amortize cost
            let overflow = tracks.count - maxMoves + 1
            tracks.removeFirst(overflow)
        }
        tracks.append(track)
        lock.unlock()

        // Check element-based conversion rules on tap
        if touchType == .touchTap, let eid = elementId {
            Cypien.shared.screenManager?.trackElementTap(elementId: eid)
        }
    }

    // MARK: - Data access

    func getTracks() -> [CypienTouchTrack] {
        lock.lock(); defer { lock.unlock() }
        return tracks
    }

    /// Seconds since last tap/touch. Used by TriggerManager inactivity conditions.
    var timeSinceLastInteraction: TimeInterval {
        lock.lock(); defer { lock.unlock() }
        let lastTap = tracks.filter { $0.type == .touchTap }.last?.timestamp ?? 0
        if lastTap == 0 { return 9999 }
        return (Date().timeIntervalSince1970 * 1000 - lastTap) / 1000
    }

    /// Number of rage taps detected in this session.
    /// Rage tap = 3+ taps in the same area within 1 second.
    var rageTapCount: Int {
        Self.rageTapCount(in: getTracks())
    }

    static func rageTapCount(in tracks: [CypienTouchTrack]) -> Int {
        let taps = tracks.filter { $0.type == .touchTap }
        guard taps.count >= 3 else { return 0 }

        var count = 0
        for i in 2..<taps.count {
            let t0 = taps[i - 2], t2 = taps[i]
            let timeWindow = t2.timestamp - t0.timestamp
            let dx = abs(t2.x - t0.x), dy = abs(t2.y - t0.y)
            if timeWindow <= 1000 && dx < 60 && dy < 60 {
                count += 1
            }
        }
        return count
    }

    /// Returns and clears tracks up to (and including) the given timestamp.
    /// Mirror of `clearMouseTrackData({ mouseData: timestamp })` in mouseManager.ts
    func clearTracks(upTo timestamp: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        tracks = tracks.filter { $0.timestamp > timestamp }
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        tracks.removeAll()
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[TouchTracker] \(msg)")
    }
}

// MARK: - UIWindow swizzle extension

extension UIWindow {

    @objc func cypien_sendEvent(_ event: UIEvent) {
        // Call original implementation first
        cypien_sendEvent(event)
        // Then let TouchTracker handle it
        TouchTracker.shared.handleEvent(event)
    }
}
