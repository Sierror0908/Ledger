package dev.sierror.ledger

/** Only an approved result activity can open a read. Content events may refresh
 * that window, but can never grant access to a different app or window. */
internal data class PaymentWindow(
    val pkg: String, val id: Int, val activity: String,
    val remittance: Boolean, val container: Boolean
) {
    companion object {
        fun open(pkg: String, id: Int, activity: String): PaymentWindow? {
            if (id < 0) return null
            val container = PaymentResults.isContainer(pkg, activity)
            if (!container && !PaymentResults.supports(pkg, activity)) return null
            return PaymentWindow(pkg, id, activity, PaymentResults.transferPage(pkg, activity), container)
        }
    }

    fun sameSurface(app: String, window: Int) = app == pkg && id == window

    // Android can report a nested component as a state change before the
    // result's text arrives. Never keep a visit across a new activity.
    fun isChild(app: String, window: Int, name: String) = sameSurface(app, window) &&
        (name.startsWith("android.view.") || name.startsWith("android.widget.") ||
            name.endsWith("Layout") || name.endsWith("View")) &&
        !name.endsWith("WebView")

    fun parse(fields: List<String>): PaymentEvent? =
        PaymentResults.event(pkg, fields, remittance, container)

    fun failure(fields: List<String>?): String =
        if (fields == null) "unreadable" else PaymentResults.failure(fields, remittance, container)

    // Reopening a result with an identical platform order must not add
    // another queue item. Keep conflicts and independent same-price sales.
    fun deliveryId(result: PaymentResult, now: Long): String {
        val row = result.row
        if (result.orderId.isEmpty()) return PaymentParser.id("window:$id:", now, row)
        return PaymentParser.digest("screen|${row.source}|${row.app}|${result.orderId}|${row.fen}|${row.outgoing}")
    }

    // A cashier may also show the PIN prompt in this very window. Even for
    // opt-in image recognition, never capture a shared cashier or store.
    fun mayReadImage(nodes: List<String>): Boolean =
        !container && !remittance && pkg in setOf(PaymentParser.WX, PaymentParser.ALI) &&
            !PaymentResults.transferText(nodes) && nodes.none { s -> s.any { it.isDigit() } } &&
            PaymentResults.fields(nodes, false) != null
}

/** Limits apply to the entire traversal. Never process a partial prefix:
 * an omitted sibling could contain a conflicting amount or a failure state. */
internal class PaymentNodeBuffer {
    private var count = 0
    private val visible = mutableListOf<String>()
    fun enter(depth: Int, children: Int): Boolean =
        ++count <= 320 && depth <= 40 && children in 0..96

    fun add(text: CharSequence?, description: CharSequence?, state: CharSequence? = null): Boolean {
        fun append(value: CharSequence?): Boolean {
            if (value == null || value.isBlank()) return true
            if (value.length > 320) return false
            val label = value.toString().trim()
            if (visible.lastOrNull() != label) visible.add(label)
            return visible.size <= 96
        }
        return append(text) && append(description) && append(state)
    }

    fun finish(): List<String>? = visible.takeIf { it.isNotEmpty() }
}

/** One bounded burst per cashier change. A result can take several frames
 * to replace the confirmation view inside the same window, without another
 * activity transition. Keep the short, existing policy for dedicated pages. */
internal class PaymentReads(private val container: Boolean) {
    private val intervals = longArrayOf(100, 180, 280, 440, 700)
    private var quietReads = 0
    var attempts = 0
        private set

    fun begin() {
        attempts++
        quietReads++
    }

    fun delay(elapsed: Long, changed: Boolean): Long? {
        if (!container || attempts == 0) return ResultTiming.delay(attempts, elapsed, changed)
        if (changed) quietReads = 0
        val interval = when {
            changed && attempts < 3 -> 48L
            changed && attempts < 12 -> 100L
            changed -> 200L
            else -> intervals.getOrNull(quietReads - 1) ?: return null
        }
        return (interval - elapsed).coerceAtLeast(0L)
    }
}

/** Keep only a coarse reason. An empty closing frame must not hide the
 * evidence in the receipt, or an early checkout obscure a later result. */
internal class PaymentFailure {
    private var best = -1
    private var reported = -1
    private val codes = listOf("unreadable", "noSuccess", "incomplete",
        "unverifiedTransfer", "missingAmount", "ambiguousAmount")

    @Synchronized fun observe(code: String) {
        best = maxOf(best, codes.indexOf(code))
    }

    @Synchronized fun pending(): String? {
        if (best <= reported) return null
        reported = best
        return codes[best]
    }
}
