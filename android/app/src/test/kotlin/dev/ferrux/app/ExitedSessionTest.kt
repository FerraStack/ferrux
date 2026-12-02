// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import dev.ferrux.terminal.TerminalKeys
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExitedSessionTest {
    @Test
    fun noticeNamesTheExitCodeOrSignal() {
        assertEquals("Exit code 0", ExitNotice.status(0))
        assertEquals("Exit code 3", ExitNotice.status(3))
        assertEquals("Exit code 128", ExitNotice.status(128))
        assertEquals("Signal 9", ExitNotice.status(137))
    }

    @Test
    fun noticeFitsNarrowAndHighZoomGridsWithoutSplittingWords() {
        val expected = "Process completed Signal 9 Press Enter to restart Swipe to close"
        for (columns in listOf(40, 24, 13, 10)) {
            val text = ExitNotice.text(137, columns)
            assertTrue(text.startsWith("\u001b[0m\r\n"))
            assertFalse("the notice must not be dimmed", text.contains("\u001b[2m"))
            assertTrue(text.endsWith("\u001b[0m\u001b[?25l"))
            val lines = text.removePrefix("\u001b[0m\r\n")
                .removeSuffix("\u001b[0m\u001b[?25l").split("\r\n")
            assertEquals(expected, lines.joinToString(" "))
            assertTrue("fits $columns columns: $lines", lines.all { it.length <= columns })
        }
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
