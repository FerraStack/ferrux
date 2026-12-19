// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import dev.ferrux.terminal.TerminalKeys
import org.junit.Assert.assertEquals
import org.junit.Test

/** The CTRL/ALT gesture with a frozen clock: no dependence on how fast two taps arrive. */
class StickyModifierStateTest {
    private var now = 10_000L
    private val sticky = StickyModifierState(uptimeMillis = { now })

    @Test
    fun twoTapsInsideTheWindowLockAndAThirdUnlocks() {
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Once, sticky.ctrl)
        now += 349
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Locked, sticky.ctrl)
        // A locked modifier survives any number of keys.
        repeat(3) { assertEquals(TerminalKeys.MOD_CTRL, sticky.consume()) }
        assertEquals(ModState.Locked, sticky.ctrl)
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Off, sticky.ctrl)
    }

    @Test
    fun switchingShellClearsOneShotAndLockedModifiers() {
        sticky.tap(TerminalKeys.MOD_ALT)
        sticky.tap(TerminalKeys.MOD_CTRL)
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Locked, sticky.ctrl)
        sticky.reset()
        assertEquals(0, sticky.consume())
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Once, sticky.ctrl)
    }

    @Test
    fun slowSecondTapDisarmsInsteadOfLocking() {
        sticky.tap(TerminalKeys.MOD_CTRL)
        now += 350
        sticky.tap(TerminalKeys.MOD_CTRL)
        assertEquals(ModState.Off, sticky.ctrl)
    }

    @Test
    fun onceIsConsumedByTheNextKeyAndAltIsIndependent() {
        sticky.tap(TerminalKeys.MOD_ALT)
        assertEquals(ModState.Off, sticky.ctrl)
        assertEquals(TerminalKeys.MOD_ALT, sticky.consume())
        assertEquals(ModState.Off, sticky.alt)
        assertEquals(0, sticky.consume())
    }
}
