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

    fun add(text: CharSequence?, description: CharSequence?): Boolean {
        fun append(value: CharSequence?): Boolean {
            if (value == null || value.isBlank()) return true
            if (value.length > 320) return false
            val label = value.toString().trim()
            if (visible.lastOrNull() != label) visible.add(label)
            return visible.size <= 96
        }
        return append(text) && append(description)
    }

    fun finish(): List<String>? = visible.takeIf { it.isNotEmpty() }
}
