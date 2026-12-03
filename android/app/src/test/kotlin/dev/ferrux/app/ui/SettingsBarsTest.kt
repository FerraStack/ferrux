// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The navigation bar appearance of the Settings window (the painted buttons are measured on the
 * emulator frames, scripts/ci-ui-audit.sh): the system draws the three buttons for the device's
 * mode, so the scrim behind them follows the device and not the terminal theme.
 */
class SettingsBarsTest {
    @Test
    fun aLightDeviceGetsTheLightAppearanceOnEveryTheme() {
        // Dark buttons on a light scrim, even under a dark terminal theme such as Nord.
        assertTrue(lightNavigationBarAppearance(systemNight = false))
    }

    @Test
    fun aDarkDeviceGetsTheDarkAppearanceOnEveryTheme() {
        assertFalse(lightNavigationBarAppearance(systemNight = true))
    }
}
