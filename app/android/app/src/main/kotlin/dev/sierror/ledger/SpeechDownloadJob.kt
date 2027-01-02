package dev.sierror.ledger

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import javax.net.ssl.HttpsURLConnection

/** One durable, explicitly requested public model. No Activity, engine, account or recording. */
class SpeechDownloadJob : JobService() {
    companion object {
        private const val ID = 0x58415352
        private const val CHANNEL = "ledger-speech-pack"
        private const val TICKET = "ticket"
        private const val SOURCE = "source"
        private const val ERROR = "error"
        private const val RETRIES = "retries"
        private const val MAX_RETRIES = 4
        // Also serializes document imports, slot cleanup and removal.
        internal val worker = Executors.newSingleThreadExecutor()
        private var current: Run? = null

        internal fun archive(ctx: Context) = SpeechArchive(File(ctx.noBackupFilesDir, "speech-xasr-v1"))
        private fun directory(ctx: Context) = File(ctx.noBackupFilesDir, "speech-transfer-v1")
        private fun state(ctx: Context) = ctx.getSharedPreferences(CHANNEL, MODE_PRIVATE)
        private fun scheduler(ctx: Context) = ctx.getSystemService(JobScheduler::class.java)

        private fun scheduled(ctx: Context, id: String) =
            current?.ticket == id || scheduler(ctx).getPendingJob(ID)?.extras?.getString(TICKET) == id

        internal fun busy(ctx: Context): Boolean {
            val prefs = state(ctx)
            val ticket = prefs.getString(TICKET, null) ?: return false
            return !prefs.contains(ERROR) && scheduled(ctx, ticket)
        }

        internal fun status(ctx: Context): Map<String, Any>? {
            val prefs = state(ctx)
            val ticket = prefs.getString(TICKET, null) ?: return null
            val source = SpeechSource.fromAction(prefs.getString(SOURCE, null)) ?: return null
            val run = current?.takeIf { it.ticket == ticket }
            val error = prefs.getString(ERROR, null)
            val phase = when {
                archive(ctx).ready -> "done"
                error != null -> "failed"
                run != null -> run.phase
                // Force-stop / Task Manager may remove the scheduled job without
                // calling onStopJob. Only a fresh user gesture may restart it.
                !scheduled(ctx, ticket) -> "paused"
                prefs.getInt(RETRIES, 0) != 0 -> "retry"
                else -> "queued"
            }
            val bytes = run?.download?.bytes ?: SpeechDownload(directory(ctx), source).bytes
            return mapOf(
                TICKET to ticket, SOURCE to source.action, "phase" to phase,
                "progress" to if (phase == "done") 1.0 else (run?.progress ?: (.75 * bytes / source.size)),
                ERROR to (error ?: ""),
            )
        }

        internal fun enqueue(ctx: Context, source: SpeechSource): Map<String, Any>? {
            if (busy(ctx) || archive(ctx).ready) return null
            val ticket = UUID.randomUUID().toString()
            val extras = PersistableBundle().apply {
                putString(SOURCE, source.action)
                putString(TICKET, ticket)
            }
            val task = JobInfo.Builder(ID, ComponentName(ctx, SpeechDownloadJob::class.java))
                .setExtras(extras)
                .setPersisted(true)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setBackoffCriteria(30_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
            if (Build.VERSION.SDK_INT >= 28) task.setEstimatedNetworkBytes(source.size, 0)
            if (Build.VERSION.SDK_INT >= 34) task.setUserInitiated(true)
            state(ctx).edit().clear().putString(TICKET, ticket).putString(SOURCE, source.action).apply()
            val accepted = runCatching { scheduler(ctx).schedule(task.build()) }.getOrNull()
            if (accepted != JobScheduler.RESULT_SUCCESS) {
                state(ctx).edit().putString(ERROR, "speechDownload").apply()
            }
            return status(ctx)
        }

        internal fun cancel(ctx: Context, ticket: String): Boolean {
            if (state(ctx).getString(TICKET, null) != ticket) return false
            val active = current
            if (active != null && (active.ticket != ticket || !active.download.stop())) return false
            state(ctx).edit().clear().apply()
            scheduler(ctx).cancel(ID)
            val root = directory(ctx)
            worker.execute { root.deleteRecursively() }
            return true
        }

        // Called only for a local import or removal when no download is running.
        internal fun clearIdle(ctx: Context) {
            if (busy(ctx)) return
            state(ctx).edit().clear().apply()
            val root = directory(ctx)
            worker.execute { root.deleteRecursively() }
        }
    }

    private class Run(val params: JobParameters, val ticket: String, val download: SpeechDownload) {
        var progress = .75 * download.bytes / download.source.size
        var phase = "downloading"
    }

    class Cancel : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            cancel(context, intent.getStringExtra(TICKET) ?: return)
        }
    }

    private val main = Handler(Looper.getMainLooper())

    override fun onStartJob(params: JobParameters): Boolean {
        val ticket = params.extras.getString(TICKET) ?: return false
        val source = SpeechSource.fromAction(params.extras.getString(SOURCE)) ?: return false
        val prefs = state(this)
        if (prefs.getString(TICKET, null) != ticket || prefs.getString(SOURCE, null) != source.action ||
            prefs.contains(ERROR)) return false
        val network = if (Build.VERSION.SDK_INT >= 28) params.network else null
        val download = SpeechDownload(directory(this), source) { uri ->
            val url = uri.toURL()
            (network?.openConnection(url) ?: url.openConnection()) as HttpsURLConnection
        }
        val run = Run(params, ticket, download)
        current = run
        notifyProgress(run)
        worker.execute { execute(run) }
        return true
    }

    private fun execute(run: Run) {
        val download = run.download
        val pack = archive(this)
        var last = -1
        fun update(value: Double, phase: String) {
            val percent = (value * 100).toInt()
            if (last == percent) return
            last = percent
            main.post {
                if (current !== run || download.stopped) return@post
                run.progress = value
                run.phase = phase
                if (percent % 5 == 0) notifyProgress(run)
            }
        }
        val failure = runCatching {
            download.checkActive()
            // A killed process may have already flipped the verified slot.
            if (!pack.ready) {
                for (other in SpeechSource.values()) {
                    if (other != download.source) SpeechDownload(directory(this), other).discard()
                }
                val file = download.fetch { update(.75 * it / download.source.size, "downloading") }
                download.checkActive()
                pack.installDownloaded(file, download) {
                    update(.75 + .25 * it, if (it < .8) "verifying" else "installing")
                }
            }
            download.discard()
        }.exceptionOrNull()
        val error = when (failure) {
            null -> null
            is SpeechArchive.Storage -> "speechStorage"
            is IllegalArgumentException, is java.util.zip.ZipException -> "speechArchive"
            else -> "speechDownload"
        }
        if (error == "speechArchive" || failure is SpeechDownload.Rejected) download.discard()
        val transient = failure is IOException && failure !is SpeechDownload.Rejected && error == "speechDownload"
        main.post {
            if (current !== run) return@post
            current = null
            dismissProgress()
            val prefs = state(this)
            if (prefs.getString(TICKET, null) != run.ticket || download.stopped) return@post
            val failures = prefs.getInt(RETRIES, 0)
            val retry = transient && failures < MAX_RETRIES
            when {
                retry -> prefs.edit().putInt(RETRIES, failures + 1).apply()
                error != null -> prefs.edit().putString(ERROR, error).apply()
                else -> prefs.edit().remove(RETRIES).apply()
            }
            jobFinished(run.params, retry)
        }
    }

    override fun onStopJob(params: JobParameters): Boolean {
        val run = current ?: return false
        if (run.ticket != params.extras.getString(TICKET)) return false
        current = null
        dismissProgress()
        run.download.stop()
        if (Build.VERSION.SDK_INT >= 31 && params.stopReason == JobParameters.STOP_REASON_USER) return false
        return state(this).getString(TICKET, null) == run.ticket
    }

    private fun dismissProgress() {
        if (Build.VERSION.SDK_INT < 34) getSystemService(NotificationManager::class.java).cancel(ID)
    }

    private fun notifyProgress(run: Run) {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT < 34 && !manager.areNotificationsEnabled()) return
        val en = resources.configuration.locales[0].language != "zh"
        val title = if (en) "Ledger speech pack" else "Ledger 语音识别包"
        val phase = when (run.phase) {
            "installing" -> if (en) "Installing" else "正在安装"
            "verifying" -> if (en) "Verifying" else "正在校验"
            else -> if (en) "Downloading" else "正在下载"
        }
        val percent = (run.progress * 100).toInt()
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else Notification.Builder(this)
        val cancel = PendingIntent.getBroadcast(
            this, ID, Intent(this, Cancel::class.java).setAction(run.ticket).putExtra(TICKET, run.ticket),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val open = PendingIntent.getActivity(
            this, ID, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = builder.setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(title).setContentText("$phase · $percent%").setProgress(100, percent, false)
            .setOngoing(true).setOnlyAlertOnce(true).setContentIntent(open)
            .addAction(Notification.Action.Builder(null, if (en) "Cancel" else "取消下载", cancel).build())
            .build()
        if (Build.VERSION.SDK_INT >= 34) {
            setNotification(run.params, ID, notification, JOB_END_NOTIFICATION_POLICY_REMOVE)
        } else if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            manager.notify(ID, notification)
        }
    }
}
