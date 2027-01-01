package dev.sierror.ledger

import android.accessibilityservice.AccessibilityService
import androidx.annotation.RequiresApi
import android.app.KeyguardManager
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
    }

    private class Visit(val pkg: String, val window: Int, val grant: String, val remittance: Boolean) {
        var attempts = 0
        var checkedAt = 0L
        var delivered = false
        var inspectedImage = false
        var waiting = false
        var reported = false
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

    override fun onDestroy() {
        connected = false
        configurationChanged = null
        cancel()
        reader.shutdown()
        PaymentBuffer.changed?.invoke()
        super.onDestroy()
    }

    private fun cancel() {
        visit = null
        scheduled = false
        main.removeCallbacks(inspect)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        val pkg = event.packageName?.toString() ?: return
        val grant = PaymentBuffer.pageGrant(this, pkg) ?: return
        if (event.windowId < 0) return
        if (event.eventType == AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) {
            val name = event.className?.toString() ?: return
            if (!PaymentResults.supports(pkg, name)) {
                if (event.windowId != visit?.window || !name.startsWith("android.")) cancel()
                return
            }
            val remittance = PaymentResults.transferPage(pkg, name)
            if (event.windowId != visit?.window || pkg != visit?.pkg || remittance != visit?.remittance) {
                cancel()
                visit = Visit(pkg, event.windowId, grant, remittance)
            }
        }
        val v = visit ?: return
        if (v.pkg != pkg || v.window != event.windowId || v.delivered || reading || scheduled) return
        // Some checkout containers present the receipt in the same window
        // after authentication. Throttle later content events, don't poll.
        val elapsed = SystemClock.uptimeMillis() - v.checkedAt
        schedule(if (v.attempts < 3) 210L else maxOf(210L, 1200L - elapsed))
    }

    private var scheduled = false
    private fun schedule(delay: Long = 210L) {
        if (scheduled) return
        scheduled = true
        main.postDelayed(inspect, delay)
    }
    private fun current(v: Visit): Boolean = visit === v &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked &&
        PaymentBuffer.pageGrant(this, v.pkg) == v.grant

    private fun inspect(v: Visit) {
        scheduled = false
        if (reading || !current(v)) return
        reading = true
        v.attempts++
        v.checkedAt = SystemClock.uptimeMillis()
        reader.execute {
            val nodes = runCatching { visibleFields(v) }.getOrNull()
            val result = nodes?.let { PaymentResults.event(v.pkg, it, v.remittance) }
            main.post {
                reading = false
                if (current(v)) {
                    when {
                        result is PaymentResult -> deliver(v,result)
                        result === WaitingForCollection -> {
                            if (!v.waiting) PaymentBuffer.waiting(this)
                            v.waiting = true
                        }
                        nodes != null && !v.remittance && !PaymentResults.transferText(nodes) &&
                            nodes.none { s -> s.any { it.isDigit() } } &&
                            Build.VERSION.SDK_INT >= 34 &&
                            !v.inspectedImage && PaymentBuffer.pictures(this) -> capture(v)
                        v.attempts < 3 -> schedule()
                        !v.reported && !v.waiting && (nodes != null || v.remittance) -> {
                            v.reported = true
                            PaymentBuffer.report(if (v.remittance ||
                                nodes?.let(PaymentResults::transferText) == true) "unverifiedTransfer" else "incomplete")
                        }
                    }
                } else visit?.let { if (current(it) && !it.delivered) schedule() }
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
                    val s = (n.text ?: n.contentDescription)?.toString()?.trim()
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
                    if (current(v) && !v.delivered) PaymentBuffer.report("incomplete")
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
                            else if (current(v) && !v.delivered) PaymentBuffer.report("incomplete")
                        }
                    }
                }
            })
        }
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
