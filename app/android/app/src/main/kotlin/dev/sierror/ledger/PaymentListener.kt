package dev.sierror.ledger

import android.app.Notification
import android.app.KeyguardManager
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.widget.Toast
import org.json.JSONArray
import org.json.JSONObject

class PaymentListener : NotificationListenerService() {
    companion object {
        var connected = false
            private set
    }

    // Android may keep notification access granted while the listener is
    // detached. A rebind request never changes the user's grant.
    private fun connectionChanged(value: Boolean) {
        if (connected == value) return
        connected = value
        PaymentBuffer.changed?.invoke()
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        connectionChanged(true)
    }

    override fun onListenerDisconnected() {
        connectionChanged(false)
        super.onListenerDisconnected()
        PaymentBuffer.reconnect(this)
    }

    override fun onDestroy() {
        connectionChanged(false)
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val pkg = sbn.packageName
        if (PaymentParser.source(pkg) == null || !PaymentBuffer.enabled(this,pkg)) return
        val n = sbn.notification
        if (n.flags and (Notification.FLAG_GROUP_SUMMARY or Notification.FLAG_ONGOING_EVENT) != 0) return
        if (n.category == Notification.CATEGORY_PROMO || n.category == Notification.CATEGORY_SOCIAL ||
            n.category == Notification.CATEGORY_RECOMMENDATION) return
        runCatching {
            // Contacts can share the display name of a payment service.
            // Do not inspect conversation bodies, even with a matching title.
            val message = n.category == Notification.CATEGORY_MESSAGE ||
                n.extras.containsKey(Notification.EXTRA_MESSAGES) ||
                n.extras.containsKey(Notification.EXTRA_CONVERSATION_TITLE) ||
                n.extras.getString(Notification.EXTRA_TEMPLATE)?.endsWith("MessagingStyle") == true ||
                (Build.VERSION.SDK_INT >= 26 && (n.shortcutId != null ||
                    n.extras.containsKey(Notification.EXTRA_HISTORIC_MESSAGES))) ||
                (Build.VERSION.SDK_INT >= 28 && (n.extras.containsKey(Notification.EXTRA_IS_GROUP_CONVERSATION) ||
                    n.extras.containsKey(Notification.EXTRA_MESSAGING_PERSON)))
            if (message) return
            val title = n.extras.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: return
            if (!PaymentParser.receiptTitle(pkg, title)) return
            val body = (n.extras.getCharSequence(Notification.EXTRA_BIG_TEXT)?.takeUnless { it.isBlank() }
                ?: n.extras.getCharSequence(Notification.EXTRA_TEXT))?.toString().orEmpty()
            if (sbn.postTime <= 0 || sbn.postTime > System.currentTimeMillis()+60_000L) return
            when (val result = PaymentParser.event(pkg, title, body, message)) {
                is PaymentResult -> PaymentBuffer.offer(this,PaymentParser.id(sbn.key,sbn.postTime,result.row,result.orderId),
                    sbn.postTime,result.row,orderId=result.orderId)
                WaitingForCollection -> PaymentBuffer.waiting(this)
                // A shop can use its app name on ordinary delivery updates.
                // Those must not replace the status of an actual payment.
                null -> if (!PaymentParser.storeTitle(pkg, title)) {
                    PaymentBuffer.report(this, "unverifiedNotification")
                }
            }
        }
    }
}

