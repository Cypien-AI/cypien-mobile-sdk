package io.cypien.sdk.trackers

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import io.cypien.sdk.core.CypienSDK

/**
 * Catches uncaught exceptions and fires `app_error` on next launch.
 * Android mirror of iOS `ErrorTracker.swift`.
 *
 * Platform difference:
 *   iOS: NSSetUncaughtExceptionHandler + signal()
 *   Android: Thread.setDefaultUncaughtExceptionHandler
 */
object ErrorTracker {

    private const val PREFS_NAME   = "io.cypien.sdk.crash"
    private const val KEY_CRASH    = "pending_crash"
    @Volatile private var isTracking = false
    @Volatile private var handlerInstalled = false

    fun start(ctx: Context) {
        isTracking = true
        checkPendingCrash(ctx)
        if (!handlerInstalled) {
            installHandler(ctx)
            handlerInstalled = true
        }
        CypienSDK.log("[ErrorTracker] started")
    }

    fun stop() { isTracking = false }

    private fun installHandler(ctx: Context) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            if (isTracking) saveCrash(ctx, throwable)
            previous?.uncaughtException(thread, throwable)
        }
    }

    @SuppressLint("ApplySharedPref")
    private fun saveCrash(ctx: Context, throwable: Throwable) {
        val prefs = crashPrefs(ctx)
        val stack = throwable.stackTrace.take(10).joinToString("\n") { it.toString() }
        prefs.edit()
            .putString("error_name",    throwable.javaClass.simpleName)
            .putString("error_message", throwable.message ?: "unknown")
            .putString("stack_trace",   stack)
            .putLong("timestamp",       System.currentTimeMillis())
            .commit()   // synchronous — safe in crash context
    }

    private fun checkPendingCrash(ctx: Context) {
        val prefs = crashPrefs(ctx)
        if (!prefs.contains(KEY_CRASH)) {
            val name  = prefs.getString("error_name",    null) ?: return
            val msg   = prefs.getString("error_message", null) ?: return
            val stack = prefs.getString("stack_trace",   "") ?: ""
            val ts    = prefs.getLong("timestamp",       0L)

            prefs.edit().clear().apply()

            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                CypienSDK.track("app_error", mapOf(
                    "error_name"    to name,
                    "error_message" to msg,
                    "stack_trace"   to stack,
                    "timestamp"     to ts,
                    "is_fatal"      to true
                ))
            }, 1000)
        }
    }

    fun trackError(name: String, message: String, isFatal: Boolean, params: Map<String, Any>?) {
        val merged = mutableMapOf<String, Any>(
            "error_name"    to name,
            "error_message" to message,
            "is_fatal"      to isFatal,
            "timestamp"     to System.currentTimeMillis()
        )
        params?.let { merged.putAll(it) }
        CypienSDK.track("app_error", merged)
    }

    private fun crashPrefs(ctx: Context): SharedPreferences =
        ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
}
