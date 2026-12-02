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
) {
    /** Characters as the user counts them (code points, not UTF-16 units). */
    val length: Int get() = text.codePointCount(0, text.length)
}

/**
 * The pending OSC 52 question and the rules that keep an answer honest. The policy is
 * read again at every step: a request raised under [ClipboardPolicy.ASK] is dropped when
 * the policy changes, and the clipboard is only written for the request that is still
 * pending, still permitted by the policy, and younger than [TTL_MS] (the prompt can be
 * held back while Settings is open, so it must not outlive its question).
 */
class ClipboardPrompts(
    private val policy: () -> ClipboardPolicy,
    private val write: (String) -> Unit,
    private val log: (String) -> Unit = {},
    private val clock: () -> Long = { System.nanoTime() / NANOS_PER_MS },
) {
    private val _pending = MutableStateFlow<ClipboardRequest?>(null)

    /** The write waiting for the user's answer. Only the latest one is kept. */
    val pending: StateFlow<ClipboardRequest?> = _pending.asStateFlow()

    private var serial = 0L

    /** A program asked to set the clipboard to [text]. */
    @Synchronized
    fun onWrite(sessionId: Long, label: String, text: String) {
        when (policy()) {
            ClipboardPolicy.OFF -> log("OSC 52 write from session $sessionId ignored")
            ClipboardPolicy.ALLOW -> write(text)
            ClipboardPolicy.ASK -> _pending.value = ClipboardRequest(sessionId, label, text, ++serial, clock())
        }
    }

    /** The user changed the policy: a question asked under the old one no longer stands. */
    @Synchronized
    fun onPolicyChanged() {
        if (policy() != ClipboardPolicy.ASK) _pending.value = null
    }

    /** Whether [request] may still be shown or answered; a request that cannot is discarded. */
    @Synchronized
    fun isCurrent(request: ClipboardRequest): Boolean {
        if (_pending.value != request) return false
        if (policy() == ClipboardPolicy.ASK && clock() - request.createdAtMs <= TTL_MS) return true
        _pending.value = null
        return false
    }

    /** Answers [request]; returns whether the clipboard was written. */
    @Synchronized
    fun answer(request: ClipboardRequest, allow: Boolean): Boolean {
        val current = isCurrent(request)
        if (_pending.value == request) _pending.value = null
        if (!allow || !current) return false
        write(request.text)
        return true
    }

    companion object {
        const val TTL_MS = 60_000L
        private const val NANOS_PER_MS = 1_000_000L
    }
}
