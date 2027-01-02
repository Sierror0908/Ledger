package dev.sierror.ledger

/**
 * Standalone deterministic JVM tests for selective bill notification clearing
 * and app-lock authorization / lifecycle gating of plaintext document exports.
 * No Android framework, UI, clock mutation or third-party mocks required.
 */
fun main() {
    checkReplacedLedgerCannotReuseBillTaps()
    checkBillNoticeSelectionAndTaggedSameId()
    checkSpeechDownloadSurvivesLockEnableAndDelayChange()
    checkNoticeQueryAndCancelExceptionsNeverBreakLockOrCancelAll()
    checkExportUnlockedAndMultiWindowOrder()
    checkExportImmediateLockAuthSucceededAndCancelled()
    checkExportGracePeriodAndCredentialActivityTiming()
    checkExportBackgroundStopQueuedAbortAndOpenedWrite()
    checkExportDoubleTapStaleCallbacksTargetSwitchAndDestroy()
    println("LockExportNotice JVM checks passed")
}

private const val SPEECH_DOWNLOAD_ID = 0x58415352

private fun checkReplacedLedgerCannotReuseBillTaps() {
    val path = "bill:20500:planA"
    val routes = BillNoticeRoutes
    check(routes.destination(null, null, path) == null)
    check(routes.destination("old", "old", path) == "notice:$path")
    routes.beginReset()
    // The disk worker has not cleared the old token yet. A notification tap
    // arriving now must not queue a stale destination behind the lock screen.
    check(routes.destination("old", "old", path) == null)
    routes.beginReset()
    routes.finishReset()
    check(routes.destination("old", "old", "plans") == null)
    routes.finishReset()
    check(routes.destination(null, "old", path) == null)
    check(routes.destination("new", "old", path) == null)
    check(routes.destination("new", "new", path) == "notice:$path")
    check(routes.destination("new", "new", "plans") == "plans")
    check(routes.destination("new", "new", null) == null)
}

