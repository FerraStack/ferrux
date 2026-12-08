// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The navigation bar of the Settings window (the painted buttons themselves are measured on the
 * emulator frames, scripts/ci-ui-audit.sh and scripts/test-ci-frame.py): the system draws the
 * three buttons for the device's mode, so the appearance asked for follows the device and not the
 * terminal theme, and a backdrop is painted behind them only where the theme's own background
 * would not carry them.
 */
class SettingsBarsTest {
    // The system's button colours: dark buttons for the light appearance (#44464F measured on
    // API 35; API 30 draws a lighter grey), light buttons for the dark appearance (#C5C6D0).
    private val darkButtons = Color(0xFF666666)
    private val lightButtons = Color(0xFFC5C6D0)

    private fun buttons(systemNight: Boolean) =
        if (lightNavigationBarAppearance(systemNight)) darkButtons else lightButtons

    // The six bundled themes' (dark, background), as in crates/ferrux-term/src/color.rs.
    private val themes = listOf(
        Triple("ferrux-night", true, Color(0xFF0E1116)),
        Triple("gruvbox-dark", true, Color(0xFF282828)),
        Triple("nord", true, Color(0xFF2E3440)),
        Triple("dracula", true, Color(0xFF282A36)),
        Triple("solarized-dark", true, Color(0xFF002B36)),
        Triple("solarized-light", false, Color(0xFFFDF6E3)),
    )

    @Test
    fun aLightDeviceGetsTheLightAppearanceOnEveryTheme() {
        // Dark buttons on a light backdrop, even under a dark terminal theme such as Nord.
        assertTrue(lightNavigationBarAppearance(systemNight = false))
    }

    @Test
    fun aDarkDeviceGetsTheDarkAppearanceOnEveryTheme() {
        assertFalse(lightNavigationBarAppearance(systemNight = true))
    }

    @Test
    fun noStripIsPaintedWhenTheThemeAndTheDeviceAgree() {
        assertNull(navigationBarBackdrop(themeDark = true, systemNight = true))
        assertNull(navigationBarBackdrop(themeDark = false, systemNight = false))
    }

    @Test
    fun aStripInTheDeviceColourIsPaintedWhenTheyDiffer() {
        assertEquals(Color.White, navigationBarBackdrop(themeDark = true, systemNight = false))
        assertEquals(Color.Black, navigationBarBackdrop(themeDark = false, systemNight = true))
    }

    @Test
    fun theButtonsReadOnWhatIsBehindThemInEveryThemeAndDeviceMode() {
        for ((id, dark, background) in themes) {
            for (systemNight in listOf(false, true)) {
                val behind = navigationBarBackdrop(dark, systemNight) ?: background
                val ratio = contrastRatio(buttons(systemNight), behind)
                assertTrue("$id, night=$systemNight: buttons are $ratio:1 on what is behind them", ratio >= 3f)
                assertEquals("what is behind the buttons is opaque", 1f, behind.alpha, 0f)
            }
        }
    }
}
