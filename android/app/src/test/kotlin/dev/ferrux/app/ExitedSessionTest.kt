// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import dev.ferrux.terminal.TerminalKeys
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ExitedSessionTest {
    @Test
    fun noticeNamesTheExitCodeOrSignal() {
        assertEquals("exit code 3", ExitNotice.status(3))
        assertEquals("exit code 128", ExitNotice.status(128))
        assertEquals("signal 9", ExitNotice.status(137))
        val text = ExitNotice.text(3)
        assertTrue(text.startsWith("\u001b[0m\r\n"))
        // Two short lines, so a phone-wide grid never breaks a word in half.
        val lines = text.removePrefix("\u001b[0m\r\n\u001b[2m").removeSuffix("\u001b[0m\u001b[?25l").split("\r\n")
        assertEquals(listOf("[Process completed (exit code 3)]", "Press Enter to restart, or swipe to close."), lines)
        assertTrue("fits 45 columns", lines.all { it.length <= 45 })
        assertTrue("hides the cursor", text.endsWith("\u001b[?25l"))
    }

    @Test
    fun enterRestartsEscClosesAndOtherInputIsDropped() {
        val calls = mutableListOf<String>()
        val backend = ExitedSessionBackend(42, onRestart = { calls += "restart" }, onClose = { calls += "close" })
        // None of these may reach the (native) session.
        backend.sendText("ls", 0)
        backend.sendKey(TerminalKeys.UP, 0)
        backend.paste("rm -rf")
        backend.write(byteArrayOf(1, 2))
        assertEquals(emptyList<String>(), calls)

        backend.sendKey(TerminalKeys.ENTER, 0)
        backend.sendText("\n", 0)
        backend.sendKey(TerminalKeys.ESCAPE, 0)
        assertEquals(listOf("restart", "restart", "close"), calls)
    }
}
