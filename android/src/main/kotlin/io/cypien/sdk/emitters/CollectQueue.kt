package io.cypien.sdk.emitters

import android.content.Context
import io.cypien.sdk.core.CypienSDK
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.Executors

/**
 * Disk-backed FIFO queue for pending [CollectEvent]s.
 *
 * Format: JSON-Lines at `<cacheDir>/cypien-sdk/cypien_collect_queue.jsonl` — each line
 * is a JSON-encoded [CollectEvent]. Append-only on `append`, rewritten atomically only
 * on compaction (after successful flush / overflow). Survives process kill — events
 * dropped from RAM are recovered on next launch.
 *
 * Android counterpart of iOS `CollectQueue.swift`.
 */
internal class CollectQueue(
    context: Context,
    private val maxEvents: Int = 5000
) {

    private val file: File
    private val lock = Any()
    private val memory: MutableList<CollectEvent> = mutableListOf()
    private val io = Executors.newSingleThreadExecutor()

    init {
        val dir = File(context.cacheDir, "cypien-sdk")
        if (!dir.exists()) dir.mkdirs()
        file = File(dir, "cypien_collect_queue.jsonl")
        loadFromDisk()
    }

    // MARK: - Public

    val count: Int
        get() = synchronized(lock) { memory.size }

    /** Append an event to the queue (persisted immediately on the IO executor). */
    fun append(event: CollectEvent) {
        var droppedOverflow = 0
        var rewriteSnapshot: List<CollectEvent>? = null
        var appendBytes: ByteArray? = null

        synchronized(lock) {
            memory.add(event)
            while (memory.size > maxEvents) {
                memory.removeAt(0)
                droppedOverflow++
            }
            if (droppedOverflow > 0) {
                rewriteSnapshot = memory.toList()
            } else {
                appendBytes = encodeLine(event)
            }
        }

        io.submit {
            try {
                if (rewriteSnapshot != null) rewrite(rewriteSnapshot!!)
                else appendBytes?.let { appendLine(it) }
            } catch (e: Exception) {
                log("disk write failed: ${e.message}")
            }
        }

        if (droppedOverflow > 0) {
            log("⚠️ Queue overflow — dropped $droppedOverflow oldest event(s)")
        }
    }

    /** Peek up to [max] events from head without removing them. */
    fun peek(max: Int): List<CollectEvent> = synchronized(lock) {
        if (memory.isEmpty()) emptyList() else memory.subList(0, minOf(max, memory.size)).toList()
    }

    /** Remove a successfully-sent batch from the head of the queue. */
    fun ack(events: List<CollectEvent>) {
        if (events.isEmpty()) return
        val ackedIds = events.map { it.eventId }.toHashSet()
        val snapshot: List<CollectEvent>
        synchronized(lock) {
            memory.removeAll { ackedIds.contains(it.eventId) }
            snapshot = memory.toList()
        }
        io.submit {
            try { rewrite(snapshot) } catch (e: Exception) { log("ack rewrite failed: ${e.message}") }
        }
    }

    // MARK: - Disk

    private fun loadFromDisk() {
        if (!file.exists()) return
        try {
            val loaded = mutableListOf<CollectEvent>()
            file.bufferedReader().use { reader ->
                reader.forEachLine { line ->
                    if (line.isBlank()) return@forEachLine
                    try {
                        loaded.add(CollectEvent.fromJson(JSONObject(line)))
                    } catch (_: Exception) { /* skip malformed line */ }
                }
            }
            val capped = if (loaded.size > maxEvents) loaded.takeLast(maxEvents) else loaded
            synchronized(lock) {
                memory.clear()
                memory.addAll(capped)
            }
            if (capped.isNotEmpty()) log("📂 Loaded ${capped.size} pending event(s) from disk")
        } catch (e: Exception) {
            log("loadFromDisk error: ${e.message}")
        }
    }

    private fun encodeLine(event: CollectEvent): ByteArray {
        val line = event.toJson().toString() + "\n"
        return line.toByteArray(Charsets.UTF_8)
    }

    private fun appendLine(bytes: ByteArray) {
        if (!file.exists()) {
            file.writeBytes(bytes)
            return
        }
        RandomAccessFile(file, "rw").use { raf ->
            raf.seek(raf.length())
            raf.write(bytes)
        }
    }

    private fun rewrite(events: List<CollectEvent>) {
        if (events.isEmpty()) {
            if (file.exists()) file.delete()
            return
        }
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.bufferedWriter().use { w ->
            for (evt in events) {
                w.write(evt.toJson().toString())
                w.newLine()
            }
        }
        if (!tmp.renameTo(file)) {
            // Fallback if atomic rename fails — copy + delete
            tmp.copyTo(file, overwrite = true)
            tmp.delete()
        }
    }

    private fun log(msg: String) = CypienSDK.log("[CollectQueue] $msg")
}
