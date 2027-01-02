package dev.sierror.ledger

import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference

internal sealed class ExportReply {
    object Saved : ExportReply()
    object Cancelled : ExportReply()
    data class Failed(val code: String, val message: String) : ExportReply()
}

/**
 * Single-shot reply guard so a Flutter MethodChannel.Result is settled at most
 * once even when cancellation, activity destruction and worker callbacks race.
 */
internal class SingleExportReply(private val sink: (ExportReply) -> Unit) {
    private val settled = AtomicBoolean(false)

    fun deliver(reply: ExportReply): Boolean {
        if (!settled.compareAndSet(false, true)) return false
        sink(reply)
        return true
    }
}

/**
 * Authorization and lifecycle state machine for plaintext document exports
 * (backup JSON, report JSON, CSV, XLSX).
 *
 * All gate transitions and lock checks run on the main thread. The worker thread
 * interacts solely through the thread-safe [WriteTicket] before opening the
 * target output stream.
 */
internal class ExportGate<U : Any>(private val maxBytes: Int = 64 * 1024 * 1024) {
    enum class Phase { IDLE, PICKING, AWAITING_UNLOCK, WRITING }

    private enum class WriteState { QUEUED, OPENING, ABORTED, FINISHED }

    internal class WriteTicket<U : Any> internal constructor(
        val id: Long,
        val target: U,
        private val bytes: ByteArray,
    ) {
        private val state = AtomicReference(WriteState.QUEUED)

        /** Called on the worker thread right before opening the output stream. */
        fun beginOpen(): ByteArray? =
            if (state.compareAndSet(WriteState.QUEUED, WriteState.OPENING)) bytes else null

        /**
         * Called on the main thread if the app locks or destroys before the
         * worker has opened the output stream. Scrubs the plaintext buffer only
         * when this call wins ownership of the ticket.
         */
        fun abortBeforeOpen(): Boolean {
            if (!state.compareAndSet(WriteState.QUEUED, WriteState.ABORTED)) return false
            bytes.fill(0)
            return true
        }

        /** Called on the worker thread in a finally block after [beginOpen] succeeded. */
        fun finish() {
            state.set(WriteState.FINISHED)
            bytes.fill(0)
        }
    }

    private class Active<U : Any>(
        val id: Long,
        var phase: Phase,
        var bytes: ByteArray?,
        var target: U? = null,
        var ticket: WriteTicket<U>? = null,
        val reply: SingleExportReply,
    ) {
        fun clearPlaintext() {
            bytes?.fill(0)
            bytes = null
        }
    }

    private var nextId = 0L
    private var current: Active<U>? = null

    val phase: Phase get() = current?.phase ?: Phase.IDLE
    val busy: Boolean get() = current != null

    /**
     * Begins a new export on the main thread.
     * Returns the request token if accepted, or null when rejected/cancelled
     * (in which case [reply] has already been settled once).
     */
    fun begin(
        bytes: ByteArray?,
        foreground: Boolean,
        locked: Boolean,
        externalBusy: Boolean = false,
        reply: SingleExportReply,
    ): Long? {
        if (!foreground || locked) {
            reply.deliver(ExportReply.Cancelled)
            return null
        }
        if (externalBusy || current != null) {
            reply.deliver(ExportReply.Failed("busy", "正在选择文件"))
            return null
        }
        if (bytes == null || bytes.isEmpty() || bytes.size > maxBytes) {
            reply.deliver(ExportReply.Failed("size", "文件为空或超出大小限制"))
            return null
        }
        val id = ++nextId
        current = Active(id, Phase.PICKING, bytes, reply = reply)
        return id
    }

    /** Called on the main thread if launching the system document picker fails. */
    fun pickerFailed(id: Long, message: String = "无法打开系统文件选择器") {
        val active = current?.takeIf { it.id == id && it.phase == Phase.PICKING } ?: return
        current = null
        active.clearPlaintext()
        active.reply.deliver(ExportReply.Failed("open", message))
    }

