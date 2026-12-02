// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import dev.ferrux.app.api.ApiRegistry
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The foreground-service notification's text, with the real (English) resources. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class NotificationTextTest {
    private val res = RuntimeEnvironment.getApplication().resources

    private fun sessions(vararg exitCodes: Int?) = exitCodes.mapIndexed { i, code ->
        SessionInfo(id = i + 1L, title = "Session ${i + 1}", exitCode = code)
    }

    @Test
    fun countsSessions() {
        assertEquals("1 session", FerruxService.sessionSummary(res, sessions(null)))
        assertEquals("3 sessions", FerruxService.sessionSummary(res, sessions(null, null, null)))
    }

    @Test
    fun mentionsExitedSessions() {
        assertEquals("2 sessions · 1 exited", FerruxService.sessionSummary(res, sessions(null, 3)))
        assertEquals("1 session · 1 exited", FerruxService.sessionSummary(res, sessions(137)))
    }

    @Test
    fun mentionsWhatOtherAppsRun() {
        val none = ApiRegistry.Holds(keepAlives = 0, processes = 0)
        assertEquals("1 session", FerruxService.notificationText(res, sessions(null), false, none))
        assertEquals(
            "1 session · 1 program for other apps",
            FerruxService.notificationText(res, sessions(null), false, ApiRegistry.Holds(0, 1)),
        )
        assertEquals(
            "2 sessions · 3 programs for other apps",
            FerruxService.notificationText(res, sessions(null, null), false, ApiRegistry.Holds(2, 3)),
        )
        // Keep-alive tokens with nothing running: no "0 programs".
        assertEquals(
            "0 sessions · in use by other apps",
            FerruxService.notificationText(res, sessions(), false, ApiRegistry.Holds(1, 0)),
        )
    }

    @Test
    fun mentionsTheWakeLock() {
        assertEquals("1 session · wake lock held", FerruxService.sessionSummary(res, sessions(null), wakeLockHeld = true))
        assertEquals(
            "2 sessions · 1 exited · wake lock held",
            FerruxService.sessionSummary(res, sessions(1, null), wakeLockHeld = true),
        )
    }
}
