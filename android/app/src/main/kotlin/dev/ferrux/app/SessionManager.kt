// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import dev.ferrux.app.ui.TerminalTheme
import dev.ferrux.terminal.SessionEvent
import dev.ferrux.terminal.SnapshotLayout
import dev.ferrux.terminal.TerminalNative
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArraySet
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** UI-facing state of one terminal session. */
data class SessionInfo(
    val id: Long,
    val title: String,
    /** Exit status once the process has ended (128 + signal for signals), else null. */
    val exitCode: Int? = null,
    /** The name given at creation ("Session 2"); a restart goes back to it. */
    val name: String = title,
    /** A name the user chose (drawer > Rename); it wins over [title], which programs set. */
    val customName: String? = null,
) {
    /** What the session is called in the drawer and elsewhere. */
    val label: String get() = customName ?: title
}

/** Pure list operations behind renaming and reordering sessions. */
object SessionList {
    /** A user-entered name, trimmed; blank means "no custom name" (back to the program's title). */
    fun customName(input: String): String? = input.trim().takeIf { it.isNotEmpty() }?.take(MAX_NAME_LENGTH)

    /** [list] with the session [id] moved [delta] places (clamped to the ends); unchanged if absent. */
    fun moved(list: List<SessionInfo>, id: Long, delta: Int): List<SessionInfo> {
        val from = list.indexOfFirst { it.id == id }
        if (from < 0) return list
        val to = (from + delta).coerceIn(0, list.size - 1)
        if (to == from) return list
        return list.toMutableList().apply { add(to, removeAt(from)) }
    }

    const val MAX_NAME_LENGTH = 64
}

/**
 * Kotlin-side registry of the native sessions owned by [FerruxService].
 *
 * A single daemon thread blocks in [TerminalNative.awaitChange], drains per-session
 * events and notifies output listeners, so views redraw only when something changed.
 */
class SessionManager(private val context: Context) {
    private val settings = FerruxSettings.get(context)

    /** Last known working directory of each running session, for restarts. */
    private val lastCwd = ConcurrentHashMap<Long, String>()

    /** Sessions that show an [ExitNotice]; a theme change recolours it (see [setAppearance]). */
    private val noticed: MutableSet<Long> = ConcurrentHashMap.newKeySet()

    private val _sessions = MutableStateFlow<List<SessionInfo>>(emptyList())
    val sessions: StateFlow<List<SessionInfo>> = _sessions.asStateFlow()

    private val _current = MutableStateFlow(0L)

    /** Id of the session shown in the UI, or 0 when there is none. */
    val current: StateFlow<Long> = _current.asStateFlow()

    private val _bells = MutableSharedFlow<Long>(extraBufferCapacity = 16)
    val bells: SharedFlow<Long> = _bells.asSharedFlow()

    private val clipboardPrompts = ClipboardPrompts(
        policy = { settings.clipboardWrites.value },
        write = ::setClipboard,
        log = { Log.i(FerruxApplication.TAG, it) },
        policyEpoch = { settings.clipboardPolicyEpoch.value },
    )

    /**
     * An OSC 52 clipboard write waiting for the user's answer (policy [ClipboardPolicy.ASK]).
     * Only the latest one is kept; it is dropped when the policy changes or after
     * [ClipboardPrompts.TTL_MS].
     */
    val clipboardRequest: StateFlow<ClipboardRequest?> = clipboardPrompts.pending

    private val outputListeners = CopyOnWriteArraySet<Runnable>()
    private val mainHandler = Handler(Looper.getMainLooper())

    init {
        active = this
    }

    @Volatile private var running = true
    private val eventThread = Thread(::eventLoop, "ferrux-events").apply {
        isDaemon = true
        start()
    }

    /** Listeners run on the event thread; they must only post work (e.g. invalidate). */
    fun addOutputListener(listener: Runnable) = outputListeners.add(listener)

    fun removeOutputListener(listener: Runnable) = outputListeners.remove(listener)

    /**
     * Starts the default shell in a new session and makes it current.
     *
     * @throws java.io.IOException if spawning fails
     */
    fun create(rows: Int = 24, cols: Int = 80): Long {
        val id = spawnShell(cwd = null, rows, cols)
        _sessions.update { it + SessionInfo(id, title = "Session ${it.size + 1}") }
        _current.value = id
        // The event thread only drains sessions it knows about; catch anything
        // (e.g. an immediate exit) that happened before the list was updated.
        drainEvents(id)
        return id
    }

