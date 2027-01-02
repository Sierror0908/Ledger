package dev.sierror.ledger

import android.accessibilityservice.AccessibilityService
import androidx.annotation.RequiresApi
import android.app.KeyguardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import java.util.concurrent.Executors

/** User-enabled, read-only listener. No gestures, overlay, key filtering,
 * polling or display-wide screenshots. Window text never enters the queue. */
class PaymentResultService : AccessibilityService() {
    companion object {
        var connected = false
            private set
        internal var configurationChanged: (() -> Unit)? = null

        fun settings(c: Context): Boolean = runCatching {
            c.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
        }.isSuccess

        fun enabled(c: Context): Boolean = connected || runCatching {
            val component = ComponentName(c, PaymentResultService::class.java)
            Settings.Secure.getString(c.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
                ?.split(':')?.any { ComponentName.unflattenFromString(it) == component } == true
        }.getOrDefault(false)
    }

    private class Visit(val page: PaymentWindow, val grant: String) {
        val pkg get() = page.pkg
        val window get() = page.id
        val reads = PaymentReads(page.container)
        val failure = PaymentFailure()
        var checkedAt = 0L
        var changedDuringRead = false
        var delivered = false
        var inspectedImage = false
        var waiting = false
        @Volatile var ready: PaymentEvent? = null
    }
    private val main = Handler(Looper.getMainLooper())
    private val reader = Executors.newSingleThreadExecutor()
    @Volatile private var visit: Visit? = null
    private val inspect = Runnable { visit?.let { inspect(it) } }
    private var reading = false

    override fun onServiceConnected() {
        connected = true
        configurationChanged = {
            cancel()
            updateSources()
        }
        updateSources()
        PaymentBuffer.changed?.invoke()
    }

    private fun updateSources() {
        // Limit Android's event stream too. The per-read grant check remains
        // authoritative if a device refuses dynamic service configuration.
        val sources = listOf(PaymentParser.WX, PaymentParser.ALI, PaymentParser.UNION) +
            PaymentParser.SHOPS.keys
        val selected = sources.filter { PaymentBuffer.pageGrant(this, it) != null }
        val info = serviceInfo ?: return
        // An empty package filter would subscribe to every app.
        info.packageNames = selected.ifEmpty { listOf(packageName) }.toTypedArray()
        info.eventTypes = if (selected.isEmpty()) 0 else
            AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED or AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED
        runCatching { serviceInfo = info }
    }

    override fun onInterrupt() = cancel()

    private fun disconnect() {
        if (!connected) return
        connected = false
        configurationChanged = null
        cancel()
        PaymentBuffer.changed?.invoke()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        disconnect()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        disconnect()
        reader.shutdown()
        super.onDestroy()
    }

    private fun cancel(ended: Boolean = false) {
        // The main thread may receive a window change ahead of an already
        // parsed result. Take only the complete, validated structured event,
        // never a partial tree. Interrupts and grant changes discard both.
        if (ended) visit?.let { v ->
            if (current(v) && !accept(v, v.ready)) failure(v, "unreadable")
        }
        visit = null
        scheduledAt = null
        main.removeCallbacks(inspect)
    }

    private fun failure(v: Visit, code: String? = null) {
        if (v.waiting || v.delivered) return
        if (code != null) v.failure.observe(code)
        v.failure.pending()?.let { PaymentBuffer.report(this, it) }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (!connected) return
        val pkg = event.packageName?.toString() ?: return
        if (event.windowId < 0) return
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val grant = PaymentBuffer.pageGrant(this, pkg) ?: return
            val name = event.className?.toString() ?: return
            val page = PaymentWindow.open(pkg, event.windowId, name)
            if (page == null) {
                if (visit?.page?.isChild(pkg, event.windowId, name) == true) {
                    refresh(pkg, event.windowId)
                    return
                }
                cancel(ended = true)
                if (PaymentResults.unsupportedResult(pkg, name) &&
                    !getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
                    PaymentBuffer.report(this, "unsupportedResult")
                }
                return
            }
            if (page != visit?.page || grant != visit?.grant) {
                cancel(ended = true)
                visit = Visit(page, grant)
            }
        }
        refresh(pkg, event.windowId)
    }

    private fun refresh(pkg: String, window: Int) {
        val v = visit ?: return
        if (!v.page.sameSurface(pkg, window) || v.delivered || v.waiting) return
        if (reading) {
            v.changedDuringRead = true
            return
        }
        schedule(v, changed = true)
    }

    private var scheduledAt: Long? = null
    private fun schedule(v: Visit, changed: Boolean = false): Boolean {
        val now = SystemClock.uptimeMillis()
        val elapsed = now - v.checkedAt
        val delay = v.reads.delay(elapsed, changed) ?: return false
        val at = now + delay
        if ((scheduledAt ?: Long.MAX_VALUE) <= at) return true
        main.removeCallbacks(inspect)
        scheduledAt = at
        return main.postAtTime(inspect, at)
    }
    private fun current(v: Visit): Boolean = visit === v &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked &&
        PaymentBuffer.pageGrant(this, v.pkg) == v.grant

