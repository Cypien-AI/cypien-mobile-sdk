package io.cypien.sdk.processors

import io.cypien.sdk.core.*
import kotlin.math.*

// ── TouchMoveProcessor ────────────────────────────────────────────────────────
// Mirror of iOS TouchMoveProcessor.swift — identical aggregation logic

internal object TouchMoveProcessor {

    enum class Method { DISTANCE, DIRECTIONAL, ADAPTIVE }

    fun process(data: List<CypienTouchTrack>, method: Method = Method.ADAPTIVE, targetSize: Int = 100): List<CypienTouchTrack> {
        val moves = data.filter { it.type == CypienTouchType.TOUCH_MOVE }
        if (moves.isEmpty()) return emptyList()
        return when (method) {
            Method.DISTANCE    -> aggregateByDistance(moves)
            Method.DIRECTIONAL -> aggregateByDirectional(moves)
            Method.ADAPTIVE    -> adaptiveAggregate(moves, targetSize)
        }
    }

    private fun dist(a: CypienTouchTrack, b: CypienTouchTrack): Float {
        val dx = b.x - a.x; val dy = b.y - a.y
        return sqrt(dx * dx + dy * dy)
    }

    private fun directionChange(p1: CypienTouchTrack, p2: CypienTouchTrack, p3: CypienTouchTrack, threshold: Double): Boolean {
        val a1 = atan2((p2.y - p1.y).toDouble(), (p2.x - p1.x).toDouble())
        val a2 = atan2((p3.y - p2.y).toDouble(), (p3.x - p2.x).toDouble())
        var diff = abs(a2 - a1) * (180.0 / PI)
        if (diff > 180) diff = 360 - diff
        return diff > threshold
    }

    private fun aggregateByDistance(data: List<CypienTouchTrack>): List<CypienTouchTrack> {
        val result = mutableListOf(data[0]); var last = data[0]
        for (i in 1 until data.count()) {
            val cur = data[i]
            val d = dist(last, cur); val dt = cur.timestamp - last.timestamp
            val dc = if (result.size >= 2) directionChange(result[result.size - 2], last, cur, 15.0) else false
            if (d >= 10f || (dt >= 50 && d > 2f) || dc || i == data.lastIndex) { result.add(cur); last = cur }
        }
        return result
    }

    private fun aggregateByDirectional(data: List<CypienTouchTrack>): List<CypienTouchTrack> {
        if (data.size <= 2) return data
        val result = mutableListOf(data[0]); var curDir: Pair<Int, Int>? = null
        for (i in 1 until data.size) {
            val dx = data[i].x - data[i-1].x; val dy = data[i].y - data[i-1].y
            if (abs(dx) < 2 && abs(dy) < 2) continue
            val nd = Pair(dx.sign.toInt(), dy.sign.toInt())
            if (curDir == null || curDir != nd) { result.add(data[i]); curDir = nd }
        }
        if (result.last().timestamp != data.last().timestamp) result.add(data.last())
        return result
    }

    private fun adaptiveAggregate(data: List<CypienTouchTrack>, target: Int): List<CypienTouchTrack> {
        if (data.size <= target) return data
        val result = mutableListOf(data[0]); val step = data.size.toDouble() / target
        for (i in 1 until target - 1) {
            val idx = (i * step).roundToInt()
            val candidates = data.subList(maxOf(0, idx - 2), minOf(data.size, idx + 3))
            val best = candidates.maxByOrNull { c ->
                val d = dist(result.last(), c).toDouble()
                val dt = (c.timestamp - result.last().timestamp).toDouble()
                val speed = if (dt > 0) d / dt else 0.0
                d * 0.7 + speed * 0.3
            } ?: candidates.first()
            result.add(best)
        }
        result.add(data.last())
        return result
    }
}

// ── SegmentProcessor ──────────────────────────────────────────────────────────
// Mirror of iOS SegmentProcessor.swift — identical scoring

internal object SegmentProcessor {

    private data class Rule(val min: Double, val max: Double)

    private val quickScanner = mapOf(
        "page_variety_score" to Rule(2.0, 5.0), "exploration_depth" to Rule(0.5, 2.0),
        "navigation_efficiency" to Rule(1.2, 2.0), "scroll_activity" to Rule(0.3, 0.6),
        "touch_movement" to Rule(0.05, 0.2), "session_duration" to Rule(10.0, 180.0),
        "bounce_rate_threshold" to Rule(0.3, 0.7), "std_deviation_factor" to Rule(0.0, 1.5)
    )
    private val simpleVisitor = mapOf(
        "page_variety_score" to Rule(1.0, 10.0), "exploration_depth" to Rule(0.1, 10.0),
        "navigation_efficiency" to Rule(0.1, 3.0), "scroll_activity" to Rule(0.1, 2.0),
        "touch_movement" to Rule(0.01, 1.0), "session_duration" to Rule(5.0, 1800.0)
    )
    private val detailOriented = mapOf(
        "page_variety_score" to Rule(5.0, 15.0), "exploration_depth" to Rule(3.0, 20.0),
        "navigation_efficiency" to Rule(0.2, 0.8), "scroll_activity" to Rule(0.7, 1.0),
        "touch_movement" to Rule(0.4, 1.0), "session_duration" to Rule(180.0, 3600.0),
        "bounce_rate_threshold" to Rule(0.1, 0.3), "std_deviation_factor" to Rule(1.4, 2.0)
    )
    private val weights = mapOf(
        "page_variety_score" to 0.20, "exploration_depth" to 0.20,
        "navigation_efficiency" to 0.15, "scroll_activity" to 0.15,
        "touch_movement" to 0.10, "session_duration" to 0.15,
        "bounce_rate_threshold" to 0.03, "std_deviation_factor" to 0.02
    )