private fun checkBillNoticeSelectionAndTaggedSameId() {
    val active = listOf(
        ActiveNotice(null, BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planA", BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planB", BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planA", BillNotices.ALARM_ID),
        ActiveNotice(null, BillNotices.TEST_ID),
        ActiveNotice(null, BillNotices.POSTED_ID),
        ActiveNotice(null, SPEECH_DOWNLOAD_ID),
        ActiveNotice("bill:20500:planA", SPEECH_DOWNLOAD_ID),
        ActiveNotice(null, 9999),
    )
    val selected = BillNotices.select(active)
    val expected = listOf(
        ActiveNotice(null, BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planA", BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planB", BillNotices.ALARM_ID),
        ActiveNotice(null, BillNotices.TEST_ID),
        ActiveNotice(null, BillNotices.POSTED_ID),
    )
    check(selected == expected) { "Unexpected selected bill notices: $selected" }

    val cancelled = mutableListOf<ActiveNotice>()
    val ok = BillNotices.clear(
        active = { active },
        cancel = { tag, id -> cancelled += ActiveNotice(tag, id) },
    )
    check(ok)
    check(cancelled == expected) { "Unexpected cancelled notices: $cancelled" }
    check(ActiveNotice(null, SPEECH_DOWNLOAD_ID) !in cancelled)
    check(ActiveNotice("bill:20500:planA", SPEECH_DOWNLOAD_ID) !in cancelled)
    check(ActiveNotice(null, 9999) !in cancelled)
}

private fun checkSpeechDownloadSurvivesLockEnableAndDelayChange() {
    val tray = linkedSetOf(
        ActiveNotice(null, BillNotices.ALARM_ID),
        ActiveNotice("bill:20500:planA", BillNotices.ALARM_ID),
        ActiveNotice(null, BillNotices.POSTED_ID),
        ActiveNotice(null, SPEECH_DOWNLOAD_ID),
    )
    // Enable lock (e.g. -1 -> 0): only bill notices are removed; download stays.
    check(BillNotices.clear(active = { tray.toList() }, cancel = { tag, id -> tray.remove(ActiveNotice(tag, id)) }))
    check(tray == setOf(ActiveNotice(null, SPEECH_DOWNLOAD_ID)))

    // New bill notices arrive while download continues; change delay (0 -> 5).
    tray += ActiveNotice(null, BillNotices.TEST_ID)
    tray += ActiveNotice("bill:20501:planC", BillNotices.ALARM_ID)
    check(BillNotices.clear(active = { tray.toList() }, cancel = { tag, id -> tray.remove(ActiveNotice(tag, id)) }))
    check(tray == setOf(ActiveNotice(null, SPEECH_DOWNLOAD_ID)))
}

private fun checkNoticeQueryAndCancelExceptionsNeverBreakLockOrCancelAll() {
    val fallbackCancelled = mutableListOf<ActiveNotice>()
    val queryFailedOk = BillNotices.clear(
        active = { throw SecurityException("activeNotifications blocked") },
        cancel = { tag, id -> fallbackCancelled += ActiveNotice(tag, id) },
    )
    check(queryFailedOk)
    check(fallbackCancelled == listOf(
        ActiveNotice(null, BillNotices.ALARM_ID),
        ActiveNotice(null, BillNotices.TEST_ID),
        ActiveNotice(null, BillNotices.POSTED_ID),
    ))
    check(fallbackCancelled.none { it.id == SPEECH_DOWNLOAD_ID })

    val partialCancelled = mutableListOf<ActiveNotice>()
    val partialOk = BillNotices.clear(
        active = {
            listOf(
                ActiveNotice("bill:1:A", BillNotices.ALARM_ID),
                ActiveNotice(null, BillNotices.ALARM_ID),
                ActiveNotice(null, BillNotices.TEST_ID),
                ActiveNotice(null, BillNotices.POSTED_ID),
                ActiveNotice(null, SPEECH_DOWNLOAD_ID),
            )
        },
        cancel = { tag, id ->
            if (tag == "bill:1:A") throw IllegalStateException("transient binder failure")
            partialCancelled += ActiveNotice(tag, id)
        },
    )
    check(!partialOk)
    check(partialCancelled == listOf(
        ActiveNotice(null, BillNotices.ALARM_ID),
        ActiveNotice(null, BillNotices.TEST_ID),
        ActiveNotice(null, BillNotices.POSTED_ID),
    ))
}

private fun checkExportUnlockedAndMultiWindowOrder() {
    val payloads = listOf(
        "{\"backup\":true}".encodeToByteArray(),
        "{\"report\":true}".encodeToByteArray(),
        "date,amount\r\n2027-01-01,16.50\r\n".encodeToByteArray(),
        byteArrayOf(0x50, 0x4b, 0x03, 0x04, 0x14, 0x00),
    )
    for ((index, sample) in payloads.withIndex()) {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = sample.copyOf()
        val id = gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(id != null && gate.phase == ExportGate.Phase.PICKING)

        // SAF opens -> onStop while lock is off must keep PICKING alive.
        check(!gate.onStop(locked = false, awaitingCredential = false))
        check(gate.phase == ExportGate.Phase.PICKING)

        // Android delivers onActivityResult before onResume.
        check(gate.onPickerResult(ok = true, target = "content://doc/$index", validScheme = true))
        check(gate.phase == ExportGate.Phase.AWAITING_UNLOCK)
        check(gate.authorizeIfReady(foreground = false, locked = false) == null)

        // onResume -> authorizes once and writes exact bytes.
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)
        check(ticket != null && ticket.id == id && ticket.target == "content://doc/$index")
        check(gate.authorizeIfReady(foreground = true, locked = false) == null)

        val opened = ticket.beginOpen()
        check(opened != null && opened.contentEquals(sample))
        ticket.finish()
        check(buffer.all { it == 0.toByte() })
        check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
        check(!gate.busy && gate.phase == ExportGate.Phase.IDLE)
    }

    // Translucent/multi-window picker where foreground stays true during onActivityResult.
    val gate = ExportGate<String>(maxBytes = 1024)
    val replies = mutableListOf<ExportReply>()
    val buffer = "csv".encodeToByteArray()
    gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
    check(gate.onPickerResult(ok = true, target = "content://doc/mw", validScheme = true))
    val ticket = gate.authorizeIfReady(foreground = true, locked = false)
    check(ticket != null)
    check(ticket.beginOpen()!!.contentEquals("csv".encodeToByteArray()))
    ticket.finish()
    check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
    check(replies == listOf(ExportReply.Saved))
}

