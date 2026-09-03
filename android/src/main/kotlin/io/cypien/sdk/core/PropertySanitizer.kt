package io.cypien.sdk.core

/** Keeps public event properties JSON-safe and removes common secrets before persistence. */
internal object PropertySanitizer {
    private const val MAX_DEPTH = 10
    private const val MAX_STRING_LENGTH = 10_000
    private const val MAX_ARRAY_LENGTH = 1_000
    private val sensitiveKey = Regex(
        "(^|[_-])(password|passwd|passcode|secret|token|access[_-]?token|refresh[_-]?token|api[_-]?key|authorization|cookie|set[_-]?cookie|cvv|cvc|ssn|iban|card[_-]?(number|security[_-]?code))([_-]|$)",
        RegexOption.IGNORE_CASE
    )
    private val sensitiveFragments = listOf(
        "password", "passwd", "passcode", "secret", "token", "accesstoken",
        "refreshtoken", "apikey", "authorization", "cookie", "setcookie",
        "cvv", "cvc", "ssn", "iban", "cardnumber", "cardsecuritycode"
    )

    fun sanitize(properties: Map<*, *>): Map<String, Any> = sanitizeMap(properties, 0)

    private fun sanitizeMap(input: Map<*, *>, depth: Int): Map<String, Any> {
        if (depth > MAX_DEPTH) return emptyMap()
        val result = linkedMapOf<String, Any>()
        input.entries.take(MAX_ARRAY_LENGTH).forEach { (key, value) ->
            val safeKey = key as? String ?: return@forEach
            val compactKey = safeKey.lowercase().filter { it.isLetterOrDigit() }
            if (safeKey.isEmpty() || sensitiveKey.containsMatchIn(safeKey) ||
                sensitiveFragments.any(compactKey::contains)) return@forEach
            sanitizeValue(value, depth + 1)?.let { result[safeKey] = it }
        }
        return result
    }

    private fun sanitizeValue(value: Any?, depth: Int): Any? {
        if (depth > MAX_DEPTH || value == null) return null
        return when (value) {
            is Boolean -> value
            is String -> value.take(MAX_STRING_LENGTH)
            is Int, is Long, is Short, is Byte -> value
            is Float -> value.takeIf { it.isFinite() }
            is Double -> value.takeIf { it.isFinite() }
            is Map<*, *> -> sanitizeMap(value, depth)
            is Iterable<*> -> value.take(MAX_ARRAY_LENGTH).mapNotNull { sanitizeValue(it, depth + 1) }
            else -> null
        }
    }
}
