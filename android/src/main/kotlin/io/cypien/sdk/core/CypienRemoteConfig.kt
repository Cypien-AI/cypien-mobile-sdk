package io.cypien.sdk.core

import io.cypien.sdk.experiment.MurmurHash3

/**
 * Remotely toggleable SDK feature modules controlled by `GET /sdk/v1/config`.
 */
enum class CypienRemoteModule(val wireName: String) {
    TRACKING("tracking"),
    EXPERIMENTS("experiments"),
    RECOMMENDATIONS("recommendations"),
    IN_APP_GEN_UI("inAppGenUi"),
    STUDIO_PAIRING("studioPairing");

    companion object {
        @JvmStatic
        fun fromWireName(raw: String?): CypienRemoteModule? = when (raw?.trim()) {
            "tracking" -> TRACKING
            "experiments" -> EXPERIMENTS
            "recommendations" -> RECOMMENDATIONS
            "inAppGenUi", "in_app_gen_ui" -> IN_APP_GEN_UI
            "studioPairing", "studio_pairing" -> STUDIO_PAIRING
            else -> null
        }
    }
}

/**
 * Per-module feature toggles from `remoteConfig.modules`. All default to `true`.
 */
data class CypienRemoteModulesConfig(
    val tracking: Boolean = true,
    val experiments: Boolean = true,
    val recommendations: Boolean = true,
    val inAppGenUi: Boolean = true,
    val studioPairing: Boolean = true
) {
    fun isEnabled(module: CypienRemoteModule): Boolean = when (module) {
        CypienRemoteModule.TRACKING -> tracking
        CypienRemoteModule.EXPERIMENTS -> experiments
        CypienRemoteModule.RECOMMENDATIONS -> recommendations
        CypienRemoteModule.IN_APP_GEN_UI -> inAppGenUi
        CypienRemoteModule.STUDIO_PAIRING -> studioPairing
    }

    fun toMap(): Map<String, Boolean> = mapOf(
        "tracking" to tracking,
        "experiments" to experiments,
        "recommendations" to recommendations,
        "inAppGenUi" to inAppGenUi,
        "studioPairing" to studioPairing
    )
}

/**
 * Remote kill-switch, per-module toggles, version blocking, dynamic batching/sampling,
 * remote debug mode, and OTA WebView bridge override delivered by `GET /sdk/v1/config`.
 */
data class CypienRemoteConfig(
    val sdkEnabled: Boolean = true,
    val effectiveEnabled: Boolean = true,
    val modules: CypienRemoteModulesConfig = CypienRemoteModulesConfig(),
    val disabledSdkVersions: List<String> = emptyList(),
    val disabledAppVersions: List<String> = emptyList(),
    val flushIntervalSec: Double = 15.0,
    val maxBatchSize: Int = 50,
    val sampleRate: Double = 1.0,
    val inAppCooldownSec: Double = 0.0,
    val debugDeviceIds: List<String> = emptyList(),
    val webViewBridgeOverrideJs: String? = null
) {
    val effectiveFlushIntervalSec: Double = if (flushIntervalSec > 0.0) flushIntervalSec else 15.0
    val effectiveMaxBatchSize: Int = if (maxBatchSize > 0) maxBatchSize else 50
    val effectiveSampleRate: Double = sampleRate.coerceIn(0.0, 1.0)
    val effectiveInAppCooldownSec: Double = inAppCooldownSec.coerceAtLeast(0.0)
    val effectiveWebViewBridgeOverrideJs: String? = webViewBridgeOverrideJs?.trim()?.takeIf { it.isNotEmpty() }

    /** Global kill-switch and version-blocking check. */
    fun isSdkEnabled(sdkVersion: String, appVersion: String): Boolean {
        if (!sdkEnabled || !effectiveEnabled) return false
        if (sdkVersion.isNotEmpty() && disabledSdkVersions.contains(sdkVersion)) return false
        if (appVersion.isNotEmpty() && disabledAppVersions.contains(appVersion)) return false
        return true
    }

    /** Per-module gate — requires the global SDK kill-switch and version checks to pass as well. */
    fun isModuleEnabled(module: CypienRemoteModule, sdkVersion: String, appVersion: String): Boolean {
        if (!isSdkEnabled(sdkVersion, appVersion)) return false
        return modules.isEnabled(module)
    }

    /** Returns `true` when [deviceId] is whitelisted for remote verbose debug logging. */
    fun isRemoteDebugEnabled(deviceId: String?): Boolean {
        if (deviceId.isNullOrEmpty()) return false
        return debugDeviceIds.contains(deviceId)
    }

    /** Deterministic sampling decision by visitor/session ID using MurmurHash3. */
    fun shouldSample(identifier: String): Boolean {
        if (effectiveSampleRate >= 1.0) return true
        if (effectiveSampleRate <= 0.0) return false
        if (identifier.isEmpty()) return false
        val hash = MurmurHash3.hash32Utf8("cypien_sample:$identifier")
        val normalized = (hash % 10_000L).toDouble() / 10_000.0
        return normalized < effectiveSampleRate
    }

    fun toMap(): Map<String, Any?> = buildMap {
        put("sdkEnabled", sdkEnabled)
        put("effectiveEnabled", effectiveEnabled)
        put("modules", modules.toMap())
        put("disabledSdkVersions", disabledSdkVersions)
        put("disabledAppVersions", disabledAppVersions)
        put("flushIntervalSec", effectiveFlushIntervalSec)
        put("maxBatchSize", effectiveMaxBatchSize)
        put("sampleRate", effectiveSampleRate)
        put("inAppCooldownSec", effectiveInAppCooldownSec)
        put("debugDeviceIds", debugDeviceIds)
        effectiveWebViewBridgeOverrideJs?.let { put("webViewBridgeOverrideJs", it) }
    }
}
