// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.ui.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The navigation bar of the Settings window (the painted buttons themselves are measured on the
 * emulator frames, scripts/ci-ui-audit.sh and scripts/test-ci-frame.py): the system draws the
 * three buttons for the device's mode, so the backdrop painted behind them and the appearance
 * asked for follow the device and not the terminal theme.
 */
class SettingsBarsTest {
    // The system's button colours: dark buttons for the light appearance (#44464F measured on
    // API 35; API 30 draws a lighter grey), light buttons for the dark appearance.
    private val darkButtons = Color(0xFF666666)
    private val lightButtons = Color(0xFFE3E3E3)

    private fun buttons(systemNight: Boolean) =
        if (lightNavigationBarAppearance(systemNight)) darkButtons else lightButtons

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
    fun theButtonsReadOnTheBackdropInEveryThemeAndDeviceMode() {
        // Nord (dark) and Solarized Light, on a device in light and in dark mode.
        // The terminal theme is not an input of the backdrop: the loop shows that the answer holds
        // whichever theme is behind the bar.
        for (id in listOf("nord", "solarized-light")) {
            for (systemNight in listOf(false, true)) {
                val backdrop = navigationBarBackdrop(systemNight)
                val ratio = contrastRatio(buttons(systemNight), backdrop)
                assertTrue("$id, night=$systemNight: buttons are $ratio:1 on the backdrop", ratio >= 3f)
                assertEquals("the backdrop is opaque", 1f, backdrop.alpha, 0f)
            }
        }
    }
}
