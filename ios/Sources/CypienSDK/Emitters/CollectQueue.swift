import Foundation

/// Disk-backed FIFO queue for pending `CollectEvent`s.
///
/// Format: JSON-Lines file at `<Caches>/cypien_collect_queue.jsonl` — each line is a
/// JSON-encoded `CollectEvent`. Append-only on `append`; rewritten atomically only on
/// compaction (after a successful flush). Survives process kill so events are not lost.
internal final class CollectQueue {

    // MARK: - Config

    /// Maximum events retained on disk. Older events are dropped on overflow.
    private let maxEvents: Int

    // MARK: - State

    private let fileURL: URL
    private let lock = NSLock()
    private var memory: [CollectEvent] = []
    private let ioQueue = DispatchQueue(label: "io.cypien.sdk.collect.queue")

    // MARK: - Init

    init(maxEvents: Int = 5000) {
        self.maxEvents = maxEvents
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let sdkDir = dir.appendingPathComponent("cypien-sdk", isDirectory: true)
        try? FileManager.default.createDirectory(at: sdkDir, withIntermediateDirectories: true)
        self.fileURL = sdkDir.appendingPathComponent("cypien_collect_queue.jsonl")

        loadFromDisk()
    }

    // MARK: - Public

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return memory.count
    }

    /// Append an event to the queue (persisted immediately).
    func append(_ event: CollectEvent) {
        lock.lock()
        memory.append(event)
        // Drop oldest on overflow
        var droppedOverflow = 0
        while memory.count > maxEvents {
            memory.removeFirst()
            droppedOverflow += 1
        }
        let line = encodeLine(event)
        let needsRewrite = droppedOverflow > 0
        let snapshot = needsRewrite ? memory : nil
        lock.unlock()

        ioQueue.async { [weak self] in
            guard let self = self else { return }
            if let snapshot = snapshot {
                self.rewrite(snapshot)
            } else if let line = line {
                self.appendLine(line)
            }
        }

        if droppedOverflow > 0 {
            log("⚠️ Queue overflow — dropped \(droppedOverflow) oldest event(s)")
        }
    }

    /// Peek up to `max` events from the head of the queue without removing them.
    func peek(max: Int) -> [CollectEvent] {
        lock.lock(); defer { lock.unlock() }
        return Array(memory.prefix(max))
    }

    /// Remove a successfully-sent batch from the head of the queue.
    func ack(_ events: [CollectEvent]) {
        guard !events.isEmpty else { return }
        let ackedIds = Set(events.map { $0.eventId })
        lock.lock()
        memory.removeAll { ackedIds.contains($0.eventId) }
        let snapshot = memory
        lock.unlock()

        ioQueue.async { [weak self] in
            self?.rewrite(snapshot)
        }
    }

    // MARK: - Disk I/O

    private func loadFromDisk() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else { return }

        let decoder = JSONDecoder()
        var loaded: [CollectEvent] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let lineData = line.data(using: .utf8) else { continue }
            if let evt = try? decoder.decode(CollectEvent.self, from: lineData) {
                loaded.append(evt)
            }
        }

        // Apply overflow cap if file was huge
        if loaded.count > maxEvents {
            loaded = Array(loaded.suffix(maxEvents))
        }
        memory = loaded
        if !loaded.isEmpty {
            log("📂 Loaded \(loaded.count) pending event(s) from disk")
        }
    }

    private func encodeLine(_ event: CollectEvent) -> Data? {
        let encoder = JSONEncoder()
        guard var data = try? encoder.encode(event) else { return nil }
        data.append(0x0A) // newline
        return data
    }

    private func appendLine(_ line: Data) {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            try? line.write(to: fileURL, options: .atomic)
            return
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else {
            rewrite(memorySnapshot())
            return
        }
        handle.seekToEndOfFile()
        handle.write(line)
        handle.closeFile()
    }

    /// Replace the entire on-disk file with the given snapshot.
    private func rewrite(_ events: [CollectEvent]) {
        if events.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
            return
        }
        let encoder = JSONEncoder()
        var blob = Data()
        for evt in events {
            if var line = try? encoder.encode(evt) {
                line.append(0x0A)
                blob.append(line)
            }
        }
        // Atomic write handles tmp + rename internally
        try? blob.write(to: fileURL, options: .atomic)
    }

    private func memorySnapshot() -> [CollectEvent] {
        lock.lock(); defer { lock.unlock() }
        return memory
    }

    private func log(_ msg: String) {
        Cypien.shared.log("[CollectQueue] \(msg)")
    }
}
