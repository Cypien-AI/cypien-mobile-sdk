import Foundation

/// Detects reading/interaction patterns from touch move sequences.
/// Direct port of `patternProcessor.ts` — identical sliding window algorithm.
///
/// Patterns (same as web):
///   F_PATTERN          — left-to-right scan, then shorter second scan (F shape)
///   Z_PATTERN          — diagonal skip between horizontal scans (Z shape)
///   LAYER_CAKE_PATTERN — alternating horizontal scans with vertical drops
///   SPOTTED_PATTERN    — random scatter / non-linear exploration
///   MARKING_PATTERN    — circular / loop motion (detail focus)
///   BYPASSING_PATTERN  — systematic horizontal sweep
///
/// Input: aggregated `[CypienTouchTrack]` from `TouchMoveProcessor`
internal enum PatternProcessor {

    // MARK: - Pattern definitions
    // Mirror of `avaiblePatterns` in constants.ts — identical [dx, dy] sequences

    static let patterns: [(key: CypienPattern, params: [[Int]])] = [
        (.fPattern,         [[1,0],[-1,0],[0,-1],[1,0],[-1,0],[0,-1]]),
        (.zPattern,         [[1,0],[-1,-1],[1,0]]),
        (.layerCakePattern, [[1,0],[0,-1],[1,0],[0,-1],[1,0],[0,-1]]),
        (.spottedPattern,   [[1,1],[-1,1],[1,-1],[-1,-1],[0,1],[0,-1]]),
        (.markingPattern,   [[0,-1],[1,0],[0,1],[-1,0]]),
        (.bypassingPattern, [[1,0],[0,-1],[-1,0],[0,1],[1,0]]),
    ]

    // MARK: - Entry point
    // Mirror of `calculatePatternScore(data)` in patternProcessor.ts

    static func process(_ data: [CypienTouchTrack]) -> CypienPatternData {
        let moves = data.filter { $0.type == .touchMove }

        // Not enough data → return zeros
        guard moves.count >= 2 else {
            return makeEmpty()
        }

        var scores: [CypienPattern: Double] = [:]
        for (pattern, params) in patterns {
            scores[pattern] = calculatePatternMatch(data: moves, params: params)
        }

        let sorted = scores.sorted { $0.value > $1.value }
        let dominant = sorted.first?.key ?? .fPattern

        let topScore = sorted.first?.value ?? 0
        let runnerUp = sorted.count > 1 ? sorted[1].value : 0
        let confidence = topScore > 0 ? (topScore - runnerUp) / topScore : 0

        return CypienPatternData(
            fPattern:           scores[.fPattern]           ?? 0,
            zPattern:           scores[.zPattern]           ?? 0,
            layerCakePattern:   scores[.layerCakePattern]   ?? 0,
            spottedPattern:     scores[.spottedPattern]     ?? 0,
            markingPattern:     scores[.markingPattern]     ?? 0,
            bypassingPattern:   scores[.bypassingPattern]   ?? 0,
            count:              moves.count,
            dominantPattern:    dominant,
            confidence:         (confidence * 100).rounded() / 100,
            lastUpdated:        Date().timeIntervalSince1970 * 1000
        )
    }

    // MARK: - Sliding window pattern match
    // Mirror of `calculatePatternMatch(data, pattern)` in patternProcessor.ts

    private static func calculatePatternMatch(
        data: [CypienTouchTrack],
        params: [[Int]]
    ) -> Double {
        guard data.count >= params.count else { return 0 }

        var totalScore = 0.0

        for startIndex in 0...(data.count - params.count) {
            var patternScore = 0.0
            var consecutiveMatches = 0

            for i in 0..<params.count {
                guard startIndex + i + 1 < data.count else { break }

                let current = data[startIndex + i]
                let next    = data[startIndex + i + 1]

                let dx = next.x - current.x
                let dy = next.y - current.y

                let normDx = dx == 0 ? 0 : (dx > 0 ? 1 : -1)
                let normDy = dy == 0 ? 0 : (dy > 0 ? 1 : -1)

                let expectedDx = params[i][0]
                let expectedDy = params[i][1]

                if Int(normDx) == expectedDx && Int(normDy) == expectedDy {
                    consecutiveMatches += 1
                    patternScore += Double(consecutiveMatches)
                } else {
                    consecutiveMatches = 0
                }
            }

            totalScore += patternScore
        }

        return totalScore / Double(data.count * params.count)
    }

    // MARK: - Helpers

    private static func makeEmpty() -> CypienPatternData {
        CypienPatternData(
            fPattern: 0, zPattern: 0, layerCakePattern: 0,
            spottedPattern: 0, markingPattern: 0, bypassingPattern: 0,
            count: 0,
            dominantPattern: .fPattern,
            confidence: 0,
            lastUpdated: Date().timeIntervalSince1970 * 1000
        )
    }
}
