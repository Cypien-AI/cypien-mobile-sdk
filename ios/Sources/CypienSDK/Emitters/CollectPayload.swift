import Foundation

/// GA4-style event payload sent to `POST /script/collect`.
/// Wire format mirrors `CollectEvent` in `cypien-cro-client-script/src/trackers/collectTracker.ts`.
internal struct CollectEvent: Codable {
    let eventId: String
    let name: String
    let timestampMicros: String
    let params: [String: CollectValue]
    let userProperties: [String: CollectValue]?
}

/// Batch envelope POSTed to `/script/collect`. Backend DTO: `CollectBatchDto`.
internal struct CollectBatch: Codable {
    let workspaceId: Int
    let clientId: String
    let userId: String?
    let events: [CollectEvent]
}

/// Type-erased Codable for heterogeneous JSON values inside `params` / `userProperties`.
/// Supports: null, Bool, Int, Double, String, [CollectValue], [String: CollectValue].
/// Non-serializable values become `null`.
internal enum CollectValue: Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([CollectValue])
    case object([String: CollectValue])

    init(_ value: Any?) {
        guard let value = value else { self = .null; return }
        if value is NSNull { self = .null; return }

        // NSNumber bridges Bool, Int, Double — disambiguate via CFNumber type
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue); return
            }
            let t = CFNumberGetType(n)
            switch t {
            case .floatType, .float32Type, .float64Type, .doubleType, .cgFloatType:
                self = .double(n.doubleValue); return
            default:
                self = .int(n.int64Value); return
            }
        }

        switch value {
        case let v as Bool:    self = .bool(v)
        case let v as Int:     self = .int(Int64(v))
        case let v as Int64:   self = .int(v)
        case let v as Double:  self = .double(v)
        case let v as Float:   self = .double(Double(v))
        case let v as String:  self = .string(v)
        case let v as [Any]:   self = .array(v.map { CollectValue($0) })
        case let v as [String: Any]: self = .object(v.mapValues { CollectValue($0) })
        case let v as CollectValue: self = v
        default:
            if let cs = value as? CustomStringConvertible {
                self = .string(cs.description)
            } else {
                self = .null
            }
        }
    }

    // MARK: - Encode

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null:           try c.encodeNil()
        case .bool(let v):    try c.encode(v)
        case .int(let v):     try c.encode(v)
        case .double(let v):  try c.encode(v)
        case .string(let v):  try c.encode(v)
        case .array(let v):   try c.encode(v)
        case .object(let v):  try c.encode(v)
        }
    }

    // MARK: - Decode

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let v = try? c.decode(Bool.self)   { self = .bool(v); return }
        if let v = try? c.decode(Int64.self)  { self = .int(v); return }
        if let v = try? c.decode(Double.self) { self = .double(v); return }
        if let v = try? c.decode(String.self) { self = .string(v); return }
        if let v = try? c.decode([CollectValue].self) { self = .array(v); return }
        if let v = try? c.decode([String: CollectValue].self) { self = .object(v); return }
        self = .null
    }
}

internal extension Dictionary where Key == String, Value == Any {
    func toCollectValue() -> [String: CollectValue] {
        mapValues { CollectValue($0) }
    }
}
