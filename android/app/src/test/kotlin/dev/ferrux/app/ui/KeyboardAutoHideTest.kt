// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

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
}
