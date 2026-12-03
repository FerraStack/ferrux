// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import androidx.compose.ui.graphics.Color
import dev.ferrux.app.ui.MIN_TEXT_CONTRAST
import dev.ferrux.app.ui.TerminalTheme
import dev.ferrux.app.ui.contrastRatio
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

    private fun theme(dark: Boolean, bg: Long, fg: Long) = TerminalTheme(
        id = "t", name = "t", dark = dark,
        background = Color(0xFF000000 or bg), foreground = Color(0xFF000000 or fg),
        cursor = Color(0xFF000000 or fg), selection = Color(0xFF000000 or bg), accent = Color(0xFF000000 or fg),
        ansi = List(16) { Color(0xFF000000 or fg) },
    )

    @Test
    fun solarizedLightNoticeGetsAnExplicitForegroundThatPasses() {
        val light = theme(false, 0xfdf6e3, 0x657b83)
        // The raw default foreground is 4.13:1 on this background.
        assertTrue(contrastRatio(light.foreground, light.background) < MIN_TEXT_CONTRAST)
        val rgb = ExitNotice.foregroundFor(light)!!
        val painted = Color(0xFF000000.toInt() or rgb)
        assertTrue("notice contrast ${contrastRatio(painted, light.background)}", contrastRatio(painted, light.background) >= MIN_TEXT_CONTRAST)

        val text = ExitNotice.text(3, 40, rgb)
        val sgr = "\u001b[38;2;${(rgb shr 16) and 0xFF};${(rgb shr 8) and 0xFF};${rgb and 0xFF}m"
        assertTrue(text.startsWith("\u001b[0m$sgr\r\n"))
        // The colour is scoped to the notice: attributes are reset after it.
        assertTrue(text.endsWith("\u001b[0m\u001b[?25l"))
        assertEquals("exactly one colour sequence", 1, Regex("\u001b\\[38;").findAll(text).count())
    }

    @Test
    fun noticeKeepsFollowingThemesWhoseForegroundAlreadyPasses() {
        for (t in listOf(
            theme(true, 0x0e1116, 0xd6dce5),
            theme(true, 0x282828, 0xebdbb2),
            theme(true, 0x2e3440, 0xd8dee9),
            theme(true, 0x282a36, 0xf8f8f2),
        )) {
            assertEquals(null, ExitNotice.foregroundFor(t))
        }
        assertFalse(ExitNotice.text(3, 40, null).contains("38;2"))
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
