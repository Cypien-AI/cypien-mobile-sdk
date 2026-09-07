package io.cypien.sdk.core

import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.cypien.sdk.content.ContentManager
import io.cypien.sdk.content.DynamicContentManager
import io.cypien.sdk.content.TriggerManager
import io.cypien.sdk.managers.InterestManager
import io.cypien.sdk.managers.ScreenManager
import io.cypien.sdk.managers.SearchManager
import io.cypien.sdk.processors.ProcessorManager
import io.cypien.sdk.trackers.FormTracker
import io.cypien.sdk.trackers.ScrollTracker
import io.cypien.sdk.trackers.TouchTracker
import java.util.concurrent.FutureTask
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** Serializes SDK state reactions and keeps their ordering out of [CypienSDK]. */
internal class RuntimeCoordinator(
    private val scope: CoroutineScope,
    private val screenManager: ScreenManager,
    private val interestManager: InterestManager,
    private val searchManager: SearchManager,
    private val contentManager: ContentManager,
    private val dynamicContentManager: DynamicContentManager,
    private val triggerManager: TriggerManager,
    private val installSettings: (CypienWorkspaceSettings) -> Unit,
    private val handleDeepLink: (Uri, Boolean) -> Unit
) {
    private val mainHandler = Handler(Looper.getMainLooper())

    fun screenDidChange(screenName: String, screenType: CypienScreenType) = onMain {
        evaluateExperiences(screenName, screenType)
    }

    fun sessionDidStart() = onMain {
        ProcessorManager.resetForNewSession()
        TouchTracker.clearAll()
        ScrollTracker.clearAll()
        FormTracker.resetForNewSession()
        searchManager.reset()
        screenManager.resetForNewSession()
        dynamicContentManager.resetForNewSession()
        triggerManager.resetForNewSession()
    }

    fun settingsDidInstall(settings: CypienWorkspaceSettings, pendingDeepLink: Uri?) = onMain {
        installSettings(settings)
        interestManager.refreshSubInterests()
        if (CypienSDK.isTelemetryEnabled) triggerManager.start() else triggerManager.stop()

        if (pendingDeepLink != null) {
            val hadScreen = screenManager.currentScreen != null
            handleDeepLink(pendingDeepLink, !hadScreen)
            if (!hadScreen && screenManager.currentScreen != null) return@onMain
        }

        val screen = screenManager.currentScreen ?: return@onMain
        evaluateExperiences(screen.screen, screen.screenType)
    }

    private fun evaluateExperiences(screenName: String, screenType: CypienScreenType) {
        triggerManager.evaluate(screenName)
        dynamicContentManager.evaluate(screenName)
        scope.launch { contentManager.autoFetchContent(screenType.name) }
    }

    private fun onMain(reaction: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            reaction()
            return
        }

        val task = FutureTask<Unit>(Runnable { reaction() }, Unit)
        check(mainHandler.post(task)) { "Main executor is unavailable" }
        task.get()
    }
}
