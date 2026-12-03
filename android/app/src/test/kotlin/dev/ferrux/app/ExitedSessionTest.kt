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
            assertTrue(text.startsWith("\r\n"))
            assertFalse("the notice must not be dimmed", text.contains("\u001b[2m"))
            assertTrue(text.endsWith("\u001b[?25l"))
            val lines = text.removePrefix("\r\n").removeSuffix("\u001b[?25l").split("\r\n")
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

    private fun colorOf(theme: TerminalTheme) = Color(0xFF000000.toInt() or ExitNotice.color(theme))

    @Test
    fun noticeColourPassesOnEveryTheme() {
        val light = theme(false, 0xfdf6e3, 0x657b83)
        // The raw default foreground is 4.13:1 on this background.
        assertTrue(contrastRatio(light.foreground, light.background) < MIN_TEXT_CONTRAST)
        // The six bundled themes (crates/ferrux-term/src/color.rs).
        val themes = listOf(
            theme(true, 0x0e1116, 0xd6dce5),
            theme(true, 0x282828, 0xebdbb2),
            theme(true, 0x2e3440, 0xd8dee9),
            theme(true, 0x282a36, 0xf8f8f2),
            theme(true, 0x002b36, 0x839496),
            light,
        )
        for (t in themes) {
            val painted = colorOf(t)
            assertTrue("${t.background}: ${contrastRatio(painted, t.background)}", contrastRatio(painted, t.background) >= MIN_TEXT_CONTRAST)
        }
    }

    @Test
    fun noticeFollowsTheDisplayedThemeBothWays() {
        // Exit in Solarized Light, switch to Nord, and back: the text carries no colour of its
        // own (the terminal paints it in its notice slot, which no escape sequence selects), and
        // each theme gets a colour that passes on its own background.
        val light = theme(false, 0xfdf6e3, 0x657b83)
        val nord = theme(true, 0x2e3440, 0xd8dee9)
        val text = ExitNotice.text(3, 40)
        assertFalse("no SGR colour selection in the notice", text.contains("\u001b[3") || text.contains("\u001b[9") || text.contains("\u001b[4"))
        assertFalse("no palette-slot write that a program could also use", text.contains("\u001b]4;"))
        val onLight = colorOf(light)
        val onNord = colorOf(nord)
        assertTrue(contrastRatio(onLight, light.background) >= MIN_TEXT_CONTRAST)
        assertTrue(contrastRatio(onNord, nord.background) >= MIN_TEXT_CONTRAST)
        // The two colours differ: one fixed colour would fail on one of the themes.
        assertTrue(contrastRatio(onLight, nord.background) < MIN_TEXT_CONTRAST)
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