    fun process(screens: List<CypienScreenTrack>, touches: List<CypienTouchTrack>,
                scrolls: List<CypienScrollTrack>, sessionStart: Long): CypienSegmentData {
        val m  = metrics(screens, touches, scrolls, sessionStart)
        val qs = score(m, quickScanner, false)
        val sv = score(m, simpleVisitor, true)
        val d  = score(m, detailOriented, false)
        return buildResult(qs, sv, d, screens.size)
    }

    fun update(current: CypienSegmentData, screens: List<CypienScreenTrack>, touches: List<CypienTouchTrack>,
               scrolls: List<CypienScrollTrack>, sessionStart: Long, alpha: Double = 0.3): CypienSegmentData {
        val fresh = process(screens, touches, scrolls, sessionStart)
        val qs = current.quickScanner   * (1 - alpha) + fresh.quickScanner   * alpha
        val sv = current.simpleVisitor  * (1 - alpha) + fresh.simpleVisitor  * alpha
        val d  = current.detailOriented * (1 - alpha) + fresh.detailOriented * alpha
        return buildResult(qs, sv, d, current.count + screens.size)
    }

    private fun buildResult(qs: Double, sv: Double, d: Double, count: Int): CypienSegmentData {
        val sorted = listOf(CypienSegment.QUICK_SCANNER to qs, CypienSegment.SIMPLE_VISITOR to sv,
            CypienSegment.DETAIL_ORIENTED to d).sortedByDescending { it.second }
        val top = sorted[0].second; val runner = if (sorted.size > 1) sorted[1].second else 0.0
        val dominant = if (top - runner >= 0.1) sorted[0].first else CypienSegment.SIMPLE_VISITOR
        val confidence = if (top > 0) (top - runner) / top else 0.0
        return CypienSegmentData(detailOriented = d, quickScanner = qs, simpleVisitor = sv,
            count = count, confidence = (confidence * 100).roundToInt() / 100.0, dominantSegment = dominant)
    }

    private fun metrics(screens: List<CypienScreenTrack>, touches: List<CypienTouchTrack>,
                        scrolls: List<CypienScrollTrack>, sessionStart: Long): Map<String, Double> {
        val now = System.currentTimeMillis()
        val dur = (now - sessionStart) / 1000.0
        val unique = screens.map { it.screen }.toSet().size.toDouble()
        val avgTime = if (screens.isNotEmpty()) (dur / screens.size) / 60.0 else 0.0
        val navEff  = if (dur > 0) screens.size / (dur / 60.0) else 0.0
        val scrollEvts = scrolls.sumOf { it.totalScrollEvents }
        val scrollAct  = min(if (dur > 0) scrollEvts / (dur / 60.0) else 0.0, 2.0)
        val moves      = touches.count { it.type == CypienTouchType.TOUCH_MOVE }
        val touchMov   = min(if (dur > 0) moves / (dur / 60.0) else 0.0, 1.0)
        val bounce     = if (screens.size == 1) 1.0 else 0.0
        val pageTimes  = screens.map { dur / maxOf(1, screens.size).toDouble() }
        val avg2 = pageTimes.average().takeIf { it.isFinite() } ?: 0.0
        val varVal = pageTimes.map { (it - avg2).pow(2) }.average().takeIf { it.isFinite() } ?: 0.0
        val stdFac = if (avg2 > 0) sqrt(varVal) / avg2 else 0.0
        return mapOf("page_variety_score" to unique, "exploration_depth" to avgTime,
            "navigation_efficiency" to navEff, "scroll_activity" to scrollAct,
            "touch_movement" to touchMov, "session_duration" to dur,
            "bounce_rate_threshold" to bounce, "std_deviation_factor" to stdFac)
    }

    private fun score(metrics: Map<String, Double>, rules: Map<String, Rule>, isDefault: Boolean): Double {
        var total = 0.0; var weight = 0.0; val base = if (isDefault) 0.5 else 0.0
        for ((k, rule) in rules) {
            val v = metrics[k] ?: 0.0; val w = weights[k] ?: 0.1
            val s = when {
                v in rule.min..rule.max -> 1.0
                v < rule.min -> max(0.0, 1.0 - (rule.min - v) / if (rule.min == 0.0) 1.0 else rule.min)
                else         -> max(0.0, 1.0 - (v - rule.max) / if (rule.max == 0.0) 1.0 else rule.max)
            }
            total += s * w; weight += w
        }
        return min(1.0, (if (weight > 0) total / weight else 0.0) + base)
    }
}

