// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.terminal

import android.view.MotionEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Real [MotionEvent]s through [TerminalView.onTouchEvent], with fixed timestamps.
 * Android cancels its own tap when a second pointer lands, but the view's tap
 * counter must also forget the series, or a tap after a quick pinch counts as a
 * double tap and selects a word.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "w800dp-h800dp-mdpi")
class TerminalViewPinchTest {
    private val view = TerminalView(RuntimeEnvironment.getApplication())

    @Test
    fun twoQuickTapsAreADoubleTap() {
        tap(t = 1_000)
        assertEquals(1, view.lastTapCount)
        tap(t = 1_200)
        assertEquals(2, view.lastTapCount)
    }

    @Test
    fun aPinchBetweenTwoTapsBreaksTheSeries() {
        tap(t = 1_000)
        assertEquals(1, view.lastTapCount)

        val before = view.textSizePx
        pinch(startTime = 1_060)
        assertNotEquals("the pinch must have been recognised as a scale", before, view.textSizePx)
        // Same spot, within the double-tap timeout of the first tap: still a first tap.
        tap(t = 1_230)
        assertEquals(1, view.lastTapCount)
    }

    private fun tap(t: Long) {
        touch(t, MotionEvent.ACTION_DOWN, t, listOf(TAP_X to TAP_Y))
        touch(t, MotionEvent.ACTION_UP, t + 20, listOf(TAP_X to TAP_Y))
    }

    /** Two fingers spreading apart around the centre, then lifting; 10 ms between events. */
    private fun pinch(startTime: Long) {
        var now = startTime
        fun at(half: Float) = listOf((CENTRE - half) to TAP_Y, (CENTRE + half) to TAP_Y)
        touch(startTime, MotionEvent.ACTION_DOWN, now, at(100f).take(1))
        now += 10
        touch(startTime, pointerAction(MotionEvent.ACTION_POINTER_DOWN, 1), now, at(100f))
        for (half in listOf(150f, 200f, 250f, 300f, 330f)) {
            now += 10
            touch(startTime, MotionEvent.ACTION_MOVE, now, at(half))
        }
        now += 10
        touch(startTime, pointerAction(MotionEvent.ACTION_POINTER_UP, 1), now, at(330f))
        now += 10
        touch(startTime, MotionEvent.ACTION_UP, now, at(330f).take(1))
    }

    private fun pointerAction(action: Int, index: Int) =
        action or (index shl MotionEvent.ACTION_POINTER_INDEX_SHIFT)

    private fun touch(downTime: Long, action: Int, eventTime: Long, points: List<Pair<Float, Float>>) {
        val props = Array(points.size) { i ->
            MotionEvent.PointerProperties().apply {
                id = i
                toolType = MotionEvent.TOOL_TYPE_FINGER
            }
        }
        val coords = Array(points.size) { i ->
            MotionEvent.PointerCoords().apply {
                x = points[i].first
                y = points[i].second
                pressure = 1f
                size = 1f
            }
        }
        val event = MotionEvent.obtain(downTime, eventTime, action, points.size, props, coords, 0, 0, 1f, 1f, 0, 0, 0, 0)
        try {
            view.onTouchEvent(event)
        } finally {
            event.recycle()
        }
    }

    private companion object {
        const val CENTRE = 400f
        const val TAP_X = 400f
        const val TAP_Y = 300f
    }
}
