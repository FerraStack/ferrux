// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The OSC 52 question: what may still write the clipboard after the policy or the time moved on. */
class ClipboardPromptsTest {
    private var policy = ClipboardPolicy.ASK
    private var now = 1_000L
    private val written = mutableListOf<String>()
    private val prompts = ClipboardPrompts(policy = { policy }, write = { written += it }, clock = { now })

    private fun ask(text: String = "secret"): ClipboardRequest {
        prompts.onWrite(1, "Session 1", text)
        return requireNotNull(prompts.pending.value)
    }

    @Test
    fun allowWritesOnlyTheRequestThatIsStillPending() {
        val request = ask()
        assertTrue(prompts.answer(request, allow = true))
        assertEquals(listOf("secret"), written)
        assertNull(prompts.pending.value)
        // A second tap on the same prompt must not write again.
        assertFalse(prompts.answer(request, allow = true))
        assertEquals(listOf("secret"), written)
    }

    @Test
    fun dismissAndTimeoutClearTheRequestWithoutWriting() {
        val request = ask()
        assertFalse(prompts.answer(request, allow = false))
        assertNull(prompts.pending.value)
        assertTrue(written.isEmpty())
    }

    @Test
    fun denyAfterAskDropsTheRequestAndRejectsALateAllow() {
        val request = ask()
        policy = ClipboardPolicy.OFF
        prompts.onPolicyChanged()
        assertNull(prompts.pending.value)
        assertFalse(prompts.isCurrent(request))
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun theWriteBoundaryChecksThePolicyEvenIfNobodyToldTheManager() {
        val request = ask()
        policy = ClipboardPolicy.OFF // changed behind our back (e.g. by another component)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
        assertNull(prompts.pending.value)
    }

    @Test
    fun aRequestOlderThanTheTtlIsRejected() {
        val request = ask()
        now += ClipboardPrompts.TTL_MS
        assertTrue("exactly at the limit still stands", prompts.isCurrent(request))
        now += 1
        assertFalse(prompts.isCurrent(request))
        assertNull(prompts.pending.value)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun aNewerRequestReplacesAndInvalidatesTheOlderOne() {
        val first = ask("one")
        val second = ask("one") // same text, a different question
        assertFalse(prompts.answer(first, allow = true))
        assertTrue(written.isEmpty())
        assertNotNull(prompts.pending.value)
        assertTrue(prompts.answer(second, allow = true))
        assertEquals(listOf("one"), written)
    }

    @Test
    fun keepingAskKeepsThePendingRequest() {
        val request = ask()
        prompts.onPolicyChanged()
        assertEquals(request, prompts.pending.value)
    }

    @Test
    fun offIgnoresAndAllowWritesWithoutAsking() {
        policy = ClipboardPolicy.OFF
        prompts.onWrite(1, "Session 1", "a")
        assertNull(prompts.pending.value)
        assertTrue(written.isEmpty())
        policy = ClipboardPolicy.ALLOW
        prompts.onWrite(1, "Session 1", "b")
        assertNull(prompts.pending.value)
        assertEquals(listOf("b"), written)
    }
}