    /**
     * Replaces an exited session with a new shell in the directory the old one was
     * last in, at the same place in the list. Returns the new id, or null (with a
     * notice on the old session's screen) if the shell could not be started.
     */
    fun restart(id: Long): Long? {
        val old = _sessions.value.firstOrNull { it.id == id } ?: return null
        val cwd = lastCwd[id]?.takeIf { File(it).isDirectory }
        val newId = try {
            spawnShell(cwd, rows = 24, cols = 80)
        } catch (e: IOException) {
            Log.e(FerruxApplication.TAG, "restart of session $id failed", e)
            TerminalNative.feedLocal(id, "\r\n" + context.getString(R.string.restart_failed, e.message.orEmpty()))
            return null
        }
        _sessions.update { list ->
            list.map { if (it.id == id) SessionInfo(newId, title = old.name, customName = old.customName) else it }
        }
        if (_current.value == id) _current.value = newId
        TerminalNative.destroySession(id)
        lastCwd.remove(id)
        noticed.remove(id)
        drainEvents(newId)
        return newId
    }

    /** Starts the default shell in [cwd] (home if null). */
    private fun spawnShell(cwd: String?, rows: Int, cols: Int): Long {
        val env = FerruxAppNative.defaultEnv()
        val home = env.firstOrNull { it.startsWith("HOME=") }?.substringAfter('=')
            ?.let { File(it) } ?: File(context.filesDir, "home")
        home.mkdirs()
        // $PREFIX/bin/bash -l (via the system linker) once the bootstrap is
        // installed, else /system/bin/sh with argv[0] = "-sh".
        val shell = FerruxAppNative.defaultShellCommand()
        val program = shell[0]
        val arg0 = shell[1].ifEmpty { null }
        val args = shell.copyOfRange(2, shell.size)
        return FerruxAppNative.createSession(
            program, arg0, args, env, cwd ?: home.absolutePath, rows, cols,
        )
    }

    /**
     * Applies colour theme [themeId] and cursor style [cursor] (a SnapshotLayout `CURSOR_*`
     * code) to every session and to the sessions created from now on.
     */
    fun setAppearance(themeId: String, cursor: Int) {
        TerminalNative.setAppearance(0, themeId, cursor)
        for (session in _sessions.value) TerminalNative.setAppearance(session.id, themeId, cursor)
        // An exit notice keeps following the displayed theme, not the one it was written in.
        val colors = ExitNotice.colorSequence(TerminalTheme.byId(themeId))
        for (id in noticed) TerminalNative.feedLocal(id, colors)
    }

    /** Names a session; a blank [name] goes back to the title its program sets. */
    fun rename(id: Long, name: String) {
        updateSession(id) { it.copy(customName = SessionList.customName(name)) }
    }

    /** Moves a session [delta] places in the list (the drawer's order and Ctrl+Alt+1…9). */
    fun move(id: Long, delta: Int) {
        _sessions.update { SessionList.moved(it, id, delta) }
    }

    fun select(id: Long) {
        if (_sessions.value.any { it.id == id }) _current.value = id
    }

    fun kill(id: Long) {
        TerminalNative.destroySession(id)
        lastCwd.remove(id)
        noticed.remove(id)
        _sessions.update { list -> list.filterNot { it.id == id } }
        if (_current.value == id) _current.value = _sessions.value.lastOrNull()?.id ?: 0L
    }

    fun killAll() {
        _sessions.value.forEach { kill(it.id) }
    }

    /** Kills every session and stops the event thread. */
    fun shutdown() {
        if (active === this) active = null
        running = false
        killAll()
        eventThread.interrupt()
    }

    private fun eventLoop() {
        var seq = 0L
        while (running) {
            val next = try {
                TerminalNative.awaitChange(seq, AWAIT_TIMEOUT_MS)
            } catch (e: UnsatisfiedLinkError) {
                Log.e(FerruxApplication.TAG, "native library missing; event loop stopped", e)
                return
            }
            if (next == seq) continue
            seq = next
            for (session in _sessions.value) {
                drainEvents(session.id)
                // A `cd` shows up as output (the next prompt), so this keeps up with it.
                if (session.exitCode == null) TerminalNative.cwd(session.id)?.let { lastCwd[session.id] = it }
            }
            outputListeners.forEach(Runnable::run)
        }
    }

