// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import androidx.compose.ui.graphics.toArgb
import dev.ferrux.app.ui.TerminalTheme
import dev.ferrux.app.ui.withContrast
import dev.ferrux.terminal.NativeSessionBackend
import dev.ferrux.terminal.TerminalBackend
import dev.ferrux.terminal.TerminalKeys

/** The notice written into a session whose process has ended. */
object ExitNotice {
    private const val ESC = "\u001b"

    /**
     * The palette slot the notice is drawn in. Cells keep the slot, not a colour, so
     * [colorSequence] recolours an existing notice when the theme changes; the notice never
     * carries a fixed RGB that could become unreadable on the next theme. Only the exited
     * session's slot is touched: its program is gone and nothing else writes it.
     */
    const val FOREGROUND_SLOT = 255

    /** "Exit code 3", or "Signal 9" for a process killed by a signal (status 128 + n). */
    fun status(code: Int): String = if (code > 128) "Signal ${code - 128}" else "Exit code $code"

    /**
     * The colour [FOREGROUND_SLOT] has in [theme]: the theme's foreground, moved only as far as
     * the 4.5:1 text minimum needs on its background (Solarized Light's own is 4.13:1). OSC 4,
     * so it applies to cells already on the screen and follows every later theme change.
     */
    fun colorSequence(theme: TerminalTheme): String {
        val rgb = theme.foreground.withContrast(theme.background).toArgb() and 0xFFFFFF
        fun channel(shift: Int) = "%02x".format((rgb shr shift) and 0xFF).let { it + it }
        return "$ESC]4;$FOREGROUND_SLOT;rgb:${channel(16)}/${channel(8)}/${channel(0)}$ESC\\"
    }

    /**
     * Reset attributes and start below the final output. Wrap the notice on word
     * boundaries in the session's current grid, then hide the cursor. It is drawn in
     * [FOREGROUND_SLOT] (not SGR dim, which painted it at about 3:1 on the dark themes);
     * a program's own text is left alone.
     */
    fun text(code: Int, columns: Int): String = buildString {
        append("$ESC[0m$ESC[38;5;${FOREGROUND_SLOT}m\r\n")
        val lines = listOf("Process completed", status(code), "Press Enter to restart", "Swipe to close")
        lines.forEachIndexed { index, line ->
            if (index > 0) append("\r\n")
            var width = 0
            for (word in line.split(' ')) {
                if (width > 0) {
                    if (width + 1 + word.length > columns) {
                        append("\r\n")
                        width = 0
                    } else {
                        append(' ')
                        width++
                    }
                }
                append(word)
                width += word.length
            }
        }
        append("$ESC[0m$ESC[?25l")
    }
}

/**
 * Shows an exited session (its last screen stays readable and scrollable) but turns
 * input into the notice's choices: Enter restarts the shell, Esc closes the session,
 * and everything else is dropped, since no program reads it any more.
 */
class ExitedSessionBackend(
    val sessionId: Long,
    private val onRestart: () -> Unit,
    private val onClose: () -> Unit,
) : TerminalBackend by NativeSessionBackend(sessionId) {
    override fun sendKey(key: Int, mods: Int): Boolean {
        when (key) {
            TerminalKeys.ENTER -> onRestart()
            TerminalKeys.ESCAPE -> onClose()
        }
        return true
    }

    override fun sendText(text: String, mods: Int) {
        if (text == "\r" || text == "\n") onRestart()
    }

    override fun paste(text: String) = Unit

    override fun write(data: ByteArray) = Unit

    // A swipe only scrolls the scrollback; no program receives arrow keys or mouse events.
    override fun scrollGesture(lines: Int, row: Int, col: Int) = scroll(lines)

    override fun mouseEvent(button: Int, action: Int, row: Int, col: Int, mods: Int): Boolean = false
}
