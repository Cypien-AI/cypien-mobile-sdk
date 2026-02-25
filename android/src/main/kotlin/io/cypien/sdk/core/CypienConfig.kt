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

    /** All screen/conversion rules — client-side processed */
    val workspaceSettings: CypienWorkspaceSettings,

    /** Print SDK logs to Logcat. Default: false */
    val debugMode: Boolean = false,

    /** Periodic emit interval in seconds. Default: 15 */
    val emitInterval: Long = 15L,

    /** Enable network request interception. Default: false */
    val autoInterceptNetwork: Boolean = false
)