// ── PatternProcessor ──────────────────────────────────────────────────────────

internal object PatternProcessor {

    private val patterns = listOf(
        CypienPattern.F_PATTERN          to listOf(intArrayOf(1,0),intArrayOf(-1,0),intArrayOf(0,-1),intArrayOf(1,0),intArrayOf(-1,0),intArrayOf(0,-1)),
        CypienPattern.Z_PATTERN          to listOf(intArrayOf(1,0),intArrayOf(-1,-1),intArrayOf(1,0)),
        CypienPattern.LAYER_CAKE_PATTERN to listOf(intArrayOf(1,0),intArrayOf(0,-1),intArrayOf(1,0),intArrayOf(0,-1),intArrayOf(1,0),intArrayOf(0,-1)),
        CypienPattern.SPOTTED_PATTERN    to listOf(intArrayOf(1,1),intArrayOf(-1,1),intArrayOf(1,-1),intArrayOf(-1,-1),intArrayOf(0,1),intArrayOf(0,-1)),
        CypienPattern.MARKING_PATTERN    to listOf(intArrayOf(0,-1),intArrayOf(1,0),intArrayOf(0,1),intArrayOf(-1,0)),
        CypienPattern.BYPASSING_PATTERN  to listOf(intArrayOf(1,0),intArrayOf(0,-1),intArrayOf(-1,0),intArrayOf(0,1),intArrayOf(1,0))
    )

    fun process(data: List<CypienTouchTrack>): CypienPatternData {
        val moves = data.filter { it.type == CypienTouchType.TOUCH_MOVE }
        if (moves.size < 2) return CypienPatternData(lastUpdated = System.currentTimeMillis())

        val scores = patterns.associate { (pat, params) -> pat to calcMatch(moves, params) }
        val sorted = scores.entries.sortedByDescending { it.value }
        val top = sorted[0].value; val runner = if (sorted.size > 1) sorted[1].value else 0.0
        val confidence = if (top > 0) (top - runner) / top else 0.0

        return CypienPatternData(
            fPattern = scores[CypienPattern.F_PATTERN] ?: 0.0,
            zPattern = scores[CypienPattern.Z_PATTERN] ?: 0.0,
            layerCakePattern = scores[CypienPattern.LAYER_CAKE_PATTERN] ?: 0.0,
            spottedPattern = scores[CypienPattern.SPOTTED_PATTERN] ?: 0.0,
            markingPattern = scores[CypienPattern.MARKING_PATTERN] ?: 0.0,
            bypassingPattern = scores[CypienPattern.BYPASSING_PATTERN] ?: 0.0,
            count = moves.size,
            dominantPattern = sorted[0].key,
            confidence = (confidence * 100).roundToInt() / 100.0,
            lastUpdated = System.currentTimeMillis()
        )
    }

    private fun calcMatch(data: List<CypienTouchTrack>, params: List<IntArray>): Double {
        if (data.size < params.size) return 0.0
        var total = 0.0
        for (start in 0..(data.size - params.size)) {
            var score = 0.0; var consecutive = 0
            for (i in params.indices) {
                if (start + i + 1 >= data.size) break
                val cur = data[start + i]; val nxt = data[start + i + 1]
                val dx = nxt.x - cur.x; val dy = nxt.y - cur.y
                val ndx = dx.sign.toInt(); val ndy = dy.sign.toInt()
                if (ndx == params[i][0] && ndy == params[i][1]) { consecutive++; score += consecutive }
                else consecutive = 0
            }
            total += score
        }
        return total / (data.size * params.size)
    }
}

// ── Calculators ───────────────────────────────────────────────────────────────

internal object BounceRiskCalculator {
    fun calculate(screens: List<CypienScreenTrack>): Double {
        if (screens.size == 1) {
            val t = screens[0].sessionTimeMs
            return when {
                t == null    -> 0.2
                t < 15_000   -> 0.9
                t < 30_000   -> 0.6
                else         -> 0.2
            }
        }
        return 0.2
    }
}

internal object ConversionIntentCalculator {
    fun calculate(screens: List<CypienScreenTrack>, events: List<String>): Double {
        var score = 0.0
        val types = screens.map { it.screenType }
        if (types.contains(CypienScreenType.DETAIL))   score += 0.3
        if (types.contains(CypienScreenType.CART))     score += 0.5
        if (types.contains(CypienScreenType.CHECKOUT)) score += 0.8
        for (e in events) when (e) {
            "add_to_cart" -> score += 0.6; "purchase" -> score += 0.9
            "begin_checkout" -> score += 0.7; "generate_lead" -> score += 0.5
            "form_submit" -> score += 0.4; "view_item" -> score += 0.1
        }
        return min(1.0, score)
    }
}
