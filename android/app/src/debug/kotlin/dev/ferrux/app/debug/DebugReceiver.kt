// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.debug

import android.content.BroadcastReceiver
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.util.Base64
import android.util.Log
import android.view.WindowInsets
import dev.ferrux.app.BootstrapState
import dev.ferrux.app.ClipboardPolicy
import dev.ferrux.app.ExtraKeysPreset
import dev.ferrux.app.FerruxAppNative
import dev.ferrux.app.FerruxApplication
import dev.ferrux.app.FerruxSettings
import dev.ferrux.app.SessionManager
import dev.ferrux.app.ui.ActiveTerminal
import dev.ferrux.app.ui.KeyboardRecheck
import dev.ferrux.app.ui.ModState
import dev.ferrux.app.ui.StickyModifierState
import dev.ferrux.terminal.SnapshotLayout
import dev.ferrux.terminal.TerminalNative
import java.io.File
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch

/**
 * Debug-build test hook: dumps the session state and the visible terminal
 * grid of the current session to `files/debug-screen.txt` (read with
 * `adb shell run-as <pkg> cat files/debug-screen.txt`) and to logcat.
 *
 * ```
 * adb shell am broadcast -a dev.ferrux.debug.DUMP_SCREEN -p dev.ferrux.debug   (dev.ferrux for the emulator test APK)
 * ```
 *
 * Format: one `key=value` header line, then `---`, then the grid text.
 * An optional `scrollRows` integer moves through history before the dump, so CI
 * can read deep scrollback in exact pages without relying on fling timing.
 *
 * It also writes `files/debug-ui.txt`, one `key=value` per line: the terminal
 * view's geometry and selection state ([dev.ferrux.terminal.TerminalView.debugState]),
 * the clipboard text and the settings ([FerruxSettings.debugState]). Newlines in values
 * are written as `\n`.
 *
 * In the header, `view` identifies the on-screen TerminalView (0 if none) and
 * `textSizeSp` its font size, so CI can tell a kept view from a recreated one.
 * `view` mixes in the process id: ART's identity hash is 28 bits seeded from
 * the clock, and a fresh process can otherwise reuse the same hash.
 * `titles=` is the last field (custom names are [dev.ferrux.app.SessionInfo.label]).
 */
class DebugReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TYPE) {
            // CI types commands through the terminal's own input path (what an IME
            // commit calls), so steps that don't test the keyboard don't depend on
            // Gboard's start-up timing. Base64 keeps quoting out of `adb shell`.
            val text = String(Base64.decode(intent.getStringExtra("b64").orEmpty(), Base64.DEFAULT), Charsets.UTF_8)
            ActiveTerminal.view?.get()?.sendText(text)
            return
        }
        if (intent.action == ACTION_SHOW_IME) {
            // Lets CI bring the soft keyboard up before typing, so no keystroke is
            // injected while the IME is still starting.
            ActiveTerminal.view?.get()?.showKeyboard()
            return
        }
        if (intent.action == ACTION_SET_KEYBOARD_RECHECK) {
            // Stretches the delays of the keyboard recheck after Settings closes ("ms" =
            // "first,second"; empty restores the app's own), so a real adb tap can land
            // between the close and the first recheck.
            val ms = intent.getStringExtra("ms").orEmpty()
            KeyboardRecheck.delaysMs = if (ms.isBlank()) longArrayOf(100, 300) else ms.split(',').map { it.trim().toLong() }.toLongArray()
            return
        }
        if (intent.action == ACTION_SET_MODIFIER) {
            // Puts CTRL or ALT in a given state (Off, Once, Locked) without relying on the timing
            // of two adb taps; the gesture itself is covered by StickyModifierStateTest.
            val sticky = ActiveTerminal.view?.get()?.stickyModifiers as? StickyModifierState
            val state = ModState.valueOf(intent.getStringExtra("state") ?: "Off")
            when (intent.getStringExtra("mod")) {
                "CTRL" -> sticky?.ctrl = state
                "ALT" -> sticky?.alt = state
            }
            return
        }
        if (intent.action == ACTION_KEEP_SCREEN_ON) {
            // Stands in for the settings switch until the settings screen exists.
            FerruxSettings.get(context).setKeepScreenOn(intent.getBooleanExtra("on", false))
            return
        }
        if (intent.action == ACTION_OPEN_DRAWER) {
            ActiveTerminal.openDrawer?.invoke()
            return
        }
        if (intent.action == ACTION_SET_UI_FIXTURE) {
            val settings = FerruxSettings.get(context)
            val writes = buildList<Job> {
                intent.getStringExtra("theme")?.let { add(settings.setTheme(it)) }
                intent.getStringExtra("keys")?.let { add(settings.setExtraKeys(ExtraKeysPreset.valueOf(it))) }
                intent.getStringExtra("clipboard")?.let { add(settings.setClipboardWrites(ClipboardPolicy.valueOf(it))) }
                if (intent.hasExtra("font")) add(settings.setFontSize(intent.getFloatExtra("font", 13f)))
                if (intent.hasExtra("closeClean")) {
                    add(settings.setCloseOnCleanExit(intent.getBooleanExtra("closeClean", true)))
                }
            }
            val pending = goAsync()
            CoroutineScope(Dispatchers.Default).launch {
                try {
                    // The screenshot check may cold-start the Activity immediately.
                    writes.joinAll()
                } finally {
                    pending.finish()
                }
            }
            return
        }
        val manager = SessionManager.active
        val sessions = manager?.sessions?.value.orEmpty()
        val current = manager?.current?.value ?: 0L
        var rows = 0
        var cols = 0
        var offset = 0
        var text = ""
        if (current != 0L && FerruxAppNative.loadError == null) {
            if (intent.action == ACTION_DUMP_SCREEN) {
                val scrollRows = intent.getIntExtra("scrollRows", 0)
                if (scrollRows != 0) TerminalNative.scroll(current, scrollRows)
            }
            val header = IntArray(SnapshotLayout.requiredSize(1, 1))
            var buf = header
            var n = TerminalNative.snapshot(current, buf)
            if (n < 0) {
                buf = IntArray(-n)
                n = TerminalNative.snapshot(current, buf)
            }
            if (n >= SnapshotLayout.HEADER_SIZE) {
                rows = buf[SnapshotLayout.H_ROWS]
                cols = buf[SnapshotLayout.H_COLS]
                offset = buf[SnapshotLayout.H_DISPLAY_OFFSET]
            }
            text = TerminalNative.screenText(current).orEmpty()
        }
        val dump = buildString {
            append("sessions=${sessions.size} current=$current rows=$rows cols=$cols offset=$offset")
            // Runs on the main thread, so the view can be read directly.
            val view = ActiveTerminal.view?.get()
            val viewToken = view?.let { v ->
                val hash = System.identityHashCode(v).toLong() and 0x0fff_ffffL
                val pid = android.os.Process.myPid().toLong() and 0xff_ffffL
                hash or (pid shl 28)
            } ?: 0L
            append(" view=").append(viewToken)
            append(" textSizeSp=").append(view?.let { "%.2f".format(Locale.ROOT, it.textSizeSp) } ?: "-")
            // Exit code per session, "-" while running.
            append(" exits=").append(sessions.joinToString("|") { it.exitCode?.toString() ?: "-" })
            val bootstrapped = FerruxAppNative.loadError == null && FerruxAppNative.isBootstrapped()
            append(" bootstrap=").append(if (bootstrapped) "installed" else "missing")
            val setup = (context.applicationContext as? FerruxApplication)?.bootstrap?.state?.value
            append(" setup=").append(setupName(setup))
            append(" titles=").append(sessions.joinToString("|") { it.label })
            append("\n---\n")
            // Without a session, show why setup failed (if it did).
            append(if (current == 0L && setup is BootstrapState.Failed) setup.message else text)
            append('\n')
        }
        File(context.filesDir, "debug-screen.txt").writeText(dump)
        dump.lineSequence().forEach { Log.i(TAG, it) }

        // Runs on the main thread, so the view can be read directly.
        val ui = buildString {
            ActiveTerminal.view?.get()?.let { view ->
                view.debugState().forEach { (k, v) -> append(k).append('=').append(v).append('\n') }
                appendLine("terminalFocused=${view.hasFocus()}")
                appendLine("keyboardRequests=${view.keyboardRequests}")
                appendLine("keyboardRechecks=${KeyboardRecheck.runs}")
                // What each recheck of the latest sequence found when it ran (see KeyboardRecheck).
                KeyboardRecheck.dumpLines().forEach { appendLine(it) }
                appendLine("imeBottom=${view.rootWindowInsets?.getInsets(WindowInsets.Type.ime())?.bottom ?: 0}")
                view.windowInsetsController?.let {
                    appendLine("barAppearance=${it.systemBarsAppearance}")
                }
            }
            val clip = runCatching {
                context.getSystemService(ClipboardManager::class.java)?.primaryClip
                    ?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
            }.getOrNull()
            append("clipboard=").append(clip.orEmpty().replace("\\", "\\\\").replace("\n", "\\n")).append('\n')
            append("settings=").append(FerruxSettings.get(context).debugState()).append('\n')
        }
        File(context.filesDir, "debug-ui.txt").writeText(ui)
        ui.lineSequence().forEach { Log.i(TAG, "ui: $it") }
    }

    private fun setupName(state: BootstrapState?): String = when (state) {
        null -> "none"
        BootstrapState.Idle -> "idle"
        is BootstrapState.Downloading -> "downloading"
        is BootstrapState.Verifying -> "verifying"
        is BootstrapState.Extracting -> "extracting"
        BootstrapState.Finishing -> "finishing"
        BootstrapState.Installed -> "installed"
        is BootstrapState.Failed -> "failed"
    }

    private companion object {
        const val TAG = "FerruxDump"
        const val ACTION_DUMP_SCREEN = "dev.ferrux.debug.DUMP_SCREEN"
        const val ACTION_SHOW_IME = "dev.ferrux.debug.SHOW_IME"
        const val ACTION_TYPE = "dev.ferrux.debug.TYPE"
        const val ACTION_KEEP_SCREEN_ON = "dev.ferrux.debug.KEEP_SCREEN_ON"
        const val ACTION_OPEN_DRAWER = "dev.ferrux.debug.OPEN_DRAWER"
        const val ACTION_SET_KEYBOARD_RECHECK = "dev.ferrux.debug.SET_KEYBOARD_RECHECK"
        const val ACTION_SET_MODIFIER = "dev.ferrux.debug.SET_MODIFIER"
        const val ACTION_SET_UI_FIXTURE = "dev.ferrux.debug.SET_UI_FIXTURE"
    }
}
