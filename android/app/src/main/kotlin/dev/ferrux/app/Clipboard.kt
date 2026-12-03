// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** What happens when a program writes the clipboard with OSC 52. */
enum class ClipboardPolicy {
    /** Ignore the request. */
    OFF,

    /** Ask each time, with a snackbar (the default). */
    ASK,

    /** Copy without asking. */
    ALLOW,
}

/** An OSC 52 clipboard write from [sessionTitle] waiting for the user's answer. */
data class ClipboardRequest(
    val sessionId: Long,
    val sessionTitle: String,
    val text: String,
    /** Distinguishes two requests with the same text; set by [ClipboardPrompts]. */
    val serial: Long = 0,
    /** Monotonic milliseconds when the program asked; a request this old is not offered any more. */
    val createdAtMs: Long = 0,
    /** [ClipboardPrompts]'s policy epoch when the program asked; any later policy change voids it. */
    val policyEpoch: Long = 0,
) {
    /** Characters as the user counts them (code points, not UTF-16 units). */
    val length: Int get() = text.codePointCount(0, text.length)
}

/**
 * The pending OSC 52 question and the rules that keep an answer honest. The policy is
 * read again at every step: a request raised under [ClipboardPolicy.ASK] is dropped when
 * the policy changes, and the clipboard is only written for the request that is still
 * pending and still permitted by the policy. A request raised under one policy never
 * survives a later change, even if the change was undone before the UI looked
 * ([policyEpoch] counts the changes themselves, not the value they leave behind).
 *
 * Age: a request that is held back (Settings is open) expires [TTL_MS] after it was asked
 * and is then never shown. Once it is on screen ([markShown]) it stays answerable for as
 * long as it is displayed, so a visible Allow button always works; the snackbar's own
 * (accessibility-scaled) timeout ends the question. The exemption lasts for that one
 * continuous display: when the prompt is taken off the screen unanswered ([markHidden]),
 * the request is judged by its age again the next time it is offered.
 */
class ClipboardPrompts(
    private val policy: () -> ClipboardPolicy,
    private val write: (String) -> Unit,
    private val log: (String) -> Unit = {},
    private val clock: () -> Long = { System.nanoTime() / NANOS_PER_MS },
    /** Counts policy changes; see [FerruxSettings.clipboardPolicyEpoch]. */
    private val policyEpoch: () -> Long = { 0L },
) {
    private val _pending = MutableStateFlow<ClipboardRequest?>(null)

    /** The write waiting for the user's answer. Only the latest one is kept. */
    val pending: StateFlow<ClipboardRequest?> = _pending.asStateFlow()

    private var serial = 0L

    /** Serial of the request currently on screen, or 0. */
    private var shownSerial = 0L

    /** A program asked to set the clipboard to [text]. */
    @Synchronized
    fun onWrite(sessionId: Long, label: String, text: String) {
        when (policy()) {
            ClipboardPolicy.OFF -> log("OSC 52 write from session $sessionId ignored")
            ClipboardPolicy.ALLOW -> write(text)
            ClipboardPolicy.ASK -> _pending.value = ClipboardRequest(sessionId, label, text, ++serial, clock(), policyEpoch())
        }
    }

    /** The user changed the policy: a question asked under an earlier one no longer stands. */
    @Synchronized
    fun onPolicyChanged() {
        val request = _pending.value ?: return
        if (policy() != ClipboardPolicy.ASK || request.policyEpoch != policyEpoch()) _pending.value = null
    }

    /** Whether [request] may still be shown or answered; a request that cannot is discarded. */
    @Synchronized
    fun isCurrent(request: ClipboardRequest): Boolean {
        if (_pending.value != request) return false
        val stands = policy() == ClipboardPolicy.ASK && request.policyEpoch == policyEpoch() &&
            (shownSerial == request.serial || clock() - request.createdAtMs <= TTL_MS)
        if (stands) return true
        _pending.value = null
        return false
    }

    /**
     * The UI is about to show [request]. Returns false (and drops it) when it cannot be
     * offered any more; otherwise the request stays answerable while it is displayed.
     */
    @Synchronized
    fun markShown(request: ClipboardRequest): Boolean {
        if (!isCurrent(request)) return false
        shownSerial = request.serial
        return true
    }

    /**
     * The prompt for [request] left the screen without an answer (Settings covered it, or a
     * newer request replaced it). Its display ends, and so does the exemption from the
     * 60 s age limit: a later offer of the same request is judged by its age again.
     */
    @Synchronized
    fun markHidden(request: ClipboardRequest) {
        if (shownSerial == request.serial) shownSerial = 0
    }

    /** Answers [request]; returns whether the clipboard was written. */
    @Synchronized
    fun answer(request: ClipboardRequest, allow: Boolean): Boolean {
        val current = isCurrent(request)
        if (_pending.value == request) _pending.value = null
        markHidden(request)
        if (!allow || !current) return false
        write(request.text)
        return true
    }

    companion object {
        const val TTL_MS = 60_000L
        private const val NANOS_PER_MS = 1_000_000L
    }
}
