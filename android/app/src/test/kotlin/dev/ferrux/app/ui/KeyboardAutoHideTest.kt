// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The automatic "keep the keyboard hidden" recheck must never cancel a keyboard the user asked for. */
class KeyboardAutoHideTest {
    @Test
    fun anIdleCloseOfSettingsStillAutoHidesARestoredKeyboard() {
        assertTrue(mayAutoHideKeyboard(requestsAtStart = 3, requestsNow = 3))
    }

    @Test
    fun anExplicitShowAfterTheCloseIsNotCancelledByTheDelayedRecheck() {
        assertFalse(mayAutoHideKeyboard(requestsAtStart = 3, requestsNow = 4))
    }

    @Test
    fun theDebugLogHoldsOnlyTheLatestSequenceInTheOrderItRan() {
        val first = KeyboardRecheck.begin()
        KeyboardRecheck.record(first, 1, requestsAtStart = 3, requestsNow = 3, hid = true)
        val run = KeyboardRecheck.begin()
        assertTrue("a new sequence starts with nothing rechecked", KeyboardRecheck.completed.isEmpty())
        // A callback of the earlier sequence that fires late is ignored.
        KeyboardRecheck.record(first, 2, requestsAtStart = 3, requestsNow = 3, hid = true)
        assertTrue(KeyboardRecheck.completed.isEmpty())
        KeyboardRecheck.record(run, 1, requestsAtStart = 3, requestsNow = 4, hid = false)
        KeyboardRecheck.record(run, 2, requestsAtStart = 3, requestsNow = 4, hid = false)
        assertEquals(
            listOf("1:start=3 now=4 hid=false", "2:start=3 now=4 hid=false"),
            KeyboardRecheck.completed,
        )
    }

    // The producer-to-dump contract: the text below is what the UI audit parses
    // (recheck_field in scripts/ci-ui-audit.sh, and its case in scripts/test-ci-ui-audit.sh).
    @Test
    fun theDumpLinesAreTheTextTheAuditParses() {
        val run = KeyboardRecheck.begin()
        assertEquals(
            listOf("keyboardRecheck1=pending", "keyboardRecheck2=pending"),
            KeyboardRecheck.dumpLines(),
        )
        KeyboardRecheck.record(run, 1, requestsAtStart = 3, requestsNow = 3, hid = true)
        assertEquals(
            listOf("keyboardRecheck1=start=3 now=3 hid=true", "keyboardRecheck2=pending"),
            KeyboardRecheck.dumpLines(),
        )
        KeyboardRecheck.record(run, 2, requestsAtStart = 3, requestsNow = 4, hid = false)
        assertEquals(
            listOf("keyboardRecheck1=start=3 now=3 hid=true", "keyboardRecheck2=start=3 now=4 hid=false"),
            KeyboardRecheck.dumpLines(),
        )
    }

    @Test
    fun aNewSequenceNumberIsNeededToReadANewSequence() {
        val before = KeyboardRecheck.runs
        val run = KeyboardRecheck.begin()
        assertEquals(before + 1, run)
        assertEquals(run, KeyboardRecheck.runs)
    }
}
