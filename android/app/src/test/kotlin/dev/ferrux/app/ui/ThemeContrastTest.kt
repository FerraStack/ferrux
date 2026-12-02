// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The app chrome (settings, drawer, extra keys, setup) must be readable in every bundled
 * colour theme, light or dark: normal-size text needs a 4.5:1 contrast ratio (WCAG AA) on
 * the surfaces it is drawn on. The palettes are the ones in `crates/ferrux-term/src/color.rs`.
 */
class ThemeContrastTest {
    private fun theme(id: String, dark: Boolean, bg: Long, fg: Long, accent: Long, red: Long) = TerminalTheme(
        id = id,
        name = id,
        dark = dark,
        background = Color(0xFF000000 or bg),
        foreground = Color(0xFF000000 or fg),
        cursor = Color(0xFF000000 or fg),
        selection = Color(0xFF000000 or bg),
        accent = Color(0xFF000000 or accent),
        ansi = List(16) { if (it == 1) Color(0xFF000000 or red) else Color(0xFF000000 or fg) },
    )

    private val themes = listOf(
        theme("ferrux-night", true, 0x0e1116, 0xd6dce5, 0xf29e4c, 0xf0717a),
        theme("gruvbox-dark", true, 0x282828, 0xebdbb2, 0xfe8019, 0xcc241d),
        theme("nord", true, 0x2e3440, 0xd8dee9, 0x88c0d0, 0xbf616a),
        theme("dracula", true, 0x282a36, 0xf8f8f2, 0xbd93f9, 0xff5555),
        theme("solarized-dark", true, 0x002b36, 0x839496, 0x268bd2, 0xdc322f),
        theme("solarized-light", false, 0xfdf6e3, 0x657b83, 0x268bd2, 0xdc322f),
    )

    private fun assertReadable(what: String, theme: TerminalTheme, text: Color, on: Color, min: Float = MIN_TEXT_CONTRAST) {
        val ratio = contrastRatio(text, on)
        assertTrue("${theme.id}: $what has contrast $ratio, needs $min", ratio >= min)
    }

    @Test
    fun textIsReadableOnTheSurfacesItSitsOn() {
        for (theme in themes) {
            val c = theme.chrome
            assertReadable("title text on the background", theme, c.foreground, c.background)
            assertReadable("title text on a settings card", theme, c.foreground, c.surface)
            assertReadable("muted text on the background", theme, c.muted, c.background)
            assertReadable("muted text on a settings card", theme, c.muted, c.surface)
            assertReadable("accent text (section headers, buttons) on the background", theme, c.accent, c.background)
            assertReadable("accent text on a settings card", theme, c.accent, c.surface)
            assertReadable("text on an accent fill (button, switch)", theme, c.onAccent, c.accent)
            assertReadable("extra-key label", theme, c.keyLabel, c.extraKeysBackground)
            assertReadable("extra-key label while pressed", theme, c.keyLabel, c.keyPressed)
            assertReadable("exit badge text", theme, c.error, c.surface)
        }
    }

    @Test
    fun selectedLabelsAndBothExitBadgeKindsAreReadableOnThePaintedTints() {
        for (theme in themes) {
            val c = theme.chrome
            assertReadable("selected theme name and caption", theme, c.onSelectedCard, c.selectedCard)
            assertReadable("selected segment text", theme, c.onSelectedSegment, c.selectedSegment)
            assertReadable("selected session name", theme, c.onSelectedDrawerRow, c.selectedDrawerRow)
            for ((name, row) in listOf("unselected" to c.surface, "selected" to c.selectedDrawerRow)) {
                for (code in listOf(0, 3, 137)) {
                    val badge = c.exitBadge(code, row)
                    assertEquals(1f, badge.fill.alpha, 0f)
                    assertReadable("$name exit badge ($code)", theme, badge.text, badge.fill)
                }
            }
        }
    }

    @Test
    fun anArmedKeyKeepsItsLabelReadable() {
        for (theme in themes) {
            val c = theme.chrome
            // CTRL/ALT armed for the next key: accent label on a 28% accent tint (ExtraKeys.kt).
            val tint = androidx.compose.ui.graphics.lerp(c.extraKeysBackground, c.accent, 0.28f)
            val label = c.accent.withContrast(tint, c.extraKeysBackground)
            assertReadable("armed key label", theme, label, tint)
        }
    }

    @Test
    fun colourThatAlreadyContrastsIsLeftAlone() {
        val night = themes.first().chrome
        // The default theme was readable before; its accent and muted text must not move.
        assertEquals(Color(0xFFf29e4c), night.accent)
        assertEquals(Color(0xFFd6dce5), night.foreground)
        val white = Color.White
        assertEquals(white, white.withContrast(Color.Black))
    }

    @Test
    fun theLabelOnAnAccentFillIsTheMoreContrastingOfWhiteAndDark() {
        // Orange is light enough that white on it is unreadable (2.2:1): the label must be dark.
        val orange = Color(0xFFf29e4c)
        assertEquals(DarkOnAccent, orange.bestOf(Color.White, DarkOnAccent))
        assertEquals(Color.White, Color(0xFF1e6fa8).bestOf(Color.White, DarkOnAccent))
    }
}
