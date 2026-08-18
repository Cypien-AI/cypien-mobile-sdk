package io.cypien.sdk.managers

import io.cypien.sdk.core.*

/**
 * Resolves screen names to [CypienScreenType] and tracks screen lifecycle.
 * Android mirror of iOS `ScreenManager.swift`.
 *
 * Auto-tracking: [AppLifecycleObserver] calls [trackScreen] from
 * `ActivityLifecycleCallbacks.onActivityResumed` and
 * `FragmentManager.FragmentLifecycleCallbacks.onFragmentResumed`.
 */
internal class ScreenManager(private val config: CypienConfig) {

    var onScreenTracked: ((String, CypienScreenType) -> Unit)? = null

    var currentScreen: CypienScreenTrack? = null
        private set
    val screenHistory = mutableListOf<CypienScreenTrack>()

    private var conversionManager: ConversionManager? = null

    fun setConversionManager(mgr: ConversionManager) { conversionManager = mgr }

    // MARK: - Track

    fun trackScreen(screenName: String, title: String?, params: Map<String, Any>?) {
        val settings = CypienSDK.workspaceSettings.pageSettings

        val isExcluded = settings.excludePaths.any { matchPath(screenName, it, CypienPathMatchType.REGEX) }
        if (isExcluded) { log("Excluded: $screenName"); return }

        finalizeCurrentScreen()

        val resolvedType = resolveScreenType(screenName)
        val segments = screenName.trim('/').split("/").filter { it.isNotEmpty() }
        val queryParams = params?.mapValues { it.value.toString() } ?: emptyMap()

        val track = CypienScreenTrack(
            screen         = screenName,
            screenType     = resolvedType,
            title          = title,
            pathSegments   = segments,
            queryParams    = queryParams,
            startTime      = System.currentTimeMillis(),
            previousScreen = currentScreen?.screen
        )

        currentScreen = track
        screenHistory.add(track)

        log("trackScreen: $screenName type=${resolvedType.name}")

        conversionManager?.autoTrackScreenView(track, params)
        conversionManager?.autoTrackScreenEvents(track)
        checkScreenConversionRules(screenName)
        onScreenTracked?.invoke(screenName, resolvedType)
    }

    private fun finalizeCurrentScreen() {
        val screen = currentScreen ?: return
        val now = System.currentTimeMillis()
        val finalized = screen.copy(endTime = now, sessionTimeMs = now - screen.startTime)
        if (screenHistory.isNotEmpty()) screenHistory[screenHistory.lastIndex] = finalized
        currentScreen = finalized
    }

    // MARK: - Screen type resolution

    fun resolveScreenType(screenName: String): CypienScreenType {
        val rule = CypienSDK.workspaceSettings.pageSettings.pages
            .firstOrNull { matchPath(screenName, it.path, it.matchType) }
        return rule?.type ?: CypienScreenType.OTHER
    }

    // MARK: - Path matching (identical logic to iOS)

    fun matchPath(path: String, pattern: String, matchType: CypienPathMatchType): Boolean {
        val p   = path.lowercase()
        val pat = pattern.lowercase()
        return when (matchType) {
            CypienPathMatchType.CONTAINS    -> p.contains(pat)
            CypienPathMatchType.EXACT       -> p == pat
            CypienPathMatchType.STARTS_WITH -> p.startsWith(pat)
            CypienPathMatchType.ENDS_WITH   -> p.endsWith(pat)
            CypienPathMatchType.REGEX       -> runCatching {
                Regex(pattern, RegexOption.IGNORE_CASE).containsMatchIn(path)
            }.getOrDefault(p.contains(pat))
        }
    }

    // MARK: - Conversion rule checks

    private fun checkScreenConversionRules(screenName: String) {
        CypienSDK.workspaceSettings.conversionSettings.screens.forEach { rule ->
            if (matchPath(screenName, rule.path, rule.matchType)) {
                log("Auto-conversion: $screenName → ${rule.type.value}")
                conversionManager?.track(rule.type.value, mapOf("screen_name" to screenName))
            }
        }
    }

    fun trackElementTap(elementId: String, params: Map<String, Any>? = null) {
        CypienSDK.workspaceSettings.conversionSettings.elements.forEach { rule ->
            if (rule.elementId == elementId) {
                val merged = mutableMapOf<String, Any>("element_id" to elementId)
                params?.let { merged.putAll(it) }
                conversionManager?.track(rule.type.value, merged)
            }
        }
    }

    fun checkNetworkPattern(url: String) {
        CypienSDK.workspaceSettings.conversionSettings.networkPatterns.forEach { rule ->
            if (matchPath(url, rule.urlPattern, CypienPathMatchType.CONTAINS)) {
                rule.type?.let { conversionManager?.track(it.value, mapOf("network_url" to url)) }
            }
        }
    }

    fun resetForNewSession() {
        val current = currentScreen
        if (current == null) {
            screenHistory.clear()
            return
        }

        val reset = current.copy(
            startTime = System.currentTimeMillis(),
            endTime = null,
            sessionTimeMs = null,
            previousScreen = null
        )
        currentScreen = reset
        screenHistory.clear()
        screenHistory.add(reset)
    }

    private fun log(msg: String) = io.cypien.sdk.core.CypienSDK.log("[ScreenManager] $msg")
}
