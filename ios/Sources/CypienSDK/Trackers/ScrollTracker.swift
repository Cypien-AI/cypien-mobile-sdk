import Foundation
import UIKit

/// Tracks scroll depth and milestone events per screen.
/// Direct mirror of `scrollManager.ts`:
/// - Tracks max scroll depth reached (not current position)
/// - Records milestone timestamps at 25%, 50%, 75%, 100%
/// - Stores scroll direction (up/down)
/// - One track entry per screen name
///
/// Mobile-specific: uses UIScrollView contentOffset + contentSize
/// instead of window.scrollY + documentElement.scrollHeight.
///
/// Activation: call `ScrollTracker.shared.start()` after SDK init.
/// Integration: either
///   a) Call `ScrollTracker.shared.notifyScroll(scrollView:screenName:)` from your UIScrollViewDelegate, or
///   b) Enable auto-tracking via `autoTrackScrollViews = true` (uses swizzle on UIScrollView).
internal final class ScrollTracker {

    static let shared = ScrollTracker()
    private init() {}

    // MARK: - State
    // Mirror of `scrollTracks` array in scrollManager.ts (per page_url → per screen)

    private var tracks: [String: CypienScrollTrack] = [:]
    private let lock = NSLock()
    private(set) var isTracking = false
    private var didSwizzle = false

    // MARK: - Start / Stop

    func start(autoTrack: Bool = true) {
        guard !isTracking else { return }
        isTracking = true
        if autoTrack {
            swizzleUIScrollView()
        }
        Cypien.shared.log("[ScrollTracker] started autoTrack=\(autoTrack)")
    }

    func stop() {
        isTracking = false
    }

    // MARK: - Manual notification (UIScrollViewDelegate integration)
    // Mirror of `createScrollTrackData(event)` in scrollManager.ts

    func notifyScroll(scrollView: UIScrollView, screenName: String) {
        guard isTracking else { return }

        let depthPercent = calculateScrollDepth(scrollView: scrollView)
        let direction: CypienScrollDirection = scrollView.panGestureRecognizer.velocity(in: scrollView).y < 0 ? .down : .up
        let now = Date().timeIntervalSince1970 * 1000

        lock.lock()
        if var existing = tracks[screenName] {
            // Update max depth — only ever increases (mirror: currentTrack.scroll_depth_percent logic)
            if depthPercent > existing.scrollDepthPercent {
                existing.scrollDepthPercent = depthPercent
            }
            existing.totalScrollEvents += 1
            existing.scrollDirection = direction

            // Milestone tracking — timestamps only recorded once (mirror: !currentTrack.scroll_milestones["25"])
            if depthPercent >= 25 && existing.scrollMilestones.percent25 == nil {
                existing.scrollMilestones.percent25 = now
            }
            if depthPercent >= 50 && existing.scrollMilestones.percent50 == nil {
                existing.scrollMilestones.percent50 = now
            }
            if depthPercent >= 75 && existing.scrollMilestones.percent75 == nil {
                existing.scrollMilestones.percent75 = now
            }
            if depthPercent >= 100 && existing.scrollMilestones.percent100 == nil {
                existing.scrollMilestones.percent100 = now
            }

            tracks[screenName] = existing
        } else {
            // First scroll on this screen
            let track = CypienScrollTrack(
                screenName: screenName,
                scrollDepthPercent: depthPercent,
                totalScrollEvents: 1,
                scrollMilestones: CypienScrollMilestones(
                    percent25:  depthPercent >= 25  ? now : nil,
                    percent50:  depthPercent >= 50  ? now : nil,
                    percent75:  depthPercent >= 75  ? now : nil,
                    percent100: depthPercent >= 100 ? now : nil
                ),
                scrollDirection: direction
            )
            tracks[screenName] = track
        }
        lock.unlock()

        // Update session engagement on scroll — mirror of sessionManager.updateEngagementTime() in scrollManager.ts
        Cypien.shared.sessionManager?.updateEngagementTime()
        Cypien.shared.triggerManager?.reevaluate()
    }

    // MARK: - Scroll depth calculation
    // Mirror of: (window.scrollY / (documentElement.scrollHeight - window.innerHeight)) * 100

    private func calculateScrollDepth(scrollView: UIScrollView) -> Double {
        let contentHeight = scrollView.contentSize.height
        let viewportHeight = scrollView.bounds.height
        let scrollable = contentHeight - viewportHeight

        guard scrollable > 0 else { return 100.0 }

        let offset = scrollView.contentOffset.y
        let clamped = max(0, min(offset, scrollable))
        return (clamped / scrollable) * 100.0
    }

    // MARK: - Data access

    /// Max scroll depth across all current screens (0.0–1.0).
    /// Used by TriggerManager and DynamicContentManager condition evaluation.
    var currentScrollDepth: Double {
        lock.lock(); defer { lock.unlock() }
        return tracks.values.map { $0.scrollDepthPercent }.max() ?? 0.0
    }

    func getTracks() -> [CypienScrollTrack] {
        lock.lock(); defer { lock.unlock() }
        return Array(tracks.values)
    }

    func getTrack(for screenName: String) -> CypienScrollTrack? {
        lock.lock(); defer { lock.unlock() }
        return tracks[screenName]
    }

    /// Clears track for a specific screen.
    /// Mirror of `clearScrollTrackData({ scrollData: page_url })` in scrollManager.ts
    func clearTrack(for screenName: String) {
        lock.lock(); defer { lock.unlock() }
        tracks.removeValue(forKey: screenName)
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        tracks.removeAll()
    }

    // MARK: - Auto-tracking via UIScrollView swizzle

    private func swizzleUIScrollView() {
        guard !didSwizzle else { return }
        let original = class_getInstanceMethod(UIScrollView.self, #selector(UIScrollView.setContentOffset(_:animated:)))
        let swizzled = class_getInstanceMethod(UIScrollView.self, #selector(UIScrollView.cypien_setContentOffset(_:animated:)))
        if let o = original, let s = swizzled {
            method_exchangeImplementations(o, s)
            didSwizzle = true
        }
    }
}

// MARK: - UIScrollView swizzle extension

extension UIScrollView {

    @objc func cypien_setContentOffset(_ offset: CGPoint, animated: Bool) {
        cypien_setContentOffset(offset, animated: animated)

        guard ScrollTracker.shared.isTracking else { return }

        // Resolve current screen name from ScreenManager
        let screenName = Cypien.shared.screenManager?.currentScreen?.screen ?? "unknown"
        ScrollTracker.shared.notifyScroll(scrollView: self, screenName: screenName)
    }
}

// MARK: - Public API on CypienSDK

extension Cypien {

    /// Manually notify the SDK of a scroll event.
    /// Use this if you prefer delegate-based integration over swizzle.
    public func trackScroll(scrollView: UIScrollView, screenName: String? = nil) {
        guard isInitialized else { return }
        let name = screenName ?? screenManager?.currentScreen?.screen ?? "unknown"
        ScrollTracker.shared.notifyScroll(scrollView: scrollView, screenName: name)
    }
}
