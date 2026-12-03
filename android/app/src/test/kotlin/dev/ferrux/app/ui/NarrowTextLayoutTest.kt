// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30, 35], qualifiers = "w400dp-h800dp-mdpi")
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class NarrowTextLayoutTest {
    @get:Rule
    val compose = createComposeRule()

    private fun layoutOf(text: String, substring: Boolean = false): TextLayoutResult {
        val results = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(text, substring = substring, useUnmergedTree = true)
            .performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(results) }
        return results.single()
    }

    private fun assertWhole(text: TextLayoutResult) {
        assertFalse("text overflowed: ${text.layoutInput.text}", text.hasVisualOverflow)
        for (i in 0 until text.lineCount) {
            assertFalse("line ${i + 1} was ellipsized", text.isLineEllipsized(i))
            assertTrue(text.getLineLeft(i) >= -0.5f)
            assertTrue(text.getLineRight(i) <= text.size.width + 0.5f)
        }
        for ((offset, char) in text.layoutInput.text.text.withIndex()) {
            if (char.isWhitespace()) continue
            val bounds = text.getBoundingBox(offset)
            assertTrue("'$char' starts outside the label", bounds.left >= -0.5f && bounds.top >= -0.5f)
            assertTrue("'$char' ends outside the label", bounds.right <= text.size.width + 0.5f &&
                bounds.bottom <= text.size.height + 0.5f)
        }
    }

    @Test
    fun labelsFit320DpTwoRowsIncludingBoldCtrl() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Box(Modifier.width(320.dp)) {
                    ExtraKeysRow(
                        ExtraKeysLayout.Default,
                        StickyModifierState().apply { ctrl = ModState.Locked },
                        onKey = {},
                        onText = {},
                        onAction = {},
                    )
                }
            }
        }
        for (label in listOf("PGUP", "PGDN", "HOME", "CTRL")) {
            val layout = layoutOf(label)
            assertEquals(1, layout.lineCount)
            assertWhole(layout)
        }
    }

    @Test
    fun lockedCtrlFits360DpOneRow() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Box(Modifier.width(360.dp)) {
                    ExtraKeysRow(
                        ExtraKeysLayout.OneRow,
                        StickyModifierState().apply { ctrl = ModState.Locked },
                        onKey = {},
                        onText = {},
                        onAction = {},
                    )
                }
            }
        }
        val layout = layoutOf("CTRL")
        assertEquals(1, layout.lineCount)
        assertWhole(layout)
    }

    @Test
    fun themePreviewKeepsAllFilenamesIntactAt320DpAndLargeFont() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Column(Modifier.width(122.dp)) {
                    TerminalPreview(TerminalTheme.Fallback, Modifier.width(122.dp))
                }
            }
        }
        val layout = layoutOf("README", substring = true)
        assertWhole(layout)
        val source = layout.layoutInput.text.text
        for (file in listOf("src", "README", "run.sh")) {
            val start = source.indexOf(file)
            assertTrue(start >= 0)
            assertEquals(layout.getLineForOffset(start), layout.getLineForOffset(start + file.lastIndex))
        }
    }

    // A 320 dp screen minus the list padding (16 + 16) and the card padding (16 + 16).
    private val settingsCardContent = 256.dp

    @Test
    fun fontSizeSampleShowsTheWholeCommandAtTheLargestSizeWithAnEnlargedSystemFont() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Box(Modifier.width(settingsCardContent)) { FontSizeSample(24, TerminalTheme.Fallback) }
            }
        }
        val layout = layoutOf("echo hello", substring = true)
        assertEquals("~ \$ echo hello", layout.layoutInput.text.text)
        // 14 characters at 24 sp x 1.5 x 0.6 em need 302 dp; the card has 232 dp: it has to wrap.
        assertTrue("the sample should wrap, not clip", layout.lineCount > 1)
        assertWhole(layout)
        // A word is never split by the wrap.
        val source = layout.layoutInput.text.text
        for (word in listOf("echo", "hello")) {
            val start = source.indexOf(word)
            assertEquals(layout.getLineForOffset(start), layout.getLineForOffset(start + word.lastIndex))
        }
    }

    @Test
    fun fontSizeSampleStaysOnOneLineWhenItFits() {
        compose.setContent {
            Box(Modifier.width(settingsCardContent)) { FontSizeSample(13, TerminalTheme.Fallback) }
        }
        val layout = layoutOf("echo hello", substring = true)
        assertEquals(1, layout.lineCount)
        assertWhole(layout)
    }

    @Test
    fun keyPreviewCapsKeepEveryLabelWholeInTheOneRowPresetAt320DpAndLargeFont() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Box(Modifier.width(settingsCardContent)) { ExtraKeysPreview(ExtraKeysLayout.OneRow) }
            }
        }
        // 9 caps in 256 dp leave about 24 dp each; "CTRL" at 9 sp x 1.5 needs 32 dp unless it shrinks.
        for (label in listOf("ESC", "TAB", "CTRL", "ALT", "←", "↓", "↑", "→")) {
            val layout = layoutOf(label)
            assertEquals(label, 1, layout.lineCount)
            assertWhole(layout)
        }
    }

    @Test
    fun keyPreviewCapsKeepEveryLabelWholeInTheTwoRowPresetAt320DpAndLargeFont() {
        compose.setContent {
            CompositionLocalProvider(LocalDensity provides Density(1f, 1.5f)) {
                Box(Modifier.width(settingsCardContent)) { ExtraKeysPreview(ExtraKeysLayout.Default) }
            }
        }
        for (label in listOf("ESC", "HOME", "END", "PGUP", "TAB", "CTRL", "ALT", "PGDN")) {
            val layout = layoutOf(label)
            assertEquals(label, 1, layout.lineCount)
            assertWhole(layout)
        }
    }
}
