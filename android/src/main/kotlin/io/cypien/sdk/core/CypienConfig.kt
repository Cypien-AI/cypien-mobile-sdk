package io.cypien.sdk.core

import java.net.URL

/**
 * Event emission mode — controls where Cypien SDK sends events.
 *
 * - [DUAL]: Send to both Firebase GA4 and Cypien backend (default, safest)
 * - [GA4_ONLY]: Send only to Firebase GA4, skip backend HTTP calls.
 *   Falls back to [BACKEND_ONLY] if Firebase is not available at runtime.
 * - [BACKEND_ONLY]: Send only to Cypien backend, skip Firebase GA4.
 */
enum class EmitMode {
    DUAL,
    GA4_ONLY,
    BACKEND_ONLY
}

/**
 * Root configuration passed to [CypienSDK.initialize].
 * Android equivalent of iOS `CypienConfig`.
 * Requires [android.content.Context] at initialize time — stored internally.
 */
data class CypienConfig(
    /** Workspace identifier */
    val workspaceId: String,

    /** API key for authenticating emit requests */
    val apiKey: String,

    /** Endpoint that receives emitted payloads.
     *  Also used to fetch workspace settings (screen rules, conversion rules).
     *  Required even in GA4_ONLY mode for settings fetch. */
    val endpointURL: URL,

    /** Screen/conversion rules — client-side processed.
     *  Pass `null` to have the SDK fetch settings from the backend automatically.
     *  Cached settings from the previous launch are used immediately while a fresh
     *  fetch runs in the background (stale-while-revalidate). */
    val workspaceSettings: CypienWorkspaceSettings? = null,

    /** Print SDK logs to Logcat. Default: false */
    val debugMode: Boolean = false,

    /** Periodic emit interval in seconds. Default: 15 */
    val emitInterval: Long = 15L,

    /** Enable network request interception. Default: false */
    val autoInterceptNetwork: Boolean = false,

    /** Event emission mode. Default: DUAL (both GA4 + backend).
     *  - DUAL: Send to both Firebase GA4 and Cypien backend
     *  - GA4_ONLY: Send only to Firebase GA4 (falls back to BACKEND_ONLY if Firebase unavailable)
     *  - BACKEND_ONLY: Send only to Cypien backend */
    val emitMode: EmitMode = EmitMode.DUAL
) {
    /** Returns a copy with the given settings applied (used internally after remote fetch). */
    internal fun resolved(with: CypienWorkspaceSettings) = copy(workspaceSettings = with)
}