private fun checkExportImmediateLockAuthSucceededAndCancelled() {
    // Subcase A: immediate lock -> returns from SAF -> auth succeeds -> writes once.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val original = "{\"ledger\":100}".encodeToByteArray()
        val buffer = original.copyOf()
        val id = gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(id != null)
        // Leaving app to SAF locks AppGate, must NOT cancel PICKING.
        check(!gate.onStop(locked = true, awaitingCredential = false))
        // onActivityResult arrives before onResume while locked.
        check(gate.onPickerResult(ok = true, target = "content://doc/locked-ok", validScheme = true))
        check(gate.authorizeIfReady(foreground = false, locked = true) == null)
        // onResume arrives, immediate lock stays active -> must NOT open output stream.
        check(gate.authorizeIfReady(foreground = true, locked = true) == null)
        check(replies.isEmpty())
        // Authentication succeeds -> released() authorizes once.
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)
        check(ticket != null && ticket.id == id)
        check(gate.authorizeIfReady(foreground = true, locked = false) == null)
        val opened = ticket.beginOpen()
        check(opened != null && opened.contentEquals(original))
        ticket.finish()
        check(buffer.all { it == 0.toByte() })
        check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
    }

    // Subcase B: immediate lock -> user cancels authentication -> never writes, never replays.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "{\"secret\":42}".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(gate.onPickerResult(ok = true, target = "content://doc/locked-cancel", validScheme = true))
        check(gate.authorizeIfReady(foreground = true, locked = true) == null)

        // User presses Back / Cancel on biometric prompt -> denied() cancels awaiting export.
        check(gate.cancelAwaitingUnlock())
        check(!gate.cancelAwaitingUnlock())
        check(buffer.all { it == 0.toByte() })
        check(replies == listOf(ExportReply.Cancelled))
        check(!gate.busy && gate.phase == ExportGate.Phase.IDLE)

        // Later arbitrary unlock must NOT replay the cancelled export.
        check(gate.authorizeIfReady(foreground = true, locked = false) == null)
        check(replies == listOf(ExportReply.Cancelled))
    }
}

private fun checkExportGracePeriodAndCredentialActivityTiming() {
    // Subcase A: grace period still valid on onResume -> released() runs inside gate.resume(),
    // then onResume() calls authorizeIfReady again; must write only once.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "grace-ok".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(gate.onPickerResult(ok = true, target = "content://doc/grace", validScheme = true))
        check(gate.authorizeIfReady(foreground = false, locked = true) == null)
        // Inside onResume -> gate.resume() reveals within grace -> released() calls authorizeIfReady.
        val first = gate.authorizeIfReady(foreground = true, locked = false)
        // Follow-up resumeExport() in onResume must be a no-op.
        val second = gate.authorizeIfReady(foreground = true, locked = false)
        check(first != null && second == null)
        check(first.beginOpen()!!.contentEquals("grace-ok".encodeToByteArray()))
        first.finish()
        check(gate.onWriteComplete(first.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
    }

    // Subcase B: API < 30 ConfirmDeviceCredential triggers onStop(awaitingCredential=true),
    // then credentialResult(true) fires before onResume.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "pin-ok".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(gate.onPickerResult(ok = true, target = "content://doc/pin", validScheme = true))
        // ConfirmDeviceCredential activity starts -> onStop with awaitingCredential=true must keep waiting.
        check(!gate.onStop(locked = true, awaitingCredential = true))
        check(gate.phase == ExportGate.Phase.AWAITING_UNLOCK)
        // credentialResult(true) unlocks gate BEFORE onResume (foreground still false).
        check(gate.authorizeIfReady(foreground = false, locked = false) == null)
        // onResume arrives -> authorizes and writes once.
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)
        check(ticket != null)
        check(ticket.beginOpen()!!.contentEquals("pin-ok".encodeToByteArray()))
        ticket.finish()
        check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
    }

    // Subcase C: API < 30 ConfirmDeviceCredential cancelled -> credentialResult(false) -> denied().
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "pin-cancel".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(gate.onPickerResult(ok = true, target = "content://doc/pin-cancel", validScheme = true))
        check(!gate.onStop(locked = true, awaitingCredential = true))
        check(gate.cancelAwaitingUnlock())
        check(buffer.all { it == 0.toByte() })
        check(replies == listOf(ExportReply.Cancelled))
        check(gate.authorizeIfReady(foreground = true, locked = false) == null)
    }
}

