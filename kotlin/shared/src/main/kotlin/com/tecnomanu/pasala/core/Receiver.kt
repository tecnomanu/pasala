package com.tecnomanu.pasala.core

import com.tecnomanu.pasala.data.Collection
import com.tecnomanu.pasala.data.HistoryItem
import com.tecnomanu.pasala.data.OfferRequest
import com.tecnomanu.pasala.data.Peer
import com.tecnomanu.pasala.data.Store
import com.tecnomanu.pasala.data.TEXT_MIME
import com.tecnomanu.pasala.data.TextStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.io.IOException
import java.io.InputStream
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/** One file arriving, already sanitized and with its destination collection resolved. */
data class IncomingFile(
    val peer: Peer,
    val batch: String,
    val index: Int,
    val count: Int,
    val name: String,
    val mime: String,
    val size: Long,
    val modified: Long?,
    /** Null = the receiver's default destination. */
    val collection: Collection?,
)

/** Where a received file ended up: its final name and a uri/path to open it. */
data class Saved(val name: String, val uri: String)

/** What receiving needs from the platform: where files go and how the person is told. */
interface ReceiverHost {
    /** This device's collections (protocol § hello). */
    fun collections(): List<Collection> = emptyList()
    fun mimeFromExtension(ext: String): String?
    /** Writes [body] to its destination and returns where it went. Calls [progress] with the final name and bytes
     * written. Must delete any partial output and throw on failure; throws [Receiver.Incomplete] if the body ended short. */
    fun save(file: IncomingFile, body: InputStream, progress: (name: String, written: Long) -> Unit): Saved
    /** An offer waits for a yes/no (only with "ask before receiving"). */
    fun offerWaiting(batch: String, peer: Peer, count: Int, totalSize: Long) {}
    fun offerClosed(batch: String) {}
    fun receiving(file: IncomingFile, name: String, written: Long) {}
    fun receiveFailed(file: IncomingFile) {}
    /** A file finished arriving just as the person cancelled it: remove it. */
    fun discard(saved: Saved) {}
    /** A batch ended before its last file arrived: the person cancelled it ([cancelled]), it stopped arriving, or its
     * last file didn't make it. [got] files of it are in place, [last] the newest of them. */
    fun batchEnded(batch: String, peerName: String, got: Int, last: Saved?, cancelled: Boolean) {}
    /** A file is in place. [batchDone] when it was the last of its batch; [got] = files of the batch so far. */
    fun received(file: IncomingFile, saved: Saved, item: HistoryItem, got: Int, batchDone: Boolean) {}
    fun textReady(peer: Peer, itemId: String, preview: String) {}
    /** Keep the device and its radio awake while a transfer runs. */
    fun busy(on: Boolean) {}
}

/** Receiving side: offers (with optional confirmation), batches and bookkeeping; [host] writes the bytes. */
object Receiver {
    private const val TAG = "Pasala"
    private const val BATCH_TTL_MS = 30 * 60 * 1000L
    /** A batch that gets no bytes for this long is given up. See HISTORY.md#incoming-stall */
    private const val IDLE_LIMIT_MS = 60_000L

    lateinit var host: ReceiverHost

    private class Batch(
        val peerId: String, val peerName: String, val count: Int, val collection: Collection?, @Volatile var touchedAt: Long,
    ) {
        val received = AtomicInteger()
        @Volatile var last: Saved? = null
        /** Indexes that arrived, failed or were skipped. */
        val settled: MutableSet<Int> = ConcurrentHashMap.newKeySet()
        val skipped: MutableSet<Int> = ConcurrentHashMap.newKeySet()
        /** Index -> cuts the connection of that file while it arrives. */
        val arriving = ConcurrentHashMap<Int, () -> Unit>()
    }
    private val accepted = ConcurrentHashMap<String, Batch>()
    private val watching = AtomicBoolean(false)

    private class Decision { val latch = CountDownLatch(1); val accept = AtomicBoolean(false) }
    private val waiting = ConcurrentHashMap<String, Decision>()

    fun collections(): List<Collection> = runCatching { host.collections() }.getOrDefault(emptyList())

