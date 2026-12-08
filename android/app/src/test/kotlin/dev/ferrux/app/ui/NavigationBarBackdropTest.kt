// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.test.assertHeightIsEqualTo
import androidx.compose.ui.test.assertLeftPositionInRootIsEqualTo
import androidx.compose.ui.test.assertTopPositionInRootIsEqualTo
import androidx.compose.ui.test.assertWidthIsEqualTo
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The backdrop strips follow the edge the system puts the three buttons on. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [30, 35], qualifiers = "w800dp-h360dp-land-mdpi")
class NavigationBarBackdropTest {
    @get:Rule
    val compose = createComposeRule()

    private fun show(buttons: WindowInsets) = compose.setContent {
        Box(Modifier.size(640.dp, 320.dp)) { NavigationBarBackdrops(buttons, Color.White) }
    }

    private fun strip(edge: String) = compose.onNodeWithTag("nav-backdrop-$edge")

    /** No strip with any area on [edge]. A zero-size node has no bounds to assert on. */
    private fun assertNothingPainted(edge: String) {
        val painted = compose.onAllNodesWithTag("nav-backdrop-$edge").fetchSemanticsNodes()
            .filter { it.size.width > 0 && it.size.height > 0 }
        assertTrue("the $edge strip takes no space", painted.isEmpty())
    }

    @Test
    fun aBarOnTheRightIsBackedOverItsWholeHeight() {
        show(WindowInsets(top = 24.dp, right = 48.dp))
        strip("end").assertWidthIsEqualTo(48.dp).assertHeightIsEqualTo(320.dp)
            .assertLeftPositionInRootIsEqualTo(592.dp)
        assertNothingPainted("start")
        assertNothingPainted("bottom")
    }

    @Test
    fun aBarOnTheLeftIsBackedOverItsWholeHeight() {
        show(WindowInsets(left = 48.dp, top = 24.dp))
        strip("start").assertWidthIsEqualTo(48.dp).assertHeightIsEqualTo(320.dp)
            .assertLeftPositionInRootIsEqualTo(0.dp)
        assertNothingPainted("end")
        assertNothingPainted("bottom")
    }

    @Test
    fun aBarAtTheBottomIsBackedOverItsWholeWidth() {
        show(WindowInsets(top = 24.dp, bottom = 48.dp))
        strip("bottom").assertWidthIsEqualTo(640.dp).assertHeightIsEqualTo(48.dp)
            .assertTopPositionInRootIsEqualTo(272.dp)
        assertNothingPainted("start")
        assertNothingPainted("end")
    }
}
