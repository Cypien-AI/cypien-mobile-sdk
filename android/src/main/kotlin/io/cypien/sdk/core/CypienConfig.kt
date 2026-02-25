package io.cypien.sdk.core

import java.net.URL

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

    /** Endpoint that receives emitted payloads */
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
    val autoInterceptNetwork: Boolean = false
) {
    /** Returns a copy with the given settings applied (used internally after remote fetch). */
    internal fun resolved(with: CypienWorkspaceSettings) = copy(workspaceSettings = with)
}
