import Foundation

/// Persistent FIFO for events waiting on the Collect V3 response.
internal final class DurableEventQueue {
    static let maxEvents = 10_000
    static let maxBytes = 10 * 1024 * 1024
    static let maxAge: TimeInterval = 7 * 24 * 60 * 60

    private struct Entry {
        let queuedAt: Date
        let event: [String: Any]
    }

    private let storage: UserDefaultsStorage
    private let now: () -> Date
    private let lock = NSLock()
    private let storageKey = "cypien_collect_v3_event_queue"
    private var entries: [Entry]

    private(set) var evictionCount = 0

    init(storage: UserDefaultsStorage, now: @escaping () -> Date = Date.init) {
        self.storage = storage
        self.now = now
        self.entries = Self.load(storage: storage, key: storageKey)
        lock.lock()
        pruneLocked()
        enforceLimitsLocked()
        persistLocked()
        lock.unlock()
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        persistLocked()
        return entries.count
    }

    var events: [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        persistLocked()
        return entries.map(\.event)
    }

    /// Appends in arrival order and evicts the oldest entries deterministically.
    @discardableResult
    func append(_ events: [[String: Any]]) -> Int {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        let timestamp = now()
        entries.append(contentsOf: events.map { Entry(queuedAt: timestamp, event: $0) })
        let before = evictionCount
        enforceLimitsLocked()
        persistLocked()
        return evictionCount - before
    }

    func batch(
        maxEvents: Int = 50,
        maxBytes: Int = 256 * 1024,
        bodyBytes: ([[String: Any]]) -> Int?
    ) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        pruneLocked()
        var result: [[String: Any]] = []
        for entry in entries {
            guard result.count < maxEvents else { break }
            let candidate = result + [entry.event]
            guard let bytes = bodyBytes(candidate), bytes <= maxBytes else { break }
            result = candidate
        }
        return result
    }

    func remove(events: [[String: Any]]) {
        let keys = Set(events.map(Self.key(for:)))
        lock.lock(); defer { lock.unlock() }
        entries.removeAll { keys.contains(Self.key(for: $0.event)) }
        persistLocked()
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        entries.removeAll()
        storage.remove(key: storageKey)
    }

    static func key(for event: [String: Any]) -> String {
        "\(event["event_id"] as? String ?? "")|\(event["occurred_at"] as? String ?? "")"
    }

    private func pruneLocked() {
        let cutoff = now().addingTimeInterval(-Self.maxAge)
        let originalCount = entries.count
        entries.removeAll { $0.queuedAt <= cutoff }
        evictionCount += originalCount - entries.count
    }

    private func enforceLimitsLocked() {
        while entries.count > Self.maxEvents || encodedDataLocked().count > Self.maxBytes {
            guard !entries.isEmpty else { break }
            entries.removeFirst()
            evictionCount += 1
        }
    }

    private func persistLocked() {
        guard let data = encodedDataLockedOrNil() else { return }
        storage.setData(key: storageKey, value: data)
    }

    private func encodedDataLockedOrNil() -> Data? {
        try? JSONSerialization.data(withJSONObject: entries.map {
            ["queued_at": $0.queuedAt.timeIntervalSince1970, "event": $0.event]
        })
    }

    private func encodedDataLocked() -> Data {
        encodedDataLockedOrNil() ?? Data()
    }

    private static func load(storage: UserDefaultsStorage, key: String) -> [Entry] {
        guard
            let data = storage.getData(key: key),
            let raw = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }

        return raw.compactMap { item in
            guard
                let queuedAt = item["queued_at"] as? TimeInterval,
                let event = item["event"] as? [String: Any]
            else { return nil }
            return Entry(queuedAt: Date(timeIntervalSince1970: queuedAt), event: event)
        }
    }
}
