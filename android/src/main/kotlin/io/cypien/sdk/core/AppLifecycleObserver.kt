package io.cypien.sdk.core

import android.app.Activity
import android.app.Application
import android.os.Bundle
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner

/**
 * Observes app-level foreground/background transitions.
 * Android equivalent of iOS AppDelegate `applicationDidBecomeActive` / `applicationDidEnterBackground`.
 *
 * Uses [ProcessLifecycleOwner] — fires once for the whole app (not per-Activity).
 * Also hooks [Application.ActivityLifecycleCallbacks] for automatic screen tracking.
 */
internal object AppLifecycleObserver : DefaultLifecycleObserver {

    fun register(application: Application) {
        ProcessLifecycleOwner.get().lifecycle.addObserver(this)
        application.registerActivityLifecycleCallbacks(activityCallbacks)
    }

    // MARK: - App-level lifecycle (ProcessLifecycleOwner)

    override fun onStart(owner: LifecycleOwner) {
        CypienSDK.onForeground()
    }

    override fun onStop(owner: LifecycleOwner) {
        CypienSDK.onBackground()
    }

    // MARK: - Activity lifecycle for automatic screen tracking

    private val activityCallbacks = object : Application.ActivityLifecycleCallbacks {

        override fun onActivityResumed(activity: Activity) {
            // Auto-track screen using Activity class name (mirrors UIViewController swizzle)
            val screenName = activity.javaClass.simpleName
            CypienSDK.screenManager?.trackScreen(screenName, activity.title?.toString(), null)
        }

        override fun onActivityCreated(a: Activity, b: Bundle?) {}
        override fun onActivityStarted(a: Activity) {}
        override fun onActivityPaused(a: Activity) {}
        override fun onActivityStopped(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
        override fun onActivityDestroyed(a: Activity) {}
    }
}