private fun checkExportBackgroundStopQueuedAbortAndOpenedWrite() {
    // Subcase A: leaving app (Home/screen off) while AWAITING_UNLOCK cancels immediately.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "bg-cancel".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(gate.onPickerResult(ok = true, target = "content://doc/bg", validScheme = true))
        check(gate.onStop(locked = true, awaitingCredential = false))
        check(buffer.all { it == 0.toByte() })
        check(replies == listOf(ExportReply.Cancelled))
        check(gate.authorizeIfReady(foreground = true, locked = false) == null)
    }

    // Subcase B: app locks before worker opens output stream -> aborted before open, zero bytes written.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "queued-abort".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(gate.onPickerResult(ok = true, target = "content://doc/queued", validScheme = true))
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        check(gate.onStop(locked = true, awaitingCredential = false))
        check(buffer.all { it == 0.toByte() })
        check(replies == listOf(ExportReply.Cancelled))
        // Worker finally runs -> beginOpen() returns null so openOutputStream is never called.
        check(ticket.beginOpen() == null)
        // Late worker completion cannot deliver a second reply.
        check(!gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Cancelled))
    }

    // Subcase C: worker already opened output stream -> onStop must not falsely cancel or corrupt buffer.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val expected = "already-opened".encodeToByteArray()
        val buffer = expected.copyOf()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(gate.onPickerResult(ok = true, target = "content://doc/opened", validScheme = true))
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        val opened = ticket.beginOpen()
        check(opened != null)
        check(!gate.onStop(locked = true, awaitingCredential = false))
        check(replies.isEmpty())
        check(opened.contentEquals(expected))
        ticket.finish()
        check(buffer.all { it == 0.toByte() })
        check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
    }

    // Subcase D: lock disabled -> onStop does not abort an authorized queued write.
    run {
        val gate = ExportGate<String>(maxBytes = 1024)
        val replies = mutableListOf<ExportReply>()
        val buffer = "unlocked-write".encodeToByteArray()
        gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(gate.onPickerResult(ok = true, target = "content://doc/unlocked", validScheme = true))
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        check(!gate.onStop(locked = false, awaitingCredential = false))
        check(ticket.beginOpen()!!.contentEquals("unlocked-write".encodeToByteArray()))
        ticket.finish()
        check(gate.onWriteComplete(ticket.id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Saved))
    }
}

