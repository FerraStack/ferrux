// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import dev.ferrux.app.SessionInfo
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class SessionTabsTest {
    @get:Rule val compose = createComposeRule()

    private val sessions = listOf(SessionInfo(17L, "sh"), SessionInfo(42L, "cc", exitCode = 1))

    @Test
    fun selectingUsesSessionIdAndDoesNotRestartAnExitedProcess() {
        val active = mutableStateOf(17L)
        var created = 0
        var managed = 0
        compose.setContent {
            FerruxTheme {
                Box(Modifier.width(360.dp).height(420.dp)) {
                    SessionTabs(sessions, active.value, { active.value = it }, { managed++ }, { created++ })
                }
            }
        }
        compose.onNodeWithContentDescription("Terminal 1, sh").assertIsSelected()
        compose.onNodeWithContentDescription("Terminal 2, cc, exited with status 1").performClick().assertIsSelected()
        assertEquals(42L, active.value)
        assertEquals(0, created)
        compose.onNodeWithContentDescription("Manage sessions").performClick()
        compose.onNodeWithContentDescription("New session").performClick()
        assertEquals(1, created)
        assertEquals(1, managed)
    }

    @Test
    fun terminalGetsTheSpaceBackOnShortScreens() {
        val short = mutableStateOf(false)
        compose.setContent {
            FerruxTheme {
                Box(Modifier.width(320.dp).height(if (short.value) 240.dp else 420.dp)) {
                    SessionTabs(sessions, 17L, {}, {}, {})
                }
            }
        }
        compose.onNodeWithContentDescription("Manage sessions").assertIsDisplayed()
        compose.runOnIdle { short.value = true }
        compose.onNodeWithContentDescription("Manage sessions").assertDoesNotExist()
    }
}
