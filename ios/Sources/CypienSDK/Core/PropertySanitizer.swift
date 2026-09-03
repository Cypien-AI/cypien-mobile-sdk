import Foundation

/// Keeps public event properties JSON-safe, bounded, and free of common secrets.
enum PropertySanitizer {
    private static let maxDepth = 10
    private static let maxStringLength = 10_000
    private static let maxArrayLength = 1_000
    private static let sensitiveNames = [
        "password", "passwd", "passcode", "secret", "token", "accesstoken",
        "refreshtoken", "apikey", "authorization", "cookie", "setcookie",
        "cvv", "cvc", "ssn", "iban", "cardnumber", "cardsecuritycode"
    ]

    static func sanitize(_ properties: [String: Any]) -> [String: Any] {
        sanitizeDictionary(properties, depth: 0)
    }

    private static func sanitizeDictionary(_ input: [String: Any], depth: Int) -> [String: Any] {
        guard depth <= maxDepth else { return [:] }
        var result: [String: Any] = [:]
        for (key, value) in input.prefix(maxArrayLength) {
            let compact = key.lowercased().filter { $0.isLetter || $0.isNumber }
            if compact.isEmpty || sensitiveNames.contains(where: compact.contains) { continue }
            if let safe = sanitizeValue(value, depth: depth + 1) { result[key] = safe }
        }
        return result
    }

    private static func sanitizeValue(_ value: Any, depth: Int) -> Any? {
        guard depth <= maxDepth else { return nil }
        if let string = value as? String { return String(string.prefix(maxStringLength)) }
        if value is Bool { return value }
        if let number = value as? NSNumber { return number.doubleValue.isFinite ? number : nil }
        if let dictionary = value as? [String: Any] {
            return sanitizeDictionary(dictionary, depth: depth)
        }
        if let array = value as? [Any] {
            return array.prefix(maxArrayLength).compactMap { sanitizeValue($0, depth: depth + 1) }
        }
        return nil
    }
}