    /** Blocks the calling (connection) thread up to 60 s when confirmation is on. */
    fun handleOffer(peer: Peer, offer: OfferRequest): Boolean {
        prune()
        if (offer.files.isEmpty()) return false
        val ok = if (!Store.settings.askBeforeReceiving) true else askPerson(peer, offer)
        // An unknown collection id (deleted meanwhile) falls back to the default destination (protocol § offer).
        val collection = offer.collection?.let { id -> collections().firstOrNull { it.id == id } }
        if (ok) {
            accepted[offer.batch] = Batch(peer.id, peer.displayName, offer.files.size, collection, System.currentTimeMillis())
            watch()
        }
        Log.i(TAG, "offer ${offer.batch} from ${peer.displayName}: ${offer.files.size} files -> ${if (ok) "accepted" else "declined"}")
        return ok
    }

    private fun askPerson(peer: Peer, offer: OfferRequest): Boolean {
        val d = Decision()
        waiting[offer.batch] = d
        val total = offer.files.sumOf { it.size }
        Live.addPendingOffer(Live.PendingOffer(offer.batch, peer.displayName, offer.files.size, total))
        runCatching { host.offerWaiting(offer.batch, peer, offer.files.size, total) }
        val answered = d.latch.await(60, TimeUnit.SECONDS)
        waiting.remove(offer.batch)
        Live.removePendingOffer(offer.batch)
        runCatching { host.offerClosed(offer.batch) }
        return answered && d.accept.get()
    }

    /** From the notification buttons or the in-app dialog. */
    fun decide(batch: String, accept: Boolean) {
        val d = waiting[batch] ?: return
        d.accept.set(accept)
        d.latch.countDown()
    }

    private fun prune() {
        val now = System.currentTimeMillis()
        accepted.entries.removeIf { now - it.value.touchedAt > BATCH_TTL_MS }
    }

    fun isAccepted(batch: String, peerId: String): Boolean = accepted[batch]?.peerId == peerId

    /** Stops receiving a batch: cuts the file arriving and refuses the rest (protocol § files). What arrived stays. */
    fun cancel(batchId: String) {
        val batch = accepted.remove(batchId) ?: return
        Log.i(TAG, "batch $batchId cancelled")
        end(batchId, batch, cancelled = true)
    }

    /** Stops receiving one file of a batch; the rest keeps arriving. */
    fun skip(batchId: String, index: Int) {
        val batch = accepted[batchId] ?: return
        if (index in batch.settled) return
        batch.skipped += index
        batch.arriving[index]?.let(::cut)
        Live.removeIncoming("$batchId/$index")
        Log.i(TAG, "file $index of $batchId skipped")
    }

    private fun end(batchId: String, batch: Batch, cancelled: Boolean) {
        batch.arriving.values.forEach(::cut)
        Live.removeIncomingBatch(batchId)
        runCatching { host.batchEnded(batchId, batch.peerName, batch.received.get(), batch.last, cancelled) }
    }

    /** Closing a socket off the caller's (often the UI) thread. */
    private fun cut(abort: () -> Unit) {
        Live.appScope.launch(Dispatchers.IO) { runCatching { abort() } }
    }

    /** Marks [index] as done with; ends the batch when nothing else is left to come. */
    private fun settle(batchId: String, batch: Batch, index: Int) {
        batch.settled += index
        if ((index >= batch.count - 1 || batch.settled.size >= batch.count) && accepted.remove(batchId, batch)) {
            end(batchId, batch, cancelled = false)
        }
    }

    /** A batch whose sender went quiet (between files too) stops showing as arriving. See HISTORY.md#incoming-stall */
    private fun watch() {
        if (!watching.compareAndSet(false, true)) return
        Live.appScope.launch {
            while (true) {
                delay(5_000)
                val cutoff = System.currentTimeMillis() - IDLE_LIMIT_MS
                accepted.entries.filter { it.value.touchedAt < cutoff }.forEach { (id, b) ->
                    if (accepted.remove(id, b)) {
                        Log.i(TAG, "batch $id stopped arriving")
                        end(id, b, cancelled = false)
                    }
                }
                if (accepted.isEmpty()) {
                    watching.set(false)
                    if (accepted.isEmpty() || !watching.compareAndSet(false, true)) break
                }
            }
        }
    }

    class Incomplete : IOException("incomplete")
    /** The person skipped this file (protocol: `410`). */
    class Skipped : Exception("skipped")

