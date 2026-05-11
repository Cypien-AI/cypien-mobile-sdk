package io.cypien.sdk.emitters

/**
 * PII redaction for collect event params.
 * Mirrors web `CollectTracker.sanitize` (email regex, phone pattern, PII key list).
 * Android counterpart of iOS `CollectParamSanitizer.swift`.
 */
internal object CollectParamSanitizer {

    private const val MAX_DEPTH = 5
    private const val REDACTED = "[REDACTED]"

    private val piiKeys = setOf(
        "email", "e_mail", "mail", "user_email",
        "phone", "phone_number", "tel", "telephone", "mobile", "msisdn",
        "password", "pass", "pwd", "secret", "token", "api_key", "apikey",
        "credit_card", "card_number", "cvv", "cvc",
        "ssn", "tc_no", "tckn", "iban", "passport",
        "first_name", "last_name", "full_name", "fullname", "name"
    )

    private val emailRegex = Regex("[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}", RegexOption.IGNORE_CASE)

    // Phone-like sequences: optional +country, optional (area), 7+ digits with allowed separators
    private val phoneRegex = Regex("(?:\\+?\\d{1,3}[\\s.\\-]?)?(?:\\(?\\d{2,4}\\)?[\\s.\\-]?)?\\d{3,4}[\\s.\\-]?\\d{3,4}")

    fun sanitize(params: Map<String, Any?>): Map<String, Any?> = sanitizeDict(params, 0)

    @Suppress("UNCHECKED_CAST")
    private fun sanitizeDict(dict: Map<String, Any?>, depth: Int): Map<String, Any?> {
        if (depth >= MAX_DEPTH) return emptyMap()
        val out = HashMap<String, Any?>(dict.size)
        for ((k, v) in dict) {
            val lower = k.lowercase()
            if (piiKeys.contains(lower)) {
                out[k] = REDACTED
                continue
            }
            out[k] = sanitizeValue(v, depth + 1)
        }
        return out
    }

    @Suppress("UNCHECKED_CAST")
    private fun sanitizeValue(value: Any?, depth: Int): Any? {
        if (depth >= MAX_DEPTH) return value
        return when (value) {
            is String       -> maskString(value)
            is List<*>      -> value.map { sanitizeValue(it, depth + 1) }
            is Map<*, *>    -> sanitizeDict(value as Map<String, Any?>, depth + 1)
            else            -> value
        }
    }

    private fun maskString(s: String): String {
        if (s.isEmpty()) return s
        var out = emailRegex.replace(s, REDACTED)
        // Only apply phone mask to short strings with enough digits — avoid mangling URLs / IDs
        if (out.length <= 32) {
            val digitCount = out.count { it.isDigit() }
            if (digitCount >= 7) {
                out = phoneRegex.replace(out, REDACTED)
            }
        }
        return out
    }
}
