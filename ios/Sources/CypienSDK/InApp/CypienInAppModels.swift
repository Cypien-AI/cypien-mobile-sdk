import Foundation
import CoreGraphics

// MARK: - Presentation Mode

/// Supported GenUI in-app presentation modes.
public enum CypienInAppPresentation: String, Codable, CaseIterable, Equatable {
    case popup
    case bottomSheet = "bottom_sheet"
    case banner
    case toast
    case inlineSlot = "inline_slot"

    public init?(rawString: String) {
        let normalized = rawString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "-", with: "_")
        switch normalized {
        case "popup", "modal", "dialog":
            self = .popup
        case "bottom_sheet", "bottomsheet", "sheet":
            self = .bottomSheet
        case "banner", "top_banner":
            self = .banner
        case "toast", "snackbar":
            self = .toast
        case "inline_slot", "inlineslot", "inline", "slot":
            self = .inlineSlot
        default:
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let parsed = CypienInAppPresentation(rawString: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown CypienInAppPresentation value: \(raw)"
            )
        }
        self = parsed
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

// MARK: - In-App Message Model

/// A GenUI in-app message served by `/sdk/v1/in-app/manifest` or pushed live from Studio.
public struct CypienInAppMessage: Codable, Equatable, Identifiable {
    public var id: String { layerUid }

    public let layerUid: String
    public let name: String
    public let presentation: CypienInAppPresentation
    public let html: String
    public let slotKey: String?
    public let screenPattern: String?
    public let maxShowCount: Int?
    public let cooldownHours: Double?

    public init(
        layerUid: String,
        name: String,
        presentation: CypienInAppPresentation,
        html: String,
        slotKey: String? = nil,
        screenPattern: String? = nil,
        maxShowCount: Int? = nil,
        cooldownHours: Double? = nil
    ) {
        self.layerUid = layerUid
        self.name = name
        self.presentation = presentation
        self.html = html
        self.slotKey = slotKey
        self.screenPattern = screenPattern
        self.maxShowCount = maxShowCount
        self.cooldownHours = cooldownHours
    }

    private enum CodingKeys: String, CodingKey {
        case layerUid
        case layerUidSnake = "layer_uid"
        case uid
        case id
        case name
        case title
        case presentation
        case presentationMode = "presentation_mode"
        case html
        case slotKey
        case slotKeySnake = "slot_key"
        case screenPattern
        case screenPatternSnake = "screen_pattern"
        case maxShowCount
        case maxShowCountSnake = "max_show_count"
        case cooldownHours
        case cooldownHoursSnake = "cooldown_hours"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedUid = try c.decodeIfPresent(String.self, forKey: .layerUid)
            ?? (try c.decodeIfPresent(String.self, forKey: .layerUidSnake))
            ?? (try c.decodeIfPresent(String.self, forKey: .uid))
            ?? (try c.decodeIfPresent(String.self, forKey: .id))
            ?? UUID().uuidString
        self.layerUid = decodedUid
        self.name = try c.decodeIfPresent(String.self, forKey: .name)
            ?? (try c.decodeIfPresent(String.self, forKey: .title))
            ?? decodedUid
        self.presentation = try c.decodeIfPresent(CypienInAppPresentation.self, forKey: .presentation)
            ?? (try c.decodeIfPresent(CypienInAppPresentation.self, forKey: .presentationMode))
            ?? .popup
        self.html = try c.decodeIfPresent(String.self, forKey: .html) ?? ""
        self.slotKey = try c.decodeIfPresent(String.self, forKey: .slotKey)
            ?? (try c.decodeIfPresent(String.self, forKey: .slotKeySnake))
        self.screenPattern = try c.decodeIfPresent(String.self, forKey: .screenPattern)
            ?? (try c.decodeIfPresent(String.self, forKey: .screenPatternSnake))
        self.maxShowCount = try c.decodeIfPresent(Int.self, forKey: .maxShowCount)
            ?? (try c.decodeIfPresent(Int.self, forKey: .maxShowCountSnake))
        self.cooldownHours = try c.decodeIfPresent(Double.self, forKey: .cooldownHours)
            ?? (try c.decodeIfPresent(Double.self, forKey: .cooldownHoursSnake))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(layerUid, forKey: .layerUid)
        try c.encode(name, forKey: .name)
        try c.encode(presentation, forKey: .presentation)
        try c.encode(html, forKey: .html)
        try c.encodeIfPresent(slotKey, forKey: .slotKey)
        try c.encodeIfPresent(screenPattern, forKey: .screenPattern)
        try c.encodeIfPresent(maxShowCount, forKey: .maxShowCount)
        try c.encodeIfPresent(cooldownHours, forKey: .cooldownHours)
    }

    /// Evaluates whether this message's `screenPattern` matches the given `screenName`.
    /// Empty, nil, or `*` matches all screens. Supports `*` wildcards.
    public func matchesScreen(_ screenName: String) -> Bool {
        guard let rawPattern = screenPattern?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPattern.isEmpty,
              rawPattern != "*" else {
            return true
        }
        if rawPattern.caseInsensitiveCompare(screenName) == .orderedSame {
            return true
        }
        if rawPattern.contains("*") {
            let escaped = NSRegularExpression.escapedPattern(for: rawPattern)
                .replacingOccurrences(of: "\\*", with: ".*")
            if let regex = try? NSRegularExpression(pattern: "^\(escaped)$", options: [.caseInsensitive]) {
                let range = NSRange(screenName.startIndex..<screenName.endIndex, in: screenName)
                return regex.firstMatch(in: screenName, options: [], range: range) != nil
            }
        }
        return screenName.range(of: rawPattern, options: .caseInsensitive) != nil
    }
}

// MARK: - Manifest Envelope

public struct CypienInAppManifest: Codable, Equatable {
    public let messages: [CypienInAppMessage]

