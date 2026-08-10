package io.cypien.sdk.trackers

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.util.DisplayMetrics
import android.view.WindowManager
import io.cypien.sdk.core.CypienDeviceTrack
import io.cypien.sdk.core.CypienDeviceType
import io.cypien.sdk.core.CypienNetworkType
import java.util.Locale
import java.util.TimeZone

/**
 * Collects device info for emit payload enrichment.
 * Android mirror of iOS `DeviceTracker.swift`.
 *
 * Platform mapping:
 *   NWPathMonitor           → ConnectivityManager + NetworkCapabilities
 *   uname()                 → Build.MODEL + Build.MANUFACTURER
 *   UIScreen.main.bounds    → DisplayMetrics
 *   UIDevice.userInterfaceIdiom → isTablet check via smallest width
 */
internal object DeviceTracker {

    fun payloadDict(ctx: Context): Map<String, Any> {
        val track = collect(ctx)
        return mapOf(
            "device_type"    to track.deviceType.name,
            "device_model"   to track.model,
            "os_version"     to track.osVersion,
            "app_version"    to track.appVersion,
            "build_number"   to track.buildNumber,
            "screen_width"   to track.screenWidth,
            "screen_height"  to track.screenHeight,
            "screen_density" to track.screenDensity,
            "language"       to track.language,
            "locale"         to track.locale,
            "timezone"       to track.timeZone,
            "network_type"   to track.networkType.name
        )
    }

    private fun collect(ctx: Context): CypienDeviceTrack {
        val pm  = ctx.packageManager
        val pi  = ctx.packageName.let { runCatching { pm.getPackageInfo(it, 0) }.getOrNull() }
        val dm  = DisplayMetrics()

        @Suppress("DEPRECATION")
        (ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager)
            .defaultDisplay.getMetrics(dm)

        return CypienDeviceTrack(
            deviceType    = if (isTablet(ctx)) CypienDeviceType.TABLET else CypienDeviceType.PHONE,
            model         = "${Build.MANUFACTURER} ${Build.MODEL}",
            osVersion     = Build.VERSION.RELEASE,
            appVersion    = pi?.versionName ?: "unknown",
            buildNumber   = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                pi?.longVersionCode?.toString() ?: "0"
            else {
                @Suppress("DEPRECATION")
                pi?.versionCode?.toString() ?: "0"
            },
            screenWidth   = dm.widthPixels,
            screenHeight  = dm.heightPixels,
            screenDensity = dm.density,
            language      = Locale.getDefault().language,
            locale        = Locale.getDefault().toString(),
            timeZone      = TimeZone.getDefault().id,
            networkType   = getNetworkType(ctx)
        )
    }

    private fun isTablet(ctx: Context): Boolean {
        val smallestWidthDp = ctx.resources.configuration.smallestScreenWidthDp
        return smallestWidthDp >= 600
    }

    private fun getNetworkType(ctx: Context): CypienNetworkType {
        val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val network = cm.activeNetwork ?: return CypienNetworkType.NONE
            val caps = cm.getNetworkCapabilities(network) ?: return CypienNetworkType.NONE
            when {
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> CypienNetworkType.WIFI
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> CypienNetworkType.CELLULAR
                else -> CypienNetworkType.UNKNOWN
            }
        } else {
            @Suppress("DEPRECATION")
            when (cm.activeNetworkInfo?.type) {
                ConnectivityManager.TYPE_WIFI -> CypienNetworkType.WIFI
                ConnectivityManager.TYPE_MOBILE -> CypienNetworkType.CELLULAR
                null -> CypienNetworkType.NONE
                else -> CypienNetworkType.UNKNOWN
            }
        }
    }
}