/** Private, bounded receipt queue. No raw notifications, payer IDs or chat content. */
internal object PaymentBuffer {
    var changed: (() -> Unit)? = null
    // Survive process death with one coarse local status, never a trace.
    // No amount, merchant, order, package, class name or text.
    fun report(c: Context, code: String) {
        val p = prefs(c)
        val minute = System.currentTimeMillis() / 60_000L * 60_000L
        if (p.getLong("recentAt",0L) != minute || p.getString("recent","") != code) {
            p.edit().putString("recent",code).putLong("recentAt",minute).apply()
        }
        changed?.invoke()
    }
    private var lastToast = 0L
    private fun feedback(c: Context, text: String, english: String) {
        // Never show an amount, name or account on top of another app.
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastToast < 3000L || c.getSystemService(KeyguardManager::class.java).isKeyguardLocked) return
        lastToast = now
        runCatching {
            val en = c.resources.configuration.locales[0].language == "en"
            Toast.makeText(c, if (en) english else text, Toast.LENGTH_SHORT).show()
        }
    }
    fun waiting(c: Context) {
        val p = prefs(c)
        val now = System.currentTimeMillis() / 60_000L * 60_000L
        if (p.getLong("waiting",0L) == now) return
        p.edit().putLong("waiting",now).apply()
        feedback(c,"转账待对方收款，暂未入账","Awaiting collection. Nothing posted.")
        report(c, "waiting")
    }
    private fun prefs(c: Context) = c.getSharedPreferences("payment-buffer",Context.MODE_PRIVATE)
    private fun selected(c: Context, pkg: String): Boolean {
        val p = prefs(c)
        return PaymentParser.selected(pkg, p.getStringSet("shopApps", null).orEmpty()) { key ->
            p.getBoolean(key, false)
        }
    }
    // This check also runs before the first Flutter launch after an upgrade
    // or reboot. Pre-experiment grants and old queues never enable capture.
    private fun approved(c: Context) = prefs(c).getBoolean("reviewedV2", false)
    fun enabled(c: Context,pkg: String) = approved(c) && selected(c,pkg) &&
        prefs(c).getBoolean("notifications", false)
    fun pageGrant(c: Context, pkg: String): String? {
        val p = prefs(c)
        if (!approved(c) || !selected(c,pkg) || !p.getBoolean("screen", false)) return null
        return p.getString("grant",null)?.takeIf { it.isNotBlank() }
    }
    fun pictures(c: Context) = prefs(c).getBoolean("pictures",false)
    private fun component(c: Context) = ComponentName(c,PaymentListener::class.java)
    private var lastRequest = -60_000L
    fun reconnect(c: Context) {
        if (Build.VERSION.SDK_INT < 24 || PaymentListener.connected ||
            !(enabled(c, PaymentParser.WX) || enabled(c, PaymentParser.ALI) ||
                enabled(c, PaymentParser.UNION) || PaymentParser.SHOPS.keys.any { enabled(c, it) })) return
        val now = android.os.SystemClock.elapsedRealtime()
        if (now - lastRequest < 60_000L) return
        runCatching {
            if (!granted(c)) return
            lastRequest = now
            NotificationListenerService.requestRebind(component(c))
        }
    }
    private fun granted(c: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 27)
            return c.getSystemService(NotificationManager::class.java).isNotificationListenerAccessGranted(component(c))
        return Settings.Secure.getString(c.contentResolver,"enabled_notification_listeners")
            ?.split(':')?.any { ComponentName.unflattenFromString(it)==component(c) } == true
    }
    fun settings(c: Context): Boolean {
        if(Build.VERSION.SDK_INT >= 30 && runCatching {
            c.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS)
                .putExtra(Settings.EXTRA_NOTIFICATION_LISTENER_COMPONENT_NAME,component(c).flattenToString()))
        }.isSuccess) return true
        return runCatching { c.startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }.isSuccess
    }
    fun configure(c: Context, args: Map<*,*>) {
        val p = prefs(c)
        val scope = args["scope"] as String
        require(scope.matches(Regex("[0-9a-f]{32}")))
        val edit=p.edit()
        if(p.getString("scope","")!=scope) edit.clear()
        edit.remove("recent").remove("recentAt").remove("waiting")
        edit.putBoolean("reviewedV2", args["reviewedV2"] == true)
        val shops = (args["shopApps"] as? List<*>)?.filterIsInstance<String>().orEmpty()
            .filter { it in PaymentParser.SHOPS.values }.toSet()
        val shopping = args["shop"] == true && shops.isNotEmpty()
        edit.putString("scope",scope).putBoolean("wx",args["wx"]==true)
            .putBoolean("union",args["union"] == true)
            .putBoolean("shop", shopping)
            .putStringSet("shopApps", if (shopping) shops else emptySet())
            .putBoolean("notifications",args["notifications"] == true)
            .putBoolean("screen",args["screen"] == true)
            .putBoolean("pictures",args["screen"] == true && args["pictures"] == true)
            .putBoolean("ali",args["ali"]==true).putString("grant",args["grant"] as String).apply()
        PaymentResultService.configurationChanged?.invoke()
        reconnect(c)
    }
    private fun queue(c: Context) = JSONArray(prefs(c).getString("rows","[]") ?: "[]")
    fun detach(c: Context) {
        // A personal ledger replacement does not transfer collection grants
        // or unreviewed records from the previous ledger.
        prefs(c).edit().clear().apply()
        PaymentResultService.configurationChanged?.invoke()
    }
    fun offer(c: Context,id: String, posted: Long, row: ParsedPayment,
              screen: Boolean = false, orderId: String = "") {
        val p=prefs(c)
        val list=queue(c)
        for (i in 0 until list.length()) {
            val old = list.getJSONObject(i)
            if (old.getString("id")==id) return
            if ((row.outgoing || row.source == "shop" || row.source == "union") &&
                old.optBoolean("outgoing") == row.outgoing && old.optString("app") == row.app && orderId.isNotEmpty() &&
                old.optString("source") == row.source && old.optString("orderId") == orderId &&
                old.optLong("fen") == row.fen) return
        }
        if (list.length()>=200) {
            p.edit().putBoolean("full",true).apply()
            feedback(c,"待确认已满，请回 Ledger 核对","Review inbox full. Open Ledger.")
            changed?.invoke()
            return
        }
        list.put(JSONObject().put("id",id).put("time",posted).put("source",row.source)
            .put("name",row.merchant).put("fen",row.fen).put("app",row.app)
            .put("strict",row.confident && !row.outgoing && (row.source == "wx" || row.source == "ali"))
            .put("screen",screen).put("orderId",orderId).put("outgoing",row.outgoing)
            .put("grant",p.getString("grant","")))
        val editor = p.edit().putString("rows",list.toString())
        if (row.outgoing) editor.remove("waiting")
        editor.apply()
        if (row.outgoing) feedback(c,"已识别转出，请回 Ledger 核对","Transfer detected. Review in Ledger.")
        else feedback(c,"Ledger 已收到付款结果","Ledger received a payment result.")
        report(c, if (row.outgoing) "transfer" else if (screen) "result" else "notification")
    }
    fun read(c: Context, scope: String): Map<String,Any> {
        val p=prefs(c)
        val same=scope.isNotEmpty() && scope==p.getString("scope","")
        val access = granted(c)
        if (same && access && !PaymentListener.connected) reconnect(c)
        val recentAt = p.getLong("recentAt",0L)
        val now = System.currentTimeMillis()
        val fresh = same && recentAt > 0 && now - recentAt in 0L until 3_600_000L
        val waiting = same && now - p.getLong("waiting",0L) in 0L until 3_600_000L
        if (same && recentAt > 0 && !fresh) p.edit().remove("recent").remove("recentAt").apply()
        if (same && !waiting && p.contains("waiting")) p.edit().remove("waiting").apply()
        return mapOf("granted" to access, "configured" to same,
            "legacy" to (same && !approved(c)),
            "recent" to (if (fresh) p.getString("recent","").orEmpty() else ""),
            "recentAt" to (if (fresh) recentAt else 0L),
            "notificationConnected" to PaymentListener.connected,
            "screenGranted" to PaymentResultService.connected,
            "screenEnabled" to PaymentResultService.enabled(c),
            "canReadPictures" to (Build.VERSION.SDK_INT >= 34),
            "grant" to (if (same) p.getString("grant","").orEmpty() else ""),
            "waiting" to waiting,
            "full" to (same && p.getBoolean("full",false)),
            "rows" to (if(same) p.getString("rows","[]").orEmpty() else "[]"))
    }
    fun consume(c: Context,args: Map<*,*>) {
        val p=prefs(c)
        if(args["scope"]!=p.getString("scope",""))return
        val ids=(args["ids"] as List<*>).toSet()
        val list=queue(c)
        for(i in list.length()-1 downTo 0)if(list.getJSONObject(i).getString("id") in ids)list.remove(i)
        p.edit().putString("rows",list.toString()).putBoolean("full",false).apply()
    }
}
