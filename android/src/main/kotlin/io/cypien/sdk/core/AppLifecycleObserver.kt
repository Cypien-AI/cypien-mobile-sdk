package io.cypien.sdk.core

import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.ProcessLifecycleOwner

/**
 * Observes app-level foreground/background transitions.
 * Android equivalent of iOS AppDelegate `applicationDidBecomeActive` / `applicationDidEnterBackground`.
 *
 * Uses [ProcessLifecycleOwner] — fires once for the whole app (not per-Activity).
 * Screen events are emitted only through the documented [CypienSDK.trackScreen] API.
 */
internal object AppLifecycleObserver : DefaultLifecycleObserver {

    fun register() {
        ProcessLifecycleOwner.get().lifecycle.addObserver(this)
    }

    // MARK: - App-level lifecycle (ProcessLifecycleOwner)

    override fun onStart(owner: LifecycleOwner) {
        CypienSDK.onForeground()
    }

    override fun onStop(owner: LifecycleOwner) {
        CypienSDK.onBackground()
    }
}
