// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.debug

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import dev.ferrux.app.ui.FerruxTheme
import dev.ferrux.app.ui.NativeMissingScreen

/** Renders the real error screen without stripping or re-signing the CI APK. */
class NativeMissingFixtureActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            FerruxTheme {
                NativeMissingScreen(UnsatisfiedLinkError("Native library unavailable (test fixture)."))
            }
        }
    }
}
