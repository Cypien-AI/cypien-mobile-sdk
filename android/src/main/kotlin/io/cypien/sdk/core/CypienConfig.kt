package io.cypien.sdk.core

import java.net.URL

/**
 * SDK environment — determines which backend endpoints are used.
 * Mobile always fetches config at runtime (unlike web's build-time prebuild).
 */
enum class CypienEnvironment(val baseURL: String) {
    /** Production — https://gateway.cypien.ai */
    PRODUCTION("https://gateway.cypien.ai");

    val trackURL: URL get() = URL("$baseURL/sdk/v1/collect")
}

/**
 * Root configuration passed to [CypienSDK.initialize].
 *
 * Minimal setup — only [workspaceId] and [apiKey] are required.
 * All workspace rules (pages, conversion, content, A/B tests, overrides, triggers)
 * are fetched from the backend automatically at runtime — no app update needed.
 *
 * This mirrors the web's `prebuild.script.service.ts` approach but at runtime:
 * - Web: Core builds `SCRIPT_CONSTANTS` and bakes it into a JS bundle per workspace
 * - Mobile: SDK fetches the same data via API on every app launch (stale-while-revalidate)
 *
 * Usage:
 * ```kotlin
 * CypienSDK.initialize(application, CypienConfig(
 *     workspaceId = "5",
 *     apiKey = "cyp_a1b2c3d4..."
 * ))
 * ```
 */
data class CypienConfig(
    /** Workspace identifier — same as `id` in web's SCRIPT_CONSTANTS. */
    val workspaceId: String,

    /** API key — optional, not enforced yet. Will be used in a future security phase. */
    val apiKey: String = "",

    /** Backend environment. Default: PRODUCTION. Developer doesn't need to enter a URL. */
    val environment: CypienEnvironment = CypienEnvironment.PRODUCTION,

    /** Endpoint URL — derived from environment. Can be overridden for custom/local setups. */
    val endpointURL: URL = environment.trackURL,

    /**
     * Optional separate base URL for workspace settings (mobile-settings endpoint).
     * When set, the SDK fetches WorkspaceSettings from this URL instead of deriving
     * it from endpointURL. Useful when the settings API is on a different host
     * than the event tracking endpoint.
     */
    val workspaceBaseURL: URL? = null,

    /** Pre-loaded workspace settings. Pass null (default) to fetch from backend automatically. */
    val workspaceSettings: CypienWorkspaceSettings? = null,

    /** Print SDK logs to Logcat. Default: false */
    val debugMode: Boolean = false,

    /** Periodic emit interval in seconds. Default: 15 */
    val emitInterval: Long = 15L,

    /** Enable network request interception. Default: false */
    val autoInterceptNetwork: Boolean = false,

    /** Require OS location permission before any telemetry starts. Default: false */
    val requireLocationPermissionForTracking: Boolean = false,

    /** Geofence slots allocated by the host app to Cypien. Zero disables Android geofencing. */
    val maxCypienGeofences: Int = 0
) {
    /** Backwards-compatible constructor with explicit endpointURL (String). */
    constructor(
        workspaceId: String,
        apiKey: String,
        endpointURL: String,
        workspaceSettings: CypienWorkspaceSettings? = null,
        debugMode: Boolean = false,
        emitInterval: Long = 15L,
        autoInterceptNetwork: Boolean = false,
        requireLocationPermissionForTracking: Boolean = false,
        maxCypienGeofences: Int = 0
    ) : this(
        workspaceId = workspaceId,
        apiKey = apiKey,
        environment = CypienEnvironment.PRODUCTION,
        endpointURL = URL(endpointURL),
        workspaceSettings = workspaceSettings,
        debugMode = debugMode,
        emitInterval = emitInterval,
        autoInterceptNetwork = autoInterceptNetwork,
        requireLocationPermissionForTracking = requireLocationPermissionForTracking,
        maxCypienGeofences = maxCypienGeofences
    )

    /** Returns a copy with the given settings applied (used internally after remote fetch). */
    internal fun resolved(with: CypienWorkspaceSettings) = copy(workspaceSettings = with)

    /**
     * Java-friendly fluent builder for [CypienConfig].
     *
     * ```java
     * CypienConfig config = new CypienConfig.Builder(66, "cyp_sdk_...")
     *     .setDebugMode(BuildConfig.DEBUG)
     *     .build();
     * ```
     */
    class Builder(
        private val workspaceId: String,
        private val apiKey: String = ""
    ) {
        constructor(workspaceId: Int, apiKey: String) : this(workspaceId.toString(), apiKey)

        private var environment: CypienEnvironment = CypienEnvironment.PRODUCTION
        private var endpointURL: URL? = null
        private var workspaceBaseURL: URL? = null
        private var workspaceSettings: CypienWorkspaceSettings? = null
        private var debugMode: Boolean = false
        private var emitInterval: Long = 15L
        private var autoInterceptNetwork: Boolean = false
        private var requireLocationPermissionForTracking: Boolean = false
        private var maxCypienGeofences: Int = 0

        fun setEnvironment(environment: CypienEnvironment): Builder = apply { this.environment = environment }
        fun setEndpointURL(url: String): Builder = apply { this.endpointURL = URL(url) }
        fun setEndpointURL(url: URL): Builder = apply { this.endpointURL = url }
        fun setWorkspaceBaseURL(url: String): Builder = apply { this.workspaceBaseURL = URL(url) }
        fun setWorkspaceBaseURL(url: URL): Builder = apply { this.workspaceBaseURL = url }
        fun setWorkspaceSettings(settings: CypienWorkspaceSettings?): Builder = apply { this.workspaceSettings = settings }
        fun setDebugMode(enabled: Boolean): Builder = apply { this.debugMode = enabled }
        fun setEmitInterval(seconds: Long): Builder = apply { this.emitInterval = seconds }
        fun setAutoInterceptNetwork(enabled: Boolean): Builder = apply { this.autoInterceptNetwork = enabled }
        fun setRequireLocationPermissionForTracking(required: Boolean): Builder = apply {
            this.requireLocationPermissionForTracking = required
        }
        fun setMaxCypienGeofences(count: Int): Builder = apply { this.maxCypienGeofences = count }

        fun build(): CypienConfig = CypienConfig(
            workspaceId = workspaceId,
            apiKey = apiKey,
            environment = environment,
            endpointURL = endpointURL ?: environment.trackURL,
            workspaceBaseURL = workspaceBaseURL,
            workspaceSettings = workspaceSettings,
            debugMode = debugMode,
            emitInterval = emitInterval,
            autoInterceptNetwork = autoInterceptNetwork,
            requireLocationPermissionForTracking = requireLocationPermissionForTracking,
            maxCypienGeofences = maxCypienGeofences
        )
    }
}
