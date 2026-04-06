package io.cypien.sdk.content

import java.net.URL

/**
 * Result of a content fetch operation.
 * Delivered via callback to the developer.
 */
sealed class CypienContentResult {
    /** Text content (description — typically markdown-formatted) */
    data class Description(val text: String) : CypienContentResult()

    /** Image content with optional click-through link */
    data class Image(val url: URL, val link: URL? = null) : CypienContentResult()

    /** No content available for this slot */
    object Empty : CypienContentResult()

    /** Fetch failed */
    data class Error(val message: String) : CypienContentResult()
}
