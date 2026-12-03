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
    private var epoch = 0L
    private val prompts = ClipboardPrompts(
        policy = { policy },
        write = { written += it },
        clock = { now },
        policyEpoch = { epoch },
    )

    /** What [FerruxSettings.setClipboardWrites] does: count the change, then switch. */
    private fun setPolicy(value: ClipboardPolicy) {
        if (value == policy) return
        epoch++
        policy = value
    }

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

    @Test
    fun askDenyAskBeforeTheUiLooksStillVoidsTheEarlierRequest() {
        val request = ask()
        setPolicy(ClipboardPolicy.OFF)
        setPolicy(ClipboardPolicy.ASK) // the UI only ever saw Ask
        assertEquals(ClipboardPolicy.ASK, policy)
        assertFalse(prompts.markShown(request))
        assertNull(prompts.pending.value)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun askDenyAskDropsAPendingQuestionWhenThePolicyChangeIsReported() {
        ask()
        setPolicy(ClipboardPolicy.OFF)
        setPolicy(ClipboardPolicy.ASK)
        prompts.onPolicyChanged()
        assertNull(prompts.pending.value)
        // A program that asks again under the new Ask gets a fresh, valid question.
        val fresh = ask("again")
        assertTrue(prompts.markShown(fresh))
        assertTrue(prompts.answer(fresh, allow = true))
        assertEquals(listOf("again"), written)
    }

    @Test
    fun askDenyAskAfterTheRequestWasShownAlsoVoidsIt() {
        val request = ask()
        assertTrue(prompts.markShown(request))
        setPolicy(ClipboardPolicy.OFF)
        setPolicy(ClipboardPolicy.ASK)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun theNormalDenyAfterAskPathStillDropsTheRequest() {
        val request = ask()
        setPolicy(ClipboardPolicy.OFF)
        prompts.onPolicyChanged()
        assertNull(prompts.pending.value)
        assertFalse(prompts.answer(request, allow = true))
    }

    @Test
    fun aRequestHeldInSettingsForFiftyFiveSecondsStaysAnswerableWhileItIsDisplayed() {
        val request = ask()
        now += 55_000
        assertTrue(prompts.markShown(request))
        // The Long snackbar (10 s, longer with extended action time) runs past the original 60 s.
        now += 8_000
        assertTrue(prompts.isCurrent(request))
        assertTrue(prompts.answer(request, allow = true))
        assertEquals(listOf("secret"), written)
    }

    @Test
    fun reopeningSettingsOverAVisiblePromptEndsItsExemptionFromTheAgeLimit() {
        val request = ask()
        now += 55_000
        assertTrue(prompts.markShown(request))
        // Settings opens over the prompt: the display is cancelled without an answer.
        prompts.markHidden(request)
        now += 15_000 // 70 s after the program asked
        assertFalse("offered again after its deadline", prompts.markShown(request))
        assertNull(prompts.pending.value)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun reopenAndReCloseInsideTheDeadlineOffersTheRequestAgainAndAllowWorks() {
        val request = ask()
        now += 20_000
        assertTrue(prompts.markShown(request))
        prompts.markHidden(request)
        now += 20_000 // 40 s: still inside the 60 s
        assertTrue(prompts.markShown(request))
        // ...and this second continuous display may outlast the original deadline.
        now += 30_000
        assertTrue(prompts.answer(request, allow = true))
        assertEquals(listOf("secret"), written)
    }

    @Test
    fun hidingAnOlderRequestKeepsTheNewerOnesDisplayExemption() {
        val first = ask("one")
        assertTrue(prompts.markShown(first))
        val second = ask("two")
        now += 55_000
        assertTrue(prompts.markShown(second))
        prompts.markHidden(first) // the replaced prompt's cancellation arrives late
        now += 8_000
        assertTrue(prompts.answer(second, allow = true))
        assertEquals(listOf("two"), written)
    }

    @Test
    fun aRequestThatExpiredWhileDeferredIsNeverShown() {
        val request = ask()
        now += ClipboardPrompts.TTL_MS + 1
        assertFalse(prompts.markShown(request))
        assertNull(prompts.pending.value)
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun aRequestNeverShownStillExpiresAtTheWrite() {
        val request = ask()
        now += ClipboardPrompts.TTL_MS + 1
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun showingTheOlderRequestDoesNotExtendTheNewerOne() {
        val first = ask("one")
        assertTrue(prompts.markShown(first))
        val second = ask("two")
        now += ClipboardPrompts.TTL_MS + 1
        // `second` was never shown, so only its own age counts.
        assertFalse(prompts.answer(second, allow = true))
        assertTrue(written.isEmpty())
    }

    @Test
    fun allowStillNeedsThePolicyIdentityAndAskAtTheWriteEvenWhenShown() {
        val request = ask()
        assertTrue(prompts.markShown(request))
        policy = ClipboardPolicy.OFF // changed without anyone counting it
        assertFalse(prompts.answer(request, allow = true))
        assertTrue(written.isEmpty())
    }
}
