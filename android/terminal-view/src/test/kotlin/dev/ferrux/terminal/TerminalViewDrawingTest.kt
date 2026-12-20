// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.terminal

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class TerminalViewDrawingTest {
    @Test
    fun terminalClearStaysInsideTheViewAndRestoresTheParentClip() {
        val view = TerminalView(RuntimeEnvironment.getApplication())
        view.layout(0, 0, 240, 300)
        val bitmap = Bitmap.createBitmap(240, 396, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawColor(Color.BLUE)
        canvas.translate(0f, 48f)
        val clip = canvas.clipBounds

        // An AndroidView host can draw into a shared canvas without clipping to its child.
        view.draw(canvas)
        assertEquals(Color.BLUE, bitmap.getPixel(120, 47))
        assertEquals(Color.BLACK, bitmap.getPixel(120, 48))
        assertEquals(Color.BLACK, bitmap.getPixel(120, 347))
        assertEquals(Color.BLUE, bitmap.getPixel(120, 348))
        assertEquals(clip, canvas.clipBounds)
    }
}
