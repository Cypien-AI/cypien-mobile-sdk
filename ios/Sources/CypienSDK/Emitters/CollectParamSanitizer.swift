import Foundation

/// PII redaction for collect event params.
/// Mirrors web `CollectTracker.sanitize` (email regex, phone pattern, PII key list).
internal enum CollectParamSanitizer {

    private static let maxDepth = 5
    private static let redacted = "[REDACTED]"

    private static let piiKeys: Set<String> = [
        "email", "e_mail", "mail", "user_email",
        "phone", "phone_number", "tel", "telephone", "mobile", "msisdn",
        "password", "pass", "pwd", "secret", "token", "api_key", "apikey",
        "credit_card", "card_number", "cvv", "cvc",
        "ssn", "tc_no", "tckn", "iban", "passport",
        "first_name", "last_name", "full_name", "fullname", "name"
    ]

    private static let emailRegex: NSRegularExpression? = {
        try? NSRegularExpression(
            pattern: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            options: [.caseInsensitive]
        )
    }()

    private static let phoneRegex: NSRegularExpression? = {
        try? NSRegularExpression(
            pattern: #"(?:\+?\d{1,3}[\s.-]?)?(?:\(?\d{2,4}\)?[\s.-]?)?\d{3,4}[\s.-]?\d{3,4}"#,
            options: []
        )
    }()

    /// Returns a copy of `params` with PII keys redacted and value strings PII-masked.
    static func sanitize(_ params: [String: Any]) -> [String: Any] {
        return sanitizeDict(params, depth: 0)
    }

    private static func sanitizeDict(_ dict: [String: Any], depth: Int) -> [String: Any] {
        guard depth < maxDepth else { return [:] }
        var out: [String: Any] = [:]
        for (k, v) in dict {
            let lower = k.lowercased()
            if piiKeys.contains(lower) {
                out[k] = redacted
                continue
            }
            out[k] = sanitizeValue(v, depth: depth + 1)
        }
        return out
    }

    private static func sanitizeValue(_ value: Any, depth: Int) -> Any {
        if depth >= maxDepth { return value }
        switch value {
        case let s as String:
            return maskString(s)
        case let arr as [Any]:
            return arr.map { sanitizeValue($0, depth: depth + 1) }
        case let d as [String: Any]:
            return sanitizeDict(d, depth: depth + 1)
        default:
            return value
        }
    }

    private static func maskString(_ s: String) -> String {
        if s.isEmpty { return s }
        var out = s
        if let r = emailRegex {
            let range = NSRange(out.startIndex..., in: out)
            out = r.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: redacted)
        }
        // Only mask phone-like sequences when string is short — avoid mangling URLs / IDs.
        if out.count <= 32, let r = phoneRegex {
            let range = NSRange(out.startIndex..., in: out)
            // Require at least 7 consecutive digits to consider phone-like
            let digitCount = out.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count
            if digitCount >= 7 {
                out = r.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: redacted)
            }
        }
        return out
    }
}
