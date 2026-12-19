// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import dev.ferrux.app.FerruxSettings
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The Settings screen as a screen reader sees it (the pixel checks are in scripts/ci-screenshots.sh). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class SettingsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val tmp = TemporaryFolder()

    private lateinit var scope: CoroutineScope
    private lateinit var settings: FerruxSettings
    private var backs = 0

    @Before
    fun open() {
        scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val store = PreferenceDataStoreFactory.create(scope = scope) { File(tmp.root, "settings.preferences_pb") }
        settings = FerruxSettings(store, scope)
        compose.setContent { FerruxTheme { SettingsScreen(settings, onBack = { backs++ }) } }
    }

    @After
    fun close() = runBlocking { scope.coroutineContext[Job]!!.cancelAndJoin() }

    @Test
    fun theFontSizeSliderHasANameAndItsValue() {
        // Without a name a screen reader announces "slider" and nothing else.
        compose.onNode(hasScrollAction()).performScrollToNode(hasContentDescription("Font size"))
        val slider = compose.onNodeWithContentDescription("Font size").fetchSemanticsNode()
        assertEquals("13 sp", slider.config.getOrNull(SemanticsProperties.StateDescription))
        assertTrue(slider.config.contains(SemanticsProperties.ProgressBarRangeInfo))
    }

    @Test
    fun aboutNamesTheReferenceAndIncludesOfflineLicenses() {
        compose.onNode(hasScrollAction()).performScrollToNode(hasText("Credits and licenses"))
        compose.onNodeWithText("Termux project ↗").assertExists()
        compose.onNodeWithText("Ferrux package sources ↗").assertExists()
        compose.onNodeWithText("Credits and licenses").performClick()
        compose.onNodeWithText("The JetBrains Mono Project Authors", substring = true).assertExists()
        compose.onNodeWithText("Apache License", substring = true).assertExists()
        compose.onNodeWithText("Rust components").assertExists()
        val resources = org.robolectric.RuntimeEnvironment.getApplication().assets
        val index = resources.open("Ferrux-Rust.txt").bufferedReader().use { rustNotices(it.readText()) }
        val emulator = index.single { it.name.startsWith("alacritty_terminal-") }
        assertEquals("Apache-2.0", emulator.license)
        assertTrue(emulator.texts.any { "Apache License" in it })
        assertTrue(index.all { it.url.endsWith("/${it.name}.crate") && it.texts.all(String::isNotBlank) })
    }

    @Test
    fun theBackButtonLeavesSettings() {
        compose.onNodeWithContentDescription("Back").performClick()
        assertEquals(1, backs)
        compose.onNodeWithText("Settings").assertExists()
    }
}
