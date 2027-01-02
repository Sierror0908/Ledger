package dev.sierror.ledger

/** Active notification descriptor decoupled from Android's StatusBarNotification. */
internal data class ActiveNotice(val tag: String?, val id: Int)

// Main-thread only, across Activity recreation. The old token can still be
// present while the reminder worker is retiring a replaced ledger's cards.
internal object BillNoticeRoutes {
    private var pendingResets = 0

    fun beginReset() { pendingResets++ }
    fun finishReset() { pendingResets-- }

    fun destination(currentToken: String?, tappedToken: String?, path: String?): String? {
        if (pendingResets != 0 || currentToken.isNullOrEmpty() || tappedToken != currentToken) return null
        if (path.isNullOrEmpty()) return null
        return if (path == "plans") path else "notice:$path"
    }
}

/**
 * Selective clearing rules for bill notifications.
 * Only clears bill reminder IDs (summary, per-bill tagged, test, posted),
 * preserving unrelated notifications such as speech pack downloads.
 */
internal object BillNotices {
    const val ALARM_ID = 4051
    const val TEST_ID = 4052
    const val POSTED_ID = 4053

    val fixedIds: List<Int> = listOf(ALARM_ID, TEST_ID, POSTED_ID)

    fun isBillNotice(id: Int): Boolean =
        id == ALARM_ID || id == TEST_ID || id == POSTED_ID

    fun select(active: Iterable<ActiveNotice>): List<ActiveNotice> =
        active.filter { isBillNotice(it.id) }.distinct()

    /**
     * Clears only bill notifications by exact (tag, id). Never invokes cancelAll
     * and never throws when active notification inspection or a single cancel fails.
     * If querying active notifications fails, falls back to clearing the known
     * untagged bill IDs only so unrelated notifications remain untouched.
     */
    fun clear(
        active: () -> Iterable<ActiveNotice>,
        cancel: (tag: String?, id: Int) -> Unit,
    ): Boolean {
        val targets = try {
            select(active())
        } catch (_: Exception) {
            fixedIds.map { ActiveNotice(null, it) }
        }
        var complete = true
        for (notice in targets) {
            try {
                cancel(notice.tag, notice.id)
            } catch (_: Exception) {
                complete = false
            }
        }
        return complete
    }
}
