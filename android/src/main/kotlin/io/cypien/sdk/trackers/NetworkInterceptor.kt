package io.cypien.sdk.trackers

import io.cypien.sdk.core.CypienSDK

/**
 * Intercepts OkHttp requests for network pattern matching.
 * Android mirror of iOS `NetworkInterceptor.swift` (URLProtocol).
 *
 * Usage — add to OkHttpClient builder when autoInterceptNetwork = true:
 * ```kotlin
 * OkHttpClient.Builder()
 *     .addInterceptor(NetworkInterceptor.okHttpInterceptor())
 *     .build()
 * ```
 * Opt-in only — NetworkInterceptor.register() is called by CypienSDK.initialize()
 * if config.autoInterceptNetwork = true, but the app must provide its OkHttpClient.
 */
object NetworkInterceptor {

    @Volatile private var isRegistered = false

    fun register() { isRegistered = true }
    fun unregister() { isRegistered = false }

    /**
     * Returns an OkHttp Interceptor that checks URLs against workspace network rules.
     * Add this to your OkHttpClient when autoInterceptNetwork = true.
     */
    fun okHttpInterceptor(): okhttp3.Interceptor = okhttp3.Interceptor { chain ->
        val request = chain.request()
        if (isRegistered) {
            CypienSDK.screenManager?.checkNetworkPattern(request.url.toString())
        }
        chain.proceed(request)
    }
}