private fun checkExportDoubleTapStaleCallbacksTargetSwitchAndDestroy() {
    val gate = ExportGate<String>(maxBytes = 8)

    // Locked or background start cancels immediately.
    run {
        val replies = mutableListOf<ExportReply>()
        check(gate.begin("ok".encodeToByteArray(), foreground = true, locked = true, reply = SingleExportReply(replies::add)) == null)
        check(replies == listOf(ExportReply.Cancelled))
        val bgReplies = mutableListOf<ExportReply>()
        check(gate.begin("ok".encodeToByteArray(), foreground = false, locked = false, reply = SingleExportReply(bgReplies::add)) == null)
        check(bgReplies == listOf(ExportReply.Cancelled))
    }

    // External busy and size validation preserve existing error codes.
    run {
        val busyReplies = mutableListOf<ExportReply>()
        check(gate.begin("ok".encodeToByteArray(), foreground = true, locked = false, externalBusy = true, reply = SingleExportReply(busyReplies::add)) == null)
        check(busyReplies.single() is ExportReply.Failed && (busyReplies.single() as ExportReply.Failed).code == "busy")

        for (bad in listOf(null, ByteArray(0), ByteArray(9))) {
            val sizeReplies = mutableListOf<ExportReply>()
            check(gate.begin(bad, foreground = true, locked = false, reply = SingleExportReply(sizeReplies::add)) == null)
            val err = sizeReplies.single() as ExportReply.Failed
            check(err.code == "size")
        }
    }

    // Picker launch failure clears buffer and replies once.
    run {
        val replies = mutableListOf<ExportReply>()
        val buffer = "openfail".encodeToByteArray()
        val id = gate.begin(buffer, foreground = true, locked = false, reply = SingleExportReply(replies::add))!!
        gate.pickerFailed(id)
        gate.pickerFailed(id)
        check(buffer.all { it == 0.toByte() })
        check(replies.size == 1 && (replies.single() as ExportReply.Failed).code == "open")
    }

    // Picker cancel and invalid URI scheme clear buffer and never open stream.
    run {
        val cancelReplies = mutableListOf<ExportReply>()
        val cancelBuf = "cancel".encodeToByteArray()
        gate.begin(cancelBuf, foreground = true, locked = false, reply = SingleExportReply(cancelReplies::add))
        check(!gate.onPickerResult(ok = false, target = "content://doc/ignored", validScheme = true))
        check(cancelBuf.all { it == 0.toByte() })
        check(cancelReplies == listOf(ExportReply.Cancelled))

        val schemeReplies = mutableListOf<ExportReply>()
        val schemeBuf = "scheme".encodeToByteArray()
        gate.begin(schemeBuf, foreground = true, locked = false, reply = SingleExportReply(schemeReplies::add))
        check(!gate.onPickerResult(ok = true, target = "file:///tmp/bad", validScheme = false))
        check(schemeBuf.all { it == 0.toByte() })
        check((schemeReplies.single() as ExportReply.Failed).code == "file")
    }

    // Double tap during PICKING, AWAITING_UNLOCK, and WRITING is rejected without disturbing active request.
    run {
        val firstReplies = mutableListOf<ExportReply>()
        val firstBuf = "first".encodeToByteArray()
        val firstId = gate.begin(firstBuf, foreground = true, locked = false, reply = SingleExportReply(firstReplies::add))!!

        val dup1 = mutableListOf<ExportReply>()
        check(gate.begin("dup1".encodeToByteArray(), foreground = true, locked = false, reply = SingleExportReply(dup1::add)) == null)
        check((dup1.single() as ExportReply.Failed).code == "busy")

        check(gate.onPickerResult(ok = true, target = "content://doc/first", validScheme = true))
        // Stale second picker result while AWAITING_UNLOCK is ignored.
        check(!gate.onPickerResult(ok = true, target = "content://doc/stale", validScheme = true))

        val dup2 = mutableListOf<ExportReply>()
        check(gate.begin("dup2".encodeToByteArray(), foreground = true, locked = false, reply = SingleExportReply(dup2::add)) == null)
        check((dup2.single() as ExportReply.Failed).code == "busy")

        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        check(ticket.target == "content://doc/first")

        val dup3 = mutableListOf<ExportReply>()
        check(gate.begin("dup3".encodeToByteArray(), foreground = true, locked = false, reply = SingleExportReply(dup3::add)) == null)
        check((dup3.single() as ExportReply.Failed).code == "busy")

        // Wrong token completion is ignored.
        check(!gate.onWriteComplete(firstId + 99, ExportReply.Saved))
        check(firstReplies.isEmpty())

        check(ticket.beginOpen()!!.contentEquals("first".encodeToByteArray()))
        ticket.finish()
        check(gate.onWriteComplete(firstId, ExportReply.Saved))
        // Duplicate completion is ignored.
        check(!gate.onWriteComplete(firstId, ExportReply.Saved))
        check(firstReplies == listOf(ExportReply.Saved))
    }

    // Switching target (new route / cancelAwaitingUnlock) then starting a second export writes only new target.
    run {
        val oldReplies = mutableListOf<ExportReply>()
        val oldBuf = "old".encodeToByteArray()
        val oldId = gate.begin(oldBuf, foreground = true, locked = false, reply = SingleExportReply(oldReplies::add))!!
        check(gate.onPickerResult(ok = true, target = "content://doc/old", validScheme = true))
        check(gate.cancelAwaitingUnlock())
        check(oldBuf.all { it == 0.toByte() })
        check(oldReplies == listOf(ExportReply.Cancelled))

        val newReplies = mutableListOf<ExportReply>()
        val newBuf = "new".encodeToByteArray()
        val newId = gate.begin(newBuf, foreground = true, locked = false, reply = SingleExportReply(newReplies::add))!!
        check(newId != oldId)
        check(gate.onPickerResult(ok = true, target = "content://doc/new", validScheme = true))
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        check(ticket.target == "content://doc/new")
        // Stale completion for oldId must not settle new export.
        check(!gate.onWriteComplete(oldId, ExportReply.Failed("file", "stale")))
        check(newReplies.isEmpty())
        check(ticket.beginOpen()!!.contentEquals("new".encodeToByteArray()))
        ticket.finish()
        check(gate.onWriteComplete(newId, ExportReply.Saved))
        check(newReplies == listOf(ExportReply.Saved))
    }

    // Destroy (cancelAll) clears PICKING, AWAITING_UNLOCK, and queued WRITING cleanly with single callback.
    for (stage in listOf("picking", "awaiting", "queued")) {
        val replies = mutableListOf<ExportReply>()
        val buf = stage.take(6).encodeToByteArray()
        val id = gate.begin(buf, foreground = true, locked = false, reply = SingleExportReply(replies::add))!!
        var ticket: ExportGate.WriteTicket<String>? = null
        if (stage == "awaiting" || stage == "queued") {
            check(gate.onPickerResult(ok = true, target = "content://doc/$stage", validScheme = true))
        }
        if (stage == "queued") {
            ticket = gate.authorizeIfReady(foreground = true, locked = false)
            check(ticket != null)
        }
        gate.cancelAll()
        gate.cancelAll()
        check(buf.all { it == 0.toByte() })
        check(replies == listOf(ExportReply.Cancelled))
        check(!gate.busy)
        if (ticket != null) check(ticket.beginOpen() == null)
        check(!gate.onWriteComplete(id, ExportReply.Saved))
        check(replies == listOf(ExportReply.Cancelled))
    }

    // Destruction cannot report a cancellation for an already-open stream.
    // Preserve the real outcome even when finish() beats the main-thread callback.
    for (outcome in listOf(ExportReply.Saved, ExportReply.Failed("file", "write failed"))) {
        val replies = mutableListOf<ExportReply>()
        val bytes = "opened".encodeToByteArray()
        gate.begin(bytes, foreground = true, locked = false, reply = SingleExportReply(replies::add))
        check(gate.onPickerResult(ok = true, target = "content://doc/opened", validScheme = true))
        val ticket = gate.authorizeIfReady(foreground = true, locked = false)!!
        val opened = ticket.beginOpen()!!
        gate.cancelAll()
        check(replies.isEmpty() && opened.decodeToString() == "opened")
        ticket.finish()
        gate.cancelAll()
        check(replies.isEmpty() && bytes.all { it == 0.toByte() })
        check(gate.onWriteComplete(ticket.id, outcome))
        check(!gate.onWriteComplete(ticket.id, outcome))
        check(replies == listOf(outcome) && !gate.busy)
    }

    // Direct SingleExportReply double-delivery guard.
    run {
        var calls = 0
        val single = SingleExportReply { calls++ }
        check(single.deliver(ExportReply.Cancelled))
        check(!single.deliver(ExportReply.Saved))
        check(!single.deliver(ExportReply.Failed("file", "dup")))
        check(calls == 1)
    }
}
