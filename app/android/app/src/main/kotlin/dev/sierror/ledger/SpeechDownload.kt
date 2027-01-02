package dev.sierror.ledger

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicReference
import javax.net.ssl.HttpsURLConnection

/** One transfer of one pinned public file. No dynamic URLs or user data survive a restart. */
internal class SpeechDownload(
    private val directory: File,
    val source: SpeechSource,
    private val connect: (URI) -> HttpsURLConnection = { it.toURL().openConnection() as HttpsURLConnection },
) {
    private val partial = File(directory, source.sha256 + ".part")
    private val tag = File(directory, source.sha256 + ".etag")
    private val state = AtomicReference(Step.COPYING)
    @Volatile private var connection: HttpsURLConnection? = null

    private enum class Step { COPYING, STOPPED, COMMITTING }
    class Rejected : IOException()

    val bytes get() = partial.length().coerceIn(0L, source.size)
    val stopped get() = state.get() == Step.STOPPED

    fun stop(): Boolean {
        if (!state.compareAndSet(Step.COPYING, Step.STOPPED)) return stopped
        // A provider may block disconnect(). Never wait for it on Android's main thread.
        connection?.let { Thread { runCatching { it.disconnect() } }.start() }
        return true
    }

    fun checkActive() {
        if (stopped) throw CancellationException()
    }

    fun beginCommit() {
        if (!state.compareAndSet(Step.COPYING, Step.COMMITTING)) throw CancellationException()
    }

    fun discard() {
        tag.delete()
        partial.delete()
    }

    private fun strong(value: String?) = value?.takeIf {
        it.length in 2..256 && it.first() == '"' && it.last() == '"' &&
            it.substring(1, it.lastIndex).all { c -> c == '!' || c in '#'..'~' }
    }

    // Resume only with the same strong validator. A complete local file is
    // always re-hashed by SpeechArchive, including after a killed installation.
    fun fetch(progress: (Long) -> Unit): File {
        checkActive()
        if (!directory.isDirectory && !directory.mkdirs()) throw SpeechArchive.Storage()
        if (partial.length() == source.size) return partial
        val etag = if (tag.length() in 2L..256L) strong(tag.readText()) else null
        val offset = if (etag != null && partial.length() in 1 until source.size) bytes else 0L
        if (offset == 0L) discard()
        if (request(offset, etag, progress)) return partial
        // A stale validator, invalid range or 416 may be retried only from byte zero.
        discard()
        checkActive()
        if (!request(0, null, progress)) throw Rejected()
        return partial
    }

    private fun request(offset: Long, validator: String?, progress: (Long) -> Unit): Boolean {
        var url = source.origin
        repeat(4) {
            checkActive()
            if (!source.permits(url)) throw Rejected()
            val request = connect(url)
            connection = request
            try {
                request.instanceFollowRedirects = false
                request.useCaches = false
                request.allowUserInteraction = false
                request.connectTimeout = 15000
                request.readTimeout = 30000
                request.setRequestProperty("Accept-Encoding", "identity")
                if (offset > 0) {
                    request.setRequestProperty("Range", "bytes=$offset-")
                    request.setRequestProperty("If-Range", checkNotNull(validator))
                }
                checkActive()
                when (val code = request.responseCode) {
                    301, 302, 303, 307, 308 -> {
                        val location = request.getHeaderField("Location") ?: throw Rejected()
                        url = try { url.resolve(location) } catch (_: IllegalArgumentException) { throw Rejected() }
                    }
                    200, 206 -> {
                        val type = request.getHeaderField("Content-Encoding")
                        if (type != null && !type.equals("identity", ignoreCase = true)) throw Rejected()
                        val range = request.getHeaderField("Content-Range")
                        val tagValue = strong(request.getHeaderField("ETag"))
                        val length = request.getHeaderField("Content-Length")
                        val start = if (code == 206) {
                            if (offset == 0L || tagValue != validator ||
                                range != "bytes $offset-" + (source.size - 1) + "/" + source.size ||
                                length != null && length != (source.size - offset).toString()) return false
                            offset
                        } else {
                            if (range != null || !source.acceptsLength(length)) throw Rejected()
                            0L
                        }
                        checkActive()
                        if (start == 0L) {
                            // Drop the old bytes before changing their validator.
                            discard()
                            if (partial.exists() || tag.exists()) throw SpeechArchive.Storage()
                            if (tagValue != null) tag.writeText(tagValue)
                        }
                        if (directory.usableSpace < source.size - start + SpeechArchive.installSpace) {
                            throw SpeechArchive.Storage()
                        }
                        var written = start
                        progress(written)
                        request.inputStream.use { input ->
                            FileOutputStream(partial, start != 0L).use { out ->
                                val buffer = ByteArray(64 * 1024)
                                while (true) {
                                    checkActive()
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    checkActive()
                                    if (n == 0 || written + n > source.size) throw Rejected()
                                    out.write(buffer, 0, n)
                                    written += n
                                    progress(written)
                                }
                                if (written != source.size) throw IOException()
                                out.fd.sync()
                            }
                        }
                        return true
                    }
                    412, 416 -> return false
                    408, 425, 429, in 500..599 -> throw IOException()
                    else -> throw Rejected()
                }
            } finally {
                runCatching { request.disconnect() }
                connection = null
            }
        }
        throw Rejected()
    }
}
