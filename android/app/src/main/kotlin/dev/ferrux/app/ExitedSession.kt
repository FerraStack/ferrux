// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import androidx.compose.ui.graphics.toArgb
import dev.ferrux.app.ui.MIN_TEXT_CONTRAST
import dev.ferrux.app.ui.TerminalTheme
import dev.ferrux.app.ui.contrastRatio
import dev.ferrux.app.ui.withContrast
import dev.ferrux.terminal.NativeSessionBackend
import dev.ferrux.terminal.TerminalBackend
import dev.ferrux.terminal.TerminalKeys

/** The notice written into a session whose process has ended. */
object ExitNotice {
    private const val ESC = "\u001b"

    /** "Exit code 3", or "Signal 9" for a process killed by a signal (status 128 + n). */
    fun status(code: Int): String = if (code > 128) "Signal ${code - 128}" else "Exit code $code"

    /**
     * Reset attributes and start below the final output. Wrap the notice on word
     * boundaries in the session's current grid, then hide the cursor. It is drawn in the
     * theme's normal foreground, not SGR dim (which painted it at about 3:1 on the dark
     * themes); a program's own dim text is left alone. When the theme's own foreground is
     * too faint for normal-size text (Solarized Light, 4.13:1), [foreground] (`0xRRGGBB`,
     * see [foregroundFor]) paints just this notice in a passing colour.
     */
    fun text(code: Int, columns: Int, foreground: Int? = null): String = buildString {
        append("$ESC[0m")
        if (foreground != null) {
            append("$ESC[38;2;${(foreground shr 16) and 0xFF};${(foreground shr 8) and 0xFF};${foreground and 0xFF}m")
        }
        append("\r\n")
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

    /**
     * The explicit foreground (`0xRRGGBB`) for the notice in [theme], or null when the
     * theme's default foreground already reaches [MIN_TEXT_CONTRAST] on its background
     * (then the notice keeps following the theme).
     */
    fun foregroundFor(theme: TerminalTheme): Int? {
        if (contrastRatio(theme.foreground, theme.background) >= MIN_TEXT_CONTRAST) return null
        return theme.foreground.withContrast(theme.background).toArgb() and 0xFFFFFF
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