    /** Streams [body] through the host and records it. Returns the final file name. [abort] cuts the connection. */
    fun receiveFile(
        peer: Peer, batchId: String, index: Int, count: Int,
        rawName: String, rawMime: String, size: Long, modified: Long?,
        body: InputStream, abort: () -> Unit = {},
    ): String {
        val batch = accepted[batchId]?.takeIf { it.peerId == peer.id } ?: throw IllegalStateException("not accepted")
        if (index in batch.skipped) {
            settle(batchId, batch, index)
            throw Skipped()
        }
        batch.arriving[index] = abort
        // Cancelled between the lookup and the line above.
        if (accepted[batchId] !== batch) { batch.arriving.remove(index); throw IllegalStateException("not accepted") }
        batch.touchedAt = System.currentTimeMillis()
        val name = sanitize(rawName)
        val file = IncomingFile(peer, batchId, index, count, name, resolveMime(name, rawMime), size, modified, batch.collection)
        val key = "$batchId/$index"
        fun stillWanted() = accepted[batchId] === batch && index !in batch.skipped
        fun failed(e: Exception): Exception {
            val why = when {
                index in batch.skipped -> Skipped()
                accepted[batchId] !== batch -> IllegalStateException("not accepted")
                else -> e
            }
            Live.removeIncoming(key)
            runCatching { host.receiveFailed(file) }
            settle(batchId, batch, index)
            return why
        }
        host.busy(true)
        try {
            var lastUi = 0L
            val saved = try {
                host.save(file, body) { finalName, written ->
                    val now = System.currentTimeMillis()
                    batch.touchedAt = now
                    if ((written == 0L || now - lastUi > 250) && stillWanted()) {
                        lastUi = now
                        Live.putIncoming(Live.Incoming(key, peer.displayName, finalName, file.mime, size, written, index, count, batchId))
                        runCatching { host.receiving(file, finalName, written) }
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "receive of $name failed: ${e.message}")
                batch.arriving.remove(index) // so ending the batch doesn't cut this connection before it answers
                throw failed(e)
            } finally {
                batch.arriving.remove(index)
            }
            if (!stillWanted()) {
                runCatching { host.discard(saved) }
                Log.i(TAG, "dropped ${saved.name}: cancelled as it finished")
                throw failed(Skipped())
            }
            val item = HistoryItem(
                id = UUID.randomUUID().toString(), direction = "in", peerId = peer.id, peerName = peer.displayName,
                name = saved.name, size = size, mime = file.mime, time = System.currentTimeMillis(), uri = saved.uri,
                collection = batch.collection?.name,
            )
            Store.addHistory(item)
            val got = batch.received.incrementAndGet()
            batch.last = saved
            batch.settled += index
            Live.removeIncoming(key)
            val done = index >= batch.count - 1 || batch.settled.size >= batch.count
            if (done) accepted.remove(batchId, batch)
            runCatching { host.received(file, saved, item, got, done) }
            Log.i(TAG, "received ${saved.name} ($size bytes) from ${peer.displayName}")
            return saved.name
        } finally {
            host.busy(false)
        }
    }

    /** `/v1/text`: kept as "text ready to copy"; never written to the clipboard by itself. */
    fun receiveText(peer: Peer, id: String, text: String) {
        val itemId = "text-$id"
        synchronized(this) {
            if (Store.state.value.history.any { it.id == itemId }) return // retry of one we already have
            TextStore.save(itemId, text)
            Store.addHistory(
                HistoryItem(
                    id = itemId, direction = "in", peerId = peer.id, peerName = peer.displayName,
                    name = "", size = text.toByteArray(Charsets.UTF_8).size.toLong(), mime = TEXT_MIME,
                    time = System.currentTimeMillis(), text = TextStore.preview(text),
                )
            )
        }
        runCatching { host.textReady(peer, itemId, TextStore.preview(text)) }
        Log.i(TAG, "text (${text.length} chars) from ${peer.displayName}")
    }

    private fun resolveMime(name: String, mime: String): String {
        val m = mime.trim().lowercase()
        if (m.isNotEmpty() && m != "application/octet-stream" && m.contains('/')) return m
        val ext = name.substringAfterLast('.', "").lowercase()
        return runCatching { host.mimeFromExtension(ext) }.getOrNull() ?: "application/octet-stream"
    }

    /** Names from a peer are untrusted: keep only a plain file name. */
    fun sanitize(name: String): String {
        val base = name.substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[\\u0000-\\u001f:*?\"<>|]"), "_").trim().trimStart('.')
        return base.ifBlank { "archivo" }.take(200)
    }

    /** `foto.jpg` -> `foto (1).jpg` -> `foto (2).jpg` (protocol). [taken] holds lower-cased names. */
    fun uniqueName(taken: Set<String>, name: String): String {
        if (name.lowercase() !in taken) return name
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var i = 1
        while (true) {
            val candidate = "$stem ($i)$ext"
            if (candidate.lowercase() !in taken) return candidate
            i++
        }
    }
}
