package io.cypien.sdk.core

/**
 * Single Abstract Method (SAM) callback interface for Java-friendly async SDK calls.
 *
 * ```java
 * Cypien.getCurrentInterest(interest -> {
 *     // handle result
 * });
 * ```
 */
fun interface CypienCallback<T> {
    fun onResult(result: T)
}
