// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.debug

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import dev.ferrux.app.ui.FerruxTheme
import dev.ferrux.app.ui.NativeMissingScreen

/** Renders the real error screen without stripping or re-signing the CI APK. */
class NativeMissingFixtureActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Like MainActivity, whose missing-library path has only the fallback dark theme: light icons
        // on transparent bars. The default style follows the device's mode instead, which draws
        // dark icons over this dark screen when the device is in light mode.
        val transparent = android.graphics.Color.TRANSPARENT
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(transparent),
            navigationBarStyle = SystemBarStyle.dark(transparent),
        )
        setContent {
            FerruxTheme {
                NativeMissingScreen(UnsatisfiedLinkError("Native library unavailable (test fixture)."))
            }
        }
    }
}