    public init(messages: [CypienInAppMessage] = []) {
        self.messages = messages
    }

    private struct DataPayload: Decodable {
        let messages: [CypienInAppMessage]?
        let layers: [CypienInAppMessage]?
        let items: [CypienInAppMessage]?
    }

    private enum CodingKeys: String, CodingKey {
        case data
        case messages
        case layers
        case items
    }

    public init(from decoder: Decoder) throws {
        if let direct = try? [CypienInAppMessage](from: decoder) {
            self.messages = direct
            return
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try? c.decodeIfPresent(DataPayload.self, forKey: .data) {
            self.messages = nested.messages ?? nested.layers ?? nested.items ?? []
            return
        }
        self.messages = try c.decodeIfPresent([CypienInAppMessage].self, forKey: .messages)
            ?? (try c.decodeIfPresent([CypienInAppMessage].self, forKey: .layers))
            ?? (try c.decodeIfPresent([CypienInAppMessage].self, forKey: .items))
            ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(messages, forKey: .messages)
    }
}

// MARK: - JS Bridge Message Parsing

/// Parsed message received from `window.cypienGenUi` via `WKScriptMessageHandler`.
public enum CypienGenUiBridgeEvent: Equatable {
    case close
    case action(type: String, value: String)
    case resize(height: CGFloat)

    /// Parses a `WKScriptMessage.body` (Dictionary or JSON String) into a typed bridge event.
    public static func parse(_ body: Any) -> CypienGenUiBridgeEvent? {
        let dict: [String: Any]
        if let d = body as? [String: Any] {
            dict = d
        } else if let s = body as? String,
                  let data = s.data(using: .utf8),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dict = d
        } else {
            return nil
        }

        let command = ((dict["command"] as? String) ?? (dict["method"] as? String) ?? (dict["event"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch command {
        case "close", "dismiss":
            return .close
        case "action":
            let actionType = (dict["type"] as? String ?? dict["actionType"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let value = (dict["value"] as? String)
                ?? (dict["actionValue"] as? String)
                ?? (dict["url"] as? String)
                ?? ""
            guard !actionType.isEmpty else { return nil }
            return .action(type: actionType, value: value)
        case "resize":
            if let num = dict["height"] as? NSNumber {
                let h = CGFloat(num.doubleValue)
                guard h.isFinite, h > 0 else { return nil }
                return .resize(height: h)
            }
            if let str = dict["height"] as? String, let d = Double(str), d.isFinite, d > 0 {
                return .resize(height: CGFloat(d))
            }
            return nil
        default:
            return nil
        }
    }
}

// MARK: - Frequency Cap Store

/// Persists per-layer impression counts and timestamps in the `io.cypien.sdk` suite.
public final class CypienInAppFrequencyStore {
    private static let keyPrefix = "cypien_inapp_freq_v1_"

    private struct Record: Codable {
        var showCount: Int
        var lastShownAt: TimeInterval
    }

    private let defaults: UserDefaults?
    private let now: () -> TimeInterval
    private let lock = NSLock()

    public init(
        defaults: UserDefaults? = UserDefaults(suiteName: "io.cypien.sdk"),
        now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.defaults = defaults
        self.now = now
    }

    /// Returns true if the message satisfies both `maxShowCount` and `cooldownHours`.
    public func canShow(_ message: CypienInAppMessage) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let record = loadRecordUnlocked(layerUid: message.layerUid) else {
            return true
        }

        if let maxCount = message.maxShowCount, maxCount > 0, record.showCount >= maxCount {
            return false
        }

        if let cooldownHours = message.cooldownHours, cooldownHours > 0 {
            let elapsed = now() - record.lastShownAt
            let requiredSeconds = cooldownHours * 3600.0
            if elapsed < requiredSeconds {
                return false
            }
        }

        return true
    }

    /// Increments the show count and updates `lastShownAt` for `layerUid`.
    public func recordImpression(layerUid: String) {
        lock.lock()
        defer { lock.unlock() }

        var record = loadRecordUnlocked(layerUid: layerUid) ?? Record(showCount: 0, lastShownAt: 0)
        record.showCount += 1
        record.lastShownAt = now()
        saveRecordUnlocked(record, layerUid: layerUid)
    }

    public func showCount(for layerUid: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return loadRecordUnlocked(layerUid: layerUid)?.showCount ?? 0
    }

    public func lastShownAt(for layerUid: String) -> TimeInterval? {
        lock.lock()
        defer { lock.unlock() }
        return loadRecordUnlocked(layerUid: layerUid)?.lastShownAt
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        guard let defaults = defaults else { return }
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(Self.keyPrefix) {
            defaults.removeObject(forKey: key)
        }
    }

    private func storageKey(for layerUid: String) -> String {
        Self.keyPrefix + layerUid
    }

    private func loadRecordUnlocked(layerUid: String) -> Record? {
        guard let data = defaults?.data(forKey: storageKey(for: layerUid)) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private func saveRecordUnlocked(_ record: Record, layerUid: String) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        defaults?.set(data, forKey: storageKey(for: layerUid))
    }
}
