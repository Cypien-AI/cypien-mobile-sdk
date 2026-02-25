import Foundation

/// Aggregates raw touch move data into meaningful points for pattern analysis.
/// Direct mirror of `mouseMoveProcessor.ts` — same 3 aggregation methods,
/// `CypienTouchTrack` replaces `MouseEventTrack`.
///
/// Purpose: Raw touch data contains many redundant nearby points.
/// Aggregation reduces noise before feeding into PatternProcessor.
///
/// Methods (same as web):
///   - distance:    keep points ≥ minDistance px apart or significant time gap
///   - directional: keep only points where movement direction changes
///   - adaptive:    subsample to targetSize while preserving significant points (default)
internal enum TouchMoveProcessor {

    // MARK: - Entry point
    // Mirror of `processMouseMoveData(mouseMoveData, options)` in mouseMoveProcessor.ts

    static func process(
        _ data: [CypienTouchTrack],
        method: AggregationMethod = .adaptive,
        targetSize: Int = 100
    ) -> [CypienTouchTrack] {
        let moves = data.filter { $0.type == .touchMove }
        guard !moves.isEmpty else { return [] }

        switch method {
        case .distance:    return aggregateByDistance(moves)
        case .directional: return aggregateByDirectionalChanges(moves)
        case .adaptive:    return adaptiveAggregate(moves, targetSize: targetSize)
        }
    }

    enum AggregationMethod {
        case distance
        case directional
        case adaptive
    }

    // MARK: - Distance-based aggregation
    // Mirror of `aggregateMouseMoveData()` in mouseMoveProcessor.ts

    private static func aggregateByDistance(_ data: [CypienTouchTrack]) -> [CypienTouchTrack] {
        let minDistance: Float = 10
        let minTimeInterval: TimeInterval = 50      // ms
        let directionChangeThreshold: Double = 15   // degrees

        var aggregated = [data[0]]
        var lastSignificant = data[0]

        for i in 1..<data.count {
            let current = data[i]
            let distance = calculateDistance(from: lastSignificant, to: current)
            let timeDiff = current.timestamp - lastSignificant.timestamp

            let hasDirectionChange: Bool
            if aggregated.count >= 2 {
                hasDirectionChange = checkDirectionChange(
                    aggregated[aggregated.count - 2],
                    lastSignificant,
                    current,
                    threshold: directionChangeThreshold
                )
            } else {
                hasDirectionChange = false
            }

            if distance >= minDistance
                || (timeDiff >= minTimeInterval && distance > 2)
                || hasDirectionChange
                || i == data.count - 1 {
                aggregated.append(current)
                lastSignificant = current
            }
        }
        return aggregated
    }

    // MARK: - Directional aggregation
    // Mirror of `aggregateByDirectionalChanges()` in mouseMoveProcessor.ts

    private static func aggregateByDirectionalChanges(_ data: [CypienTouchTrack]) -> [CypienTouchTrack] {
        guard data.count > 2 else { return data }

        var aggregated = [data[0]]
        var currentDirection: (dx: Float, dy: Float)?

        for i in 1..<data.count {
            let prev = data[i - 1]
            let curr = data[i]
            let dx = curr.x - prev.x
            let dy = curr.y - prev.y

            if abs(dx) < 2 && abs(dy) < 2 { continue }

            let newDir = (dx: Float(dx > 0 ? 1 : (dx < 0 ? -1 : 0)),
                          dy: Float(dy > 0 ? 1 : (dy < 0 ? -1 : 0)))

            if currentDirection == nil
                || currentDirection!.dx != newDir.dx
                || currentDirection!.dy != newDir.dy {
                aggregated.append(curr)
                currentDirection = newDir
            }
        }

        let last = data[data.count - 1]
        if aggregated.last?.timestamp != last.timestamp {
            aggregated.append(last)
        }
        return aggregated
    }

    // MARK: - Adaptive aggregation (default)
    // Mirror of `adaptiveAggregate()` in mouseMoveProcessor.ts

    private static func adaptiveAggregate(_ data: [CypienTouchTrack], targetSize: Int) -> [CypienTouchTrack] {
        guard data.count > targetSize else { return data }

        var aggregated = [data[0]]
        let step = Double(data.count) / Double(targetSize)

        for i in 1..<(targetSize - 1) {
            let index = Int((Double(i) * step).rounded())
            let start = max(0, index - 2)
            let end   = min(data.count, index + 3)
            let candidates = Array(data[start..<end])
            let significant = findMostSignificant(candidates, lastPoint: aggregated[aggregated.count - 1])
            aggregated.append(significant)
        }

        aggregated.append(data[data.count - 1])
        return aggregated
    }

    // MARK: - Geometry helpers
    // Mirror of `calculateDistance`, `checkDirectionChange`, `findMostSignificantPoint`

    static func calculateDistance(from a: CypienTouchTrack, to b: CypienTouchTrack) -> Float {
        let dx = b.x - a.x
        let dy = b.y - a.y
        return sqrt(dx * dx + dy * dy)
    }

    private static func checkDirectionChange(
        _ p1: CypienTouchTrack,
        _ p2: CypienTouchTrack,
        _ p3: CypienTouchTrack,
        threshold: Double
    ) -> Bool {
        let angle1 = atan2(Double(p2.y - p1.y), Double(p2.x - p1.x))
        let angle2 = atan2(Double(p3.y - p2.y), Double(p3.x - p2.x))
        var diff = abs(angle2 - angle1) * (180.0 / .pi)
        if diff > 180 { diff = 360 - diff }
        return diff > threshold
    }

    private static func findMostSignificant(
        _ candidates: [CypienTouchTrack],
        lastPoint: CypienTouchTrack
    ) -> CypienTouchTrack {
        var maxScore: Double = 0
        var best = candidates[0]

        for candidate in candidates {
            let dist = Double(calculateDistance(from: lastPoint, to: candidate))
            let timeDiff = candidate.timestamp - lastPoint.timestamp
            let speed = timeDiff > 0 ? dist / timeDiff : 0
            let score = dist * 0.7 + speed * 0.3
            if score > maxScore {
                maxScore = score
                best = candidate
            }
        }
        return best
    }
}
