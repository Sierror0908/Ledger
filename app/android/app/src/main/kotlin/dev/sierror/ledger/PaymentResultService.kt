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

    private class Visit(val pkg: String, val window: Int, val grant: String, val remittance: Boolean) {
        var attempts = 0
        var checkedAt = 0L
        var delivered = false
        var inspectedImage = false
        var waiting = false
        var reported = false
        @Volatile var ready: PaymentEvent? = null
    }
    private val main = Handler(Looper.getMainLooper())
    private val reader = Executors.newSingleThreadExecutor()
    @Volatile private var visit: Visit? = null
    private val inspect = Runnable { visit?.let { inspect(it) } }
    private var reading = false

    override fun onServiceConnected() {
        connected = true
        configurationChanged = { cancel() }
        PaymentBuffer.changed?.invoke()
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

    private fun failure(v: Visit, code: String) {
        if (v.reported || v.waiting || v.delivered) return
        v.reported = true
        PaymentBuffer.report(this, code)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (!connected) return
        val pkg = event.packageName?.toString() ?: return
        if (event.windowId < 0) return
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val grant = PaymentBuffer.pageGrant(this, pkg) ?: return
            val name = event.className?.toString() ?: return
            if (!PaymentResults.supports(pkg, name)) {
                if (event.windowId != visit?.window || !name.startsWith("android.")) cancel(ended = true)
                if (PaymentResults.unsupportedResult(pkg, name) &&
                    !getSystemService(KeyguardManager::class.java).isKeyguardLocked) {
                    PaymentBuffer.report(this, "unsupportedResult")
                }
                return
            }
            val remittance = PaymentResults.transferPage(pkg, name)
            if (event.windowId != visit?.window || pkg != visit?.pkg || remittance != visit?.remittance) {
                cancel(ended = true)
                visit = Visit(pkg, event.windowId, grant, remittance)
            }
        }
        val v = visit ?: return
        if (v.pkg != pkg || v.window != event.windowId || v.delivered || v.waiting || reading) return
        schedule(v, changed = true)
    }

    private var scheduledAt: Long? = null
    private fun schedule(v: Visit, changed: Boolean = false) {
        val now = SystemClock.uptimeMillis()
        val delay = ResultTiming.delay(v.attempts, now - v.checkedAt, changed) ?: return
        val at = now + delay
        if ((scheduledAt ?: Long.MAX_VALUE) <= at) return
        main.removeCallbacks(inspect)
        scheduledAt = at
        main.postAtTime(inspect, at)
    }
    private fun current(v: Visit): Boolean = visit === v &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked &&
        PaymentBuffer.pageGrant(this, v.pkg) == v.grant

    private fun inspect(v: Visit) {
        scheduledAt = null
        if (reading || v.delivered || !current(v)) return
        reading = true
        v.attempts++
        v.checkedAt = SystemClock.uptimeMillis()
        reader.execute {
            val nodes = runCatching { visibleFields(v) }.getOrNull()
            val result = nodes?.let { PaymentResults.event(v.pkg, it, v.remittance) }
            if (result != null && current(v)) v.ready = result
            main.post {
                reading = false
                if (current(v)) {
                    when {
                        accept(v, v.ready) -> Unit
                        v.attempts < 3 -> schedule(v)
                        nodes != null && !v.remittance && !PaymentResults.transferText(nodes) &&
                            nodes.none { s -> s.any { it.isDigit() } } &&
                            Build.VERSION.SDK_INT >= 34 &&
                            !v.inspectedImage && PaymentBuffer.pictures(this) -> capture(v)
                        else -> failure(v, when {
                            nodes == null -> "unreadable"
                            v.remittance || PaymentResults.transferText(nodes) -> "unverifiedTransfer"
                            else -> "incomplete"
                        })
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
        val fields = mutableListOf<String>()
        var count = 0
        fun walk(n: AccessibilityNodeInfo, depth: Int): Boolean {
            try {
                if (++count > 120 || depth > 18 || n.childCount > 64 ||
                    n.windowId != v.window || n.packageName?.toString() != v.pkg ||
                    n.isEditable || n.isPassword ||
                    (Build.VERSION.SDK_INT >= 34 && n.isAccessibilityDataSensitive)) return false
                if (n.isVisibleToUser) {
                    val s = (n.text?.takeUnless { it.isBlank() } ?: n.contentDescription)?.toString()?.trim()
                    if (!s.isNullOrEmpty()) {
                        if (s.length > 160) return false
                        if (fields.lastOrNull() != s) fields.add(s)
                    }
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
        return PaymentResults.fields(fields, v.remittance)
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
        val id = PaymentParser.id("window:${v.window}:${result.orderId}", now, result.row)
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
                                    !current(v) || visibleFields(v)?.let(PaymentResults::transferText) != false) return@use null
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
