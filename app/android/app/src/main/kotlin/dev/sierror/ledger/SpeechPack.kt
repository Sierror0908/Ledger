package dev.sierror.ledger

import android.content.Context
import android.net.Uri
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.CancellationException
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipException

/** Explicit model install only. The recognizer itself never opens a connection. */
internal class SpeechPack(context: Context, private val progress: (Double) -> Unit) {
    private val app = context.applicationContext
    private val worker = SpeechDownloadJob.worker
    private val resolver = context.contentResolver
    private val main = Handler(Looper.getMainLooper())
    val archive = SpeechDownloadJob.archive(app)
    private var active: Job? = null
    private var removal: MethodChannel.Result? = null
    val busy get() = active != null || removal != null || SpeechDownloadJob.busy(app)
    val ready get() = removal == null && archive.ready

    init { worker.execute { archive.clean() } }

    private enum class Step { COPYING, CANCELLED, COMMITTING, INSTALLED }
    private class Job(val result: MethodChannel.Result) {
        val signal = CancellationSignal()
        val step = AtomicReference(Step.COPYING)
        @Volatile var stream: InputStream? = null
        var last = -1
        fun checkActive() { if (step.get() == Step.CANCELLED) throw CancellationException() }
        fun beginCommit() {
            if (!step.compareAndSet(Step.COPYING, Step.COMMITTING)) throw CancellationException()
        }
    }

    private fun installFrom(job: Job, input: InputStream, length: Long) {
        job.stream = input
        input.use {
            archive.install(it, length, job::checkActive, job::beginCommit) { value ->
                val percent = (value * 100).toInt()
                if (percent > job.last) {
                    job.last = percent
                    main.post { if (active === job) progress(value) }
                }
            }
            job.step.set(Step.INSTALLED)
        }
    }

    fun install(uri: Uri, result: MethodChannel.Result) {
        if (busy) { result.error("busy", "正在处理语音包", null); return }
        val job = Job(result)
        active = job
        progress(0.0)
        worker.execute {
            val error = runCatching {
                job.checkActive()
                require(uri.scheme == "content")
                val file = resolver.openAssetFileDescriptor(uri, "r", job.signal) ?: throw IOException()
                file.use { installFrom(job, it.createInputStream(), it.length) }
            }.exceptionOrNull().takeUnless { job.step.get() == Step.INSTALLED }
            job.stream = null
            main.post {
                if (active !== job) return@post
                active = null
                when (error) {
                    null -> { SpeechDownloadJob.clearIdle(app); progress(1.0); result.success(true) }
                    is SpeechArchive.Storage -> result.error("speechStorage", "存储空间不足", null)
                    is IllegalArgumentException, is ZipException, is EOFException ->
                        result.error("speechArchive", "语音包无效或不完整", null)
                    else -> result.error("speechImport", "语音包读取失败", null)
                }
            }
        }
    }

    fun cancel() {
        val job = active ?: return
        // A cancellation just after publication must not report failure. The
        // worker owns that outcome. Never wait on the disk or a provider here.
        if (!job.step.compareAndSet(Step.COPYING, Step.CANCELLED)) return
        active = null
        job.result.success(false)
        // Provider cancellation and file teardown can block the caller.
        Thread {
            runCatching { job.signal.cancel() }
            runCatching { job.stream?.close() }
        }.start()
    }

    fun remove(result: MethodChannel.Result) {
        if (removal != null || SpeechDownloadJob.busy(app)) { result.success(false); return }
        SpeechDownloadJob.clearIdle(app)
        cancel()
        removal = result
        worker.execute {
            val ok = runCatching { archive.remove() }.getOrDefault(false)
            main.post {
                if (removal === result) {
                    removal = null
                    result.success(ok)
                }
            }
        }
    }

    fun close() {
        cancel()
        active = null // No progress/result into an engine detached during commit.
        removal?.success(false)
        removal = null
    }
}
