package dev.sierror.ledger

import java.time.Instant
import java.time.LocalDate
import java.util.BitSet
import java.util.Base64
import java.io.ByteArrayOutputStream
import java.util.zip.DeflaterOutputStream
import java.util.TimeZone

/**
 * Standalone deterministic JVM tests for the production alarm decision code.
 * Compile this file and BillSchedule.kt together and run BillScheduleTestKt.
 * No device, Android framework, clock mutation or third-party mocks required.
 */
fun main() {
    checkPaymentParser()
    checkPaymentWindow()
    checkPaymentChannels()
    checkPaymentResultScenarios()
    val utc = TimeZone.getTimeZone("UTC")
    fun millis(text: String) = Instant.parse(text).toEpochMilli()
    fun ordinal(text: String) = LocalDate.parse(text).toEpochDay().toInt()
    val today = ordinal("2026-12-29")
    fun schedule(
        vararg dates: Int, at: Int = 540, zone: TimeZone = utc, anchor: Int = today - 2,
        quiet: QuietHours = QuietHours()
    ): BillSchedule {
        val bits = BitSet()
        for (day in dates) bits.set(day - anchor)
        return BillSchedule(at, anchor, bits.toByteArray(), zone, quiet)
    }
    val nightly = QuietHours(22 * 60, 7 * 60)
    val daytime = QuietHours(12 * 60, 13 * 60)
    val allDay = QuietHours(450, 450)
    for (minute in 0..1439) {
        check(!QuietHours().contains(minute))
        check(nightly.contains(minute) == (minute < 420 || minute >= 1320))
        check(daytime.contains(minute) == (minute in 720..779))
        check(allDay.contains(minute))
    }
    val midnight = millis("2026-12-29T00:00:00Z")
    check(nightly.skip(midnight, utc))
    check(!nightly.skip(midnight, TimeZone.getTimeZone("Asia/Shanghai")))
    check(!nightly.skip(midnight, utc, test = true))
    check(!allDay.skip(midnight, utc, test = true))

    fun target(id: String, lead: Int, vararg dates: Int): String {
        val bits = BitSet()
        for (date in dates) bits.set(date - today)
        val bytes = ByteArrayOutputStream()
        DeflaterOutputStream(bytes).use { it.write(bits.toByteArray()) }
        return "$id|$lead|${Base64.getEncoder().encodeToString(bytes.toByteArray())}"
    }
    val targets = setOf(target("A", 1, today, today + 10), target("B", 7, today, today + 365))
    fun routes(date: Int, data: Set<String> = targets) = billRoutes(date, today, data) {
        Base64.getDecoder().decode(it)
    }
    check(routes(today, emptySet()).isEmpty()) // Upgrade stays grouped.
    check(routes(today) == listOf("bill:${today + 1}:A", "bill:${today + 7}:B"))
    check(routes(today + 1).isEmpty())
    check(routes(today + 10) == listOf("bill:${today + 11}:A"))
    check(routes(today + 365) == listOf("bill:${today + 372}:B"))
    check(routes(today, setOf("invalid")).isEmpty())

    val gone = schedule()
    val ordinary = schedule(today, today + 1, today + 2)
    val before = millis("2026-12-29T08:59:59Z")
    val due = before + 1000
    val after = due + 900000
    val end = millis("2026-12-30T10:30:00Z")
    val unexpected: () -> Boolean = { error("Unexpected notification") }
    val armed = ordinary.advance(before, gone, BillHistory(), unexpected)
    check(armed.next == today)
    check(ordinary.trigger(today) == due)
    check(ordinary.describe(today).contains("09:00"))
    check(ordinary.advance(before, ordinary, armed, unexpected) == armed)

    // A delayed wake inside quiet hours is consumed, never retried on resume.
    val delayedWake = schedule(today, today + 1, quiet = QuietHours(550, 600))
    val muted = delayedWake.advance(after, ordinary, armed, unexpected)
    check(muted.missed == NO_BILL_DAY && muted.sent == setOf(today))
    check(ordinary.advance(after + 3600000, ordinary, muted, unexpected) == muted)

    for (quiet in listOf(allDay, QuietHours(540, 610), QuietHours(1300, 600))) {
        val disabled = schedule(today, today + 1, quiet = quiet)
        val stopped = disabled.advance(before, ordinary, armed, unexpected)
        check(stopped == BillHistory())
        check(ordinary.advance(after, disabled, stopped, unexpected).next == today + 1)
    }

    // A new same-day bill added after the chosen time is not a missed alarm.
    check(ordinary.advance(after, gone, BillHistory(), unexpected).next == today + 1)
    val earlier = schedule(today, today + 1, at = 420)
    check(earlier.advance(before, ordinary, armed, unexpected).next == today + 1)
    val removed = schedule(today + 1)
    check(removed.advance(after, ordinary, armed, unexpected).next == today + 1)
    check(gone.advance(after, ordinary, armed, unexpected).next == NO_BILL_DAY)

    // Reboot, normal alarm delivery, refresh and clock rollback share one decision.
    var count = 0
    val posted = ordinary.advance(due, ordinary, armed) { count++; true }
    check(count == 1 && posted.next == today + 1 && posted.sent == setOf(today))
    check(ordinary.advance(after, ordinary, posted, unexpected) == posted)
    check(ordinary.advance(before, ordinary, posted, unexpected) == posted)
    val off = gone.advance(after, ordinary, posted, unexpected)
    check(off.next == NO_BILL_DAY && off.missed == NO_BILL_DAY)
    check(ordinary.advance(before, gone, off, unexpected).next == today + 1)

    // Denial or an unavailable notification channel preserves later wake-ups.
    val blocked = ordinary.advance(after, ordinary, armed) { false }
    check(blocked.next == today + 1 && blocked.missed == today)
    val restored = ordinary.advance(after, ordinary, blocked) { count++; true }
    check(restored == posted && count == 2)
    val once = schedule(today)
    val lastFailed = once.advance(after, once, armed) { false }
    check(lastFailed.next == NO_BILL_DAY)
    check(once.advance(after, once, lastFailed) { true }.sent.contains(today))
    check(removed.advance(after, ordinary, blocked, unexpected).missed == NO_BILL_DAY)
    check(gone.advance(after, ordinary, blocked, unexpected).missed == NO_BILL_DAY)

    // A reboot on a later day may send today's notification only, never a burst.
    count = 0
    val delayed = ordinary.advance(end, ordinary, armed) { count++; true }
    check(count == 1 && delayed.next == today + 2)
    check(delayed.missed == today && delayed.sent == setOf(today + 1))
    val late = schedule(today, today + 2)
    val gap = late.advance(end, late, armed, unexpected)
    check(gap.missed == today && gap.next == today + 2)
    val expired = late.advance(millis("2027-01-15T10:30:00Z"), late, gap, unexpected)
    check(expired.missed == NO_BILL_DAY && expired.next == NO_BILL_DAY)

    // A westbound trip changes the local date; the same date stays deduplicated.
    val east = schedule(today, today + 1, today + 2, zone = TimeZone.getTimeZone("Pacific/Kiritimati"))
    val west = schedule(today, today + 1, today + 2, zone = TimeZone.getTimeZone("Pacific/Honolulu"))
    val crossing = millis("2026-12-29T20:00:00Z")
    check(east.localDay(crossing) == today + 1 && west.localDay(crossing) == today)
    val tomorrow = east.advance(crossing, ordinary, posted) { true }
    check(tomorrow.sent == setOf(today, today + 1))
    check(west.advance(crossing, east, tomorrow, unexpected).next == today + 2)
    check(west.trigger(today + 2) == millis("2026-12-31T19:00:00Z"))

    // DST gap, repeated hour, dates before 1970, and the complete bitmap boundary.
    val ny = TimeZone.getTimeZone("America/New_York")
    val spring = ordinal("2027-03-14")
    val autumn = ordinal("2027-11-07")
    val gapClock = schedule(spring, at = 150, zone = ny)
    check(gapClock.trigger(spring) == millis("2027-03-14T07:30:00Z"))
    val overlap = schedule(autumn, at = 90, zone = ny)
    val wake = overlap.trigger(autumn)
    check(wake in millis("2027-11-07T05:30:00Z")..millis("2027-11-07T06:30:00Z"))
    val notified = overlap.advance(wake, overlap, BillHistory(next = autumn)) { true }
    check(overlap.advance(wake + 3600000, overlap, notified, unexpected).sent == setOf(autumn))
    check(gone.localDay(-1) == -1)
    val last = ordinal("2199-12-31")
    val far = schedule(last, anchor = ordinal("1900-01-01"))
    check(far.advance(before, gone, BillHistory(), unexpected).next == last)
    check(far.trigger(last) == millis("2199-12-31T09:00:00Z"))
    check(runCatching { schedule(last + 1) }.isFailure)
    check(runCatching { schedule(today, at = 1440) }.isFailure)
    check(runCatching { schedule(today, at = -1) }.isFailure)
    println("BillSchedule JVM checks passed")
}