    private fun drainEvents(id: Long) {
        val raw = TerminalNative.pollEvents(id) ?: return
        for (encoded in raw) {
            when (val event = SessionEvent.parse(encoded)) {
                is SessionEvent.Title -> updateSession(id) { it.copy(title = event.title) }
                is SessionEvent.Exited -> {
                    Log.i(FerruxApplication.TAG, "session $id exited with ${event.code}")
                    updateSession(id) { it.copy(exitCode = event.code) }
                    // Give the I/O thread a moment to drain the last output, so the
                    // notice ends up below it.
                    mainHandler.postDelayed({ onExited(id, event.code) }, EXIT_NOTICE_DELAY_MS)
                }
                is SessionEvent.Bell -> _bells.tryEmit(id)
                is SessionEvent.Clipboard -> mainHandler.post { onClipboardWrite(id, event.text) }
                is SessionEvent.Failed -> {
                    Log.e(FerruxApplication.TAG, "session $id failed: ${event.message}")
                    updateSession(id) { it.copy(title = "${it.title} (error)") }
                }
                null -> Unit
            }
        }
    }

    /**
     * Like Termux: a session whose shell exited stays open with its output and a
     * notice (Enter restarts it, a swipe or Esc closes it; see [ExitedSessionBackend]).
     * A clean exit closes the session at once, unless the user turned
     * [FerruxSettings.closeOnCleanExit] off.
     */
    private fun onExited(id: Long, code: Int) {
        if (_sessions.value.none { it.id == id }) return
        if (code == 0 && settings.closeOnCleanExit.value) {
            kill(id)
            return
        }
        // A background session can have a different grid size than the visible view.
        // Read its own columns once on exit, not on the rendering path.
        val needed = -TerminalNative.snapshot(id, IntArray(0))
        if (needed < SnapshotLayout.HEADER_SIZE) return
        val grid = IntArray(needed)
        val written = TerminalNative.snapshot(id, grid)
        val columns = if (written >= SnapshotLayout.HEADER_SIZE) grid[SnapshotLayout.H_COLS] else 24
        val theme = TerminalTheme.byId(settings.theme.value)
        noticed += id
        TerminalNative.feedLocal(id, ExitNotice.colorSequence(theme) + ExitNotice.text(code, columns))
    }

    private inline fun updateSession(id: Long, crossinline change: (SessionInfo) -> SessionInfo) {
        _sessions.update { list -> list.map { if (it.id == id) change(it) else it } }
    }

    /**
     * Any program, even `cat` of an untrusted file, can send OSC 52, so by default the
     * user is asked before it replaces the clipboard (issue #12).
     */
    private fun onClipboardWrite(id: Long, text: String) {
        val session = _sessions.value.firstOrNull { it.id == id } ?: return
        clipboardPrompts.onWrite(id, session.label, text)
    }

    /** Drops a pending question that the new clipboard policy no longer allows. */
    fun clipboardPolicyChanged() = clipboardPrompts.onPolicyChanged()

    /**
     * The UI is about to show [request]: whether it is still pending, permitted by the policy
     * and recent enough. If so it stays answerable for as long as it is displayed.
     */
    fun showClipboardRequest(request: ClipboardRequest): Boolean = clipboardPrompts.markShown(request)

    /** The prompt for [request] left the screen unanswered; see [ClipboardPrompts.markHidden]. */
    fun hideClipboardRequest(request: ClipboardRequest) = clipboardPrompts.markHidden(request)

    /** Answers the pending [clipboardRequest]; the clipboard is written only if it still stands. */
    fun answerClipboard(request: ClipboardRequest, allow: Boolean) {
        clipboardPrompts.answer(request, allow)
    }

    private fun setClipboard(text: String) {
        val clipboard = context.getSystemService(ClipboardManager::class.java)
        clipboard.setPrimaryClip(ClipData.newPlainText("Ferrux", text))
    }

    companion object {
        private const val AWAIT_TIMEOUT_MS = 500
        private const val EXIT_NOTICE_DELAY_MS = 150L

        /** The live manager (owned by [FerruxService]); used by debug tooling. */
        @Volatile
        var active: SessionManager? = null
            private set
    }
}