    private fun inspect(v: Visit) {
        scheduledAt = null
        if (reading || v.delivered || !current(v)) return
        reading = true
        v.changedDuringRead = false
        v.reads.begin()
        v.checkedAt = SystemClock.uptimeMillis()
        reader.execute {
            val nodes = runCatching { visibleFields(v) }.getOrNull()
            val result = runCatching { nodes?.let(v.page::parse) }.getOrNull()
            if (result == null) v.failure.observe(
                runCatching { v.page.failure(nodes) }.getOrDefault("incomplete")
            )
            val imageCandidate = result == null && !v.inspectedImage && v.reads.attempts >= 3 &&
                Build.VERSION.SDK_INT >= 34 && PaymentBuffer.pictures(this) &&
                runCatching { nodes?.let(v.page::mayReadImage) == true }.getOrDefault(false)
            if (result != null && current(v)) v.ready = result
            main.post {
                reading = false
                if (current(v)) {
                    when {
                        accept(v, v.ready) -> Unit
                        schedule(v, changed = v.changedDuringRead) -> Unit
                        imageCandidate && Build.VERSION.SDK_INT >= 34 -> capture(v)
                        else -> failure(v)
                    }
                } else visit?.let { next ->
                    // A new result may have opened while the old read was
                    // still in progress. Do not lose its first/only event.
                    if (next !== v && current(next) && !next.delivered) schedule(next)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun visibleFields(v: Visit): List<String>? {
        if (!current(v)) return null
        val root = rootInActiveWindow ?: return null
        val fields = PaymentNodeBuffer()
        fun walk(n: AccessibilityNodeInfo, depth: Int): Boolean {
            try {
                if (visit !== v || !fields.enter(depth, n.childCount) ||
                    n.windowId != v.window || n.packageName?.toString() != v.pkg ||
                    n.isEditable || n.isPassword ||
                    (Build.VERSION.SDK_INT >= 34 && n.isAccessibilityDataSensitive)) return false
                if (n.isVisibleToUser) {
                    val state = if (v.page.container && Build.VERSION.SDK_INT >= 30) n.stateDescription else null
                    if (!fields.add(n.text, n.contentDescription, state)) return false
                }
                for (i in 0 until n.childCount) {
                    if (!walk(n.getChild(i) ?: return false, depth + 1)) return false
                }
                return true
            } finally {
                if (Build.VERSION.SDK_INT < 33) n.recycle()
            }
        }
        if (!walk(root,0)) return null
        return fields.finish()
    }

    private fun accept(v: Visit, event: PaymentEvent?): Boolean {
        when (event) {
            null -> return false
            is PaymentResult -> deliver(v, event)
            WaitingForCollection -> {
                if (!v.waiting && !v.delivered) PaymentBuffer.waiting(this)
                v.waiting = true
            }
        }
        return true
    }

    private fun deliver(v: Visit, result: PaymentResult) {
        if (!current(v) || v.delivered) return
        val now = System.currentTimeMillis()
        val id = v.page.deliveryId(result, now)
        v.delivered = true
        PaymentBuffer.offer(this, id, now, result.row, screen = true, orderId = result.orderId)
    }

    // Only when the text tree already confirmed a completed payer result but
    // supplied no usable amount. Secure windows fail closed. No display fallback.
    @RequiresApi(34)
    private fun capture(v: Visit) {
        v.inspectedImage = true
        if (!current(v) || !PaymentBuffer.pictures(this)) return
        runCatching {
            takeScreenshotOfWindow(v.window, mainExecutor, object : TakeScreenshotCallback {
                override fun onFailure(errorCode: Int) {
                    if (current(v)) failure(v, "incomplete")
                }
                override fun onSuccess(screenshot: ScreenshotResult) {
                    val buffer = screenshot.hardwareBuffer
                    if (!current(v) || v.delivered || !PaymentBuffer.pictures(this@PaymentResultService)) {
                        buffer.close()
                        return
                    }
                    reader.execute {
                        val result = runCatching {
                            buffer.use {
                                if (it.width.toLong() * it.height !in 1..4_300_000L ||
                                    !current(v) || visibleFields(v)?.let(v.page::mayReadImage) != true) return@use null
                                val bitmap = Bitmap.wrapHardwareBuffer(it, screenshot.colorSpace) ?: return@use null
                                val copy = try { bitmap.copy(Bitmap.Config.ARGB_8888,false) } finally { bitmap.recycle() }
                                if (copy == null) return@use null
                                recognize(v, copy)
                            }
                        }.getOrNull()
                        main.post {
                            if (result != null) deliver(v,result.copy(row = result.row.copy(confident = false)))
                            else if (current(v)) failure(v, "incomplete")
                        }
                    }
                }
            })
        }.onFailure { if (current(v)) failure(v, "incomplete") }
    }

    private fun recognize(v: Visit, image: Bitmap): PaymentResult? {
        val w = image.width
        val h = image.height
        val pixels = IntArray(w * h)
        try { image.getPixels(pixels,0,w,0,0,w,h) } finally { image.recycle() }
        if (!current(v)) return null
        val text = ReceiptOcr.open { name ->
            assets.open("ocr/$name.onnx").use { it.readBytes() }
        }.use { it.read(pixels,w,h) { visit !== v } }
        return PaymentResults.parse(v.pkg,text.lines())?.takeUnless { it.row.outgoing }
    }
}