    /**
     * Records the system document picker result on the main thread without
     * opening the target output stream. Call [authorizeIfReady] next.
     */
    fun onPickerResult(
        ok: Boolean,
        target: U?,
        validScheme: Boolean,
    ): Boolean {
        val active = current?.takeIf { it.phase == Phase.PICKING } ?: return false
        if (!ok || target == null) {
            current = null
            active.clearPlaintext()
            active.reply.deliver(ExportReply.Cancelled)
            return false
        }
        if (!validScheme) {
            current = null
            active.clearPlaintext()
            active.reply.deliver(ExportReply.Failed("file", "请选择有效的文档"))
            return false
        }
        active.target = target
        active.phase = Phase.AWAITING_UNLOCK
        return true
    }

    /**
     * Main-thread authorization check. Only produces a single-use [WriteTicket]
     * when foreground, unlocked and not destroyed. Subsequent calls cannot replay
     * the same request.
     */
    fun authorizeIfReady(
        foreground: Boolean,
        locked: Boolean,
        destroyed: Boolean = false,
    ): WriteTicket<U>? {
        val active = current?.takeIf { it.phase == Phase.AWAITING_UNLOCK } ?: return null
        if (destroyed) {
            cancelAll()
            return null
        }
        if (!foreground || locked) return null
        val target = active.target
        val bytes = active.bytes
        if (target == null || bytes == null || bytes.isEmpty() || bytes.size > maxBytes) {
            current = null
            active.clearPlaintext()
            active.reply.deliver(ExportReply.Failed("file", "文档读写失败或文件大于 64 MB"))
            return null
        }
        active.target = null
        active.bytes = null
        val ticket = WriteTicket(active.id, target, bytes)
        active.ticket = ticket
        active.phase = Phase.WRITING
        return ticket
    }

    /**
     * Cancels an export waiting for unlock (e.g., auth cancelled/failed,
     * destination switched via new intent). Never cancels an active picker.
     */
    fun cancelAwaitingUnlock(): Boolean {
        val active = current?.takeIf { it.phase == Phase.AWAITING_UNLOCK } ?: return false
        current = null
        active.target = null
        active.clearPlaintext()
        active.reply.deliver(ExportReply.Cancelled)
        return true
    }

    /**
     * Handles onStop on the main thread.
     * - PICKING: kept alive because the system document picker is in front.
     * - AWAITING_UNLOCK: cancelled immediately unless the API < 30 credential
     *   confirmation activity is currently in front.
     * - WRITING: if the app is locked and the worker has not opened the stream
     *   yet, aborts before open; an already-opened write is never falsely
     *   reported as cancelled.
     */
    fun onStop(locked: Boolean, awaitingCredential: Boolean): Boolean {
        if (awaitingCredential) return false
        val active = current ?: return false
        return when (active.phase) {
            Phase.AWAITING_UNLOCK -> cancelAwaitingUnlock()
            Phase.WRITING -> {
                if (!locked) return false
                val ticket = active.ticket ?: return false
                if (!ticket.abortBeforeOpen()) return false
                current = null
                active.ticket = null
                active.reply.deliver(ExportReply.Cancelled)
                true
            }
            Phase.IDLE, Phase.PICKING -> false
        }
    }

    /**
     * Completes an active write on the main thread. Stale or duplicate worker
     * callbacks are ignored.
     */
    fun onWriteComplete(id: Long, outcome: ExportReply): Boolean {
        val active = current?.takeIf { it.id == id && it.phase == Phase.WRITING } ?: return false
        current = null
        active.ticket = null
        return active.reply.deliver(outcome)
    }

    /** Cancel requests that have not yet handed the bytes to the writer. */
    fun cancelAll() {
        val active = current ?: return
        // The stream may already have been opened or even closed successfully,
        // with its result still queued on the main thread. In either case only
        // the worker can report the real outcome and scrub the owned buffer.
        if (active.ticket?.abortBeforeOpen() == false) return
        current = null
        active.target = null
        active.clearPlaintext()
        active.ticket = null
        active.reply.deliver(ExportReply.Cancelled)
    }
}
