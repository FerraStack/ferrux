// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import android.content.res.Configuration
import android.media.AudioManager
import android.media.ToneGenerator
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.tappableElement
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsBottomHeight
import androidx.compose.foundation.layout.windowInsetsEndWidth
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.windowInsetsStartWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DrawerDefaults
import androidx.compose.material3.DrawerValue
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalDrawerSheet
import androidx.compose.material3.ModalNavigationDrawer
import androidx.compose.material3.NavigationDrawerItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarData
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDrawerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.ferrux.app.BellMode
import dev.ferrux.app.ExitedSessionBackend
import dev.ferrux.app.FerruxService
import dev.ferrux.app.FerruxSettings
import dev.ferrux.app.R
import dev.ferrux.app.SessionInfo
import dev.ferrux.app.SessionManager
import dev.ferrux.app.SessionShortcut
import dev.ferrux.app.SessionShortcuts
import dev.ferrux.terminal.NativeSessionBackend
import dev.ferrux.terminal.TerminalView
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.launch

/**
 * Top-level UI, Termux-style: the terminal fills the screen edge to edge, the
 * extra-keys row sits above the soft keyboard, and the session drawer opens by
 * swiping from the left edge or with the ☰ extra key.
 */
@Composable
fun FerruxScreen(
    service: FerruxService?,
    onNewSession: () -> Unit,
    onExit: () -> Unit,
) {
    if (service == null) {
        // Binding is asynchronous; show the terminal background meanwhile.
        Box(Modifier.fillMaxSize().background(TerminalColors.Background))
        return
    }
    LaunchedEffect(service) { service.exitRequests.collect { onExit() } }
    SessionsScreen(service.sessions, onNewSession, onExit)
}

@Composable
private fun SessionsScreen(manager: SessionManager, onNewSession: () -> Unit, onExit: () -> Unit) {
    val sessions by manager.sessions.collectAsStateWithLifecycle()
    val currentId by manager.current.collectAsStateWithLifecycle()

    // Hardware-keyboard session shortcuts (Ctrl+Alt+C, ↑/↓, 1…9; see SessionShortcuts).
    val currentOnNewSession by rememberUpdatedState(onNewSession)
    val onShortcut: (Int) -> Boolean = remember(manager) {
        { keyCode ->
            when (val shortcut = SessionShortcuts.of(keyCode)) {
                null -> false
                SessionShortcut.New -> {
                    currentOnNewSession()
                    true
                }
                is SessionShortcut.Move -> {
                    val ids = manager.sessions.value.map { it.id }
                    SessionShortcuts.neighbour(ids, manager.current.value, shortcut.delta)?.let(manager::select)
                    true
                }
                is SessionShortcut.Go -> {
                    manager.sessions.value.getOrNull(shortcut.index)?.let { manager.select(it.id) }
                    true
                }
            }
        }
    }
    val current = sessions.firstOrNull { it.id == currentId }

    val drawerState = rememberDrawerState(DrawerValue.Closed)
    val scope = rememberCoroutineScope()
    val sticky = remember { StickyModifierState() }
    val appContext = LocalContext.current.applicationContext
    val settings = remember(appContext) { FerruxSettings.get(appContext) }
    var terminalView by remember { mutableStateOf<TerminalView?>(null) }
    var settingsOpen by rememberSaveable { mutableStateOf(false) }

    val themeId by settings.theme.collectAsStateWithLifecycle()
    val cursorStyle by settings.cursorStyle.collectAsStateWithLifecycle()
    val cursorBlink by settings.cursorBlink.collectAsStateWithLifecycle()
    val fontSizeSp by settings.fontSizeSp.collectAsStateWithLifecycle()
    val extraKeys by settings.extraKeys.collectAsStateWithLifecycle()
    val sessionTabs by settings.sessionTabs.collectAsStateWithLifecycle()
    val bell by settings.bell.collectAsStateWithLifecycle()

    // Theme and cursor live in the native sessions (FerruxService also applies them, for
    // sessions created without this screen); redraw with the new colours.
    LaunchedEffect(manager, terminalView, themeId, cursorStyle) {
        manager.setAppearance(TerminalTheme.byId(themeId).id, cursorStyle.code)
        terminalView?.invalidate()
    }
    LaunchedEffect(terminalView, cursorBlink) { terminalView?.cursorBlink = cursorBlink }
    // The Settings slider (pinch zoom saves to the same setting).
    LaunchedEffect(terminalView, fontSizeSp) {
        val size = fontSizeSp ?: return@LaunchedEffect
        terminalView?.let { if (it.textSizeSp != size) it.textSizeSp = size }
    }

    // "Keep screen on" (off by default): holds the window's KEEP_SCREEN_ON flag while
    // the terminal is shown.
    val keepScreenOn by settings.keepScreenOn.collectAsStateWithLifecycle()
    val hostView = LocalView.current
    DisposableEffect(hostView, keepScreenOn) {
        hostView.keepScreenOn = keepScreenOn
        onDispose { hostView.keepScreenOn = false }
    }

    // The view survives switching apps, but the soft keyboard goes away with the
    // window. Bring it back on return if it was up when the user left.
    var imeWasVisible by remember { mutableStateOf(false) }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) {
        imeWasVisible = terminalView?.rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true
    }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        val view = terminalView
        if (imeWasVisible && view != null) view.whenWindowFocused { view.showKeyboard() }
        imeWasVisible = false
    }

    // Closing the last session closes the app, like a terminal window.
    LaunchedEffect(manager) {
        var hadSessions = false
        manager.sessions.collect { list ->
            if (list.isNotEmpty()) hadSessions = true else if (hadSessions) onExit()
        }
    }

    // Redraw the terminal whenever the native side reports a change.
    DisposableEffect(manager, terminalView) {
        val view = terminalView
        val listener = Runnable { view?.onScreenUpdated() }
        manager.addOutputListener(listener)
        onDispose { manager.removeOutputListener(listener) }
    }
    val bellMode by rememberUpdatedState(bell)
    LaunchedEffect(manager, terminalView) {
        // Created on the first beep; the emulator in CI, for one, has no audio.
        var tone: ToneGenerator? = null
        try {
            manager.bells.collect { id ->
                if (id != manager.current.value) return@collect
                when (bellMode) {
                    BellMode.VIBRATE -> terminalView?.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    BellMode.BEEP -> {
                        if (tone == null) {
                            tone = runCatching { ToneGenerator(AudioManager.STREAM_NOTIFICATION, BEEP_VOLUME) }.getOrNull()
                        }
                        tone?.startTone(ToneGenerator.TONE_PROP_BEEP, BEEP_MS)
                    }
                    BellMode.SILENT -> Unit
                }
            }
        } finally {
            tone?.release()
        }
    }
    // OSC 52: ask before a program replaces the clipboard.
    val snackbars = remember { SnackbarHostState() }
    val resources = LocalContext.current.resources
    // A pending question must not survive a change of the policy, also while Settings is open.
    // Keyed on the change counter, not the policy: Ask → Deny → Ask must also drop the question.
    val clipboardPolicyEpoch by settings.clipboardPolicyEpoch.collectAsStateWithLifecycle()
    LaunchedEffect(manager, clipboardPolicyEpoch) { manager.clipboardPolicyChanged() }
    LaunchedEffect(manager, settingsOpen) {
        // Leave the request pending while Settings owns the window. In particular,
        // don't queue up an invisible Allow button or expire the prompt behind Settings.
        if (settingsOpen) return@LaunchedEffect
        manager.clipboardRequest.collectLatest { request ->
            if (request == null || !manager.showClipboardRequest(request)) return@collectLatest
            val result = try {
                snackbars.showSnackbar(
                    message = resources.getQuantityString(
                        R.plurals.clipboard_request, request.length, request.sessionTitle, request.length,
                    ),
                    actionLabel = resources.getString(R.string.clipboard_allow),
                    withDismissAction = true,
                    duration = SnackbarDuration.Long,
                )
            } catch (e: CancellationException) {
                // Settings opened over it (or a newer request came): this display is over.
                manager.hideClipboardRequest(request)
                throw e
            }
            manager.answerClipboard(request, allow = result == SnackbarResult.ActionPerformed)
        }
    }
    BackHandler(enabled = drawerState.isOpen && !settingsOpen) { scope.launch { drawerState.close() } }
    // While Settings covers the terminal it must not keep the keyboard focus (a hardware
    // keyboard would type into the shell behind it), nor be read out by a screen reader.
    DisposableEffect(terminalView, settingsOpen) {
        val view = terminalView
        if (settingsOpen && view != null) {
            view.isFocusable = false // also drops the focus it holds
            view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        onDispose {
            if (view != null) {
                view.isFocusable = true
                view.isFocusableInTouchMode = true
                view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
            }
        }
    }
    DisposableEffect(drawerState) {
        ActiveTerminal.openDrawer = { scope.launch { drawerState.open() } }
        onDispose { ActiveTerminal.openDrawer = null }
    }
    // Whether the soft keyboard was up when Settings opened; closing Settings must not
    // bring it back if it was not (rememberSaveable: Settings survives recreation).
    var imeWasUpForSettings by rememberSaveable { mutableStateOf(false) }
    // Settings has been opened and not yet closed with the terminal's state restored; the
    // restore (and its keyboard handling) is for that close only, never for the first attach.
    var settingsRestorePending by rememberSaveable { mutableStateOf(false) }
    val openSettings = {
        settingsRestorePending = true
        terminalView?.let { view ->
            imeWasUpForSettings = view.rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true
            view.context.getSystemService(InputMethodManager::class.java)
                ?.hideSoftInputFromWindow(view.windowToken, 0)
        }
        settingsOpen = true
    }

    ModalNavigationDrawer(
        modifier = if (settingsOpen) Modifier.clearAndSetSemantics { } else Modifier,
        drawerState = drawerState,
        // Dragging is only enabled to close; opening uses the edge strip below
        // so horizontal drags never fight with the terminal.
        gesturesEnabled = drawerState.isOpen,
        drawerContent = {
            SessionDrawer(
                sessions = sessions,
                currentId = currentId,
                onSelect = {
                    manager.select(it)
                    scope.launch { drawerState.close() }
                },
                onKill = manager::kill,
                onRename = manager::rename,
                onMove = manager::move,
                onNew = {
                    onNewSession()
                    scope.launch { drawerState.close() }
                },
                onSettings = {
                    openSettings()
                    scope.launch { drawerState.close() }
                },
            )
        },
    ) {
        Column(
            Modifier
                .fillMaxSize()
                .background(TerminalColors.Background)
                // Status bar, navigation bar, display cutout and the IME: the
                // terminal shrinks above the keyboard and the grid is resized.
                // The tappable-element inset is the navigation bar as far as touches are
                // concerned; it can be taller than the drawing inset (three-button
                // navigation on API 30), which would leave the bottom key row partly under it.
                .windowInsetsPadding(WindowInsets.safeDrawing.union(WindowInsets.tappableElement)),
        ) {
            if (sessionTabs && current != null) {
                SessionTabs(
                    sessions, currentId,
                    onSelect = manager::select,
                    onDrawer = { scope.launch { drawerState.open() } },
                    onNew = onNewSession,
                )
            }
            val closeExited by rememberUpdatedState(
                current?.takeIf { it.exitCode != null }?.let { exited -> { manager.kill(exited.id) } },
            )
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .swipeToClose { closeExited?.invoke() },
            ) {
                if (current != null) {
                    AndroidView(
                        factory = { context ->
                            TerminalView(context).also { view ->
                                view.stickyModifiers = sticky
                                view.setPadding(4.dp.px(context), 2.dp.px(context), 4.dp.px(context), 0)
                                // The saved zoom, applied before the first layout so the pty
                                // is sized once.
                                settings.fontSizeSp.value?.let { view.textSizeSp = it }
                                view.onTextSizeChanged = { settings.setFontSize(view.textSizeSp) }
                                view.onShortcut = { event -> onShortcut(event.keyCode) }
                                terminalView = view
                                ActiveTerminal.view = java.lang.ref.WeakReference(view)
                            }
                        },
                        update = { view ->
                            // A running session talks to its process; an exited one turns
                            // Enter / Esc into restart / close (see ExitedSessionBackend).
                            val exited = current.exitCode != null
                            val shown = when (val b = view.backend) {
                                is ExitedSessionBackend -> exited && b.sessionId == current.id
                                is NativeSessionBackend -> !exited && b.sessionId == current.id
                                else -> false
                            }
                            if (!shown) {
                                sticky.reset()
                                val id = current.id
                                view.backend = if (exited) {
                                    ExitedSessionBackend(
                                        id,
                                        onRestart = { manager.restart(id) },
                                        onClose = { manager.kill(id) },
                                    )
                                } else {
                                    NativeSessionBackend(id)
                                }
                                view.requestFocus()
                            }
                        },
                        onRelease = { if (terminalView === it) terminalView = null },
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                EdgeSwipeStrip(
                    onOpen = { scope.launch { drawerState.open() } },
                    modifier = Modifier.align(Alignment.CenterStart),
                )
            }
            // Transient prompts (the OSC 52 question) get their own space below the
            // terminal, which shrinks while one is shown, so the prompt line the user
            // is typing on stays visible.
            if (!settingsOpen) {
                SnackbarHost(snackbars, modifier = Modifier.fillMaxWidth()) { data ->
                    FerruxSnackbar(data, Modifier.padding(horizontal = 12.dp, vertical = 8.dp))
                }
            }
            ExtraKeysRow(
                layout = ExtraKeysLayout.of(extraKeys),
                sticky = sticky,
                onKey = { code -> terminalView?.sendKey(code) },
                onText = { text -> terminalView?.sendText(text) },
                onAction = { action ->
                    when (action) {
                        ExtraKeyAction.Drawer -> scope.launch { drawerState.open() }
                    }
                },
            )
        }
    }
    if (settingsOpen) {
        SettingsWindow(settings, onClose = { settingsOpen = false })
    }
    // Wait for the modal window to return input focus before restoring terminal focus, to
    // the same terminal. Focusing an editor can make the system restore a keyboard that
    // was hidden, so after a Settings close a hidden keyboard is asked to stay hidden;
    // a keyboard the user asks for meanwhile is left alone (see keepKeyboardHidden).
    LaunchedEffect(settingsOpen, terminalView) {
        val view = terminalView ?: return@LaunchedEffect
        if (settingsOpen || !settingsRestorePending) return@LaunchedEffect
        view.whenWindowFocused {
            if (!settingsOpen && view.isAttachedToWindow) {
                settingsRestorePending = false
                view.requestFocus()
                if (!imeWasUpForSettings) view.keepKeyboardHidden()
            }
        }
    }
}

/** A separate, full-window input and accessibility scope, with no sliding hit-test gap. */
@Composable
private fun SettingsWindow(settings: FerruxSettings, onClose: () -> Unit) {
    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(
            dismissOnClickOutside = false,
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        val host = LocalView.current
        val window = (host.parent as DialogWindowProvider).window
        val dark = LocalChrome.current.dark
        val systemNight = (LocalConfiguration.current.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        SideEffect {
            // On API 30 the dialog may initially be measured within the bars.
            // Explicitly size it to the whole window, like the Activity behind it.
            val match = android.view.ViewGroup.LayoutParams.MATCH_PARENT
            if (window.attributes.width != match || window.attributes.height != match) {
                window.setLayout(match, match)
            }
            // A dialog window paints the system bars itself: unless it is told to draw them
            // transparent it gets the dialog theme's black status bar with light icons
            // (the Activity behind it is edge-to-edge, so its own bar settings do not apply).
            WindowCompat.setDecorFitsSystemWindows(window, false)
            window.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS)
            window.clearFlags(
                WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS or
                    WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION,
            )
            @Suppress("DEPRECATION")
            window.statusBarColor = android.graphics.Color.TRANSPARENT
            @Suppress("DEPRECATION")
            window.navigationBarColor = android.graphics.Color.TRANSPARENT
            // The three navigation buttons are drawn by the system, in a colour that follows the
            // device's light or dark mode, not the terminal theme (a dark theme on a light-mode
            // device gets dark buttons). The platform's contrast scrim did not paint behind them
            // in this window (2.0:1 on Ferrux Night, API 35), so where one is needed the backdrop
            // is drawn below, in the content (see navigationBarBackdrop), and the platform's is
            // not asked for.
            window.isNavigationBarContrastEnforced = false
            @Suppress("DEPRECATION")
            window.isStatusBarContrastEnforced = false
            // Status bar: dark icons on the light themes, light icons on the dark ones.
            WindowCompat.getInsetsController(window, host).apply {
                isAppearanceLightStatusBars = !dark
                isAppearanceLightNavigationBars = lightNavigationBarAppearance(systemNight)
            }
        }
        Box(Modifier.fillMaxSize()) {
            SettingsScreen(settings, onBack = onClose)
            navigationBarBackdrop(themeDark = dark, systemNight = systemNight)?.let {
                NavigationBarBackdrops(WindowInsets.tappableElement, it)
            }
        }
    }
}

/**
 * Paints [color] behind the three navigation buttons, on whichever edge [buttons] puts them: the
 * bottom in portrait, the left or right side of a phone held in landscape. A gesture bar takes no
 * touches, so it reports no tappable element and gets no backdrop. SettingsScreen keeps its content
 * clear of all three edges, so nothing is hidden behind a strip.
 */
@Composable
internal fun BoxScope.NavigationBarBackdrops(buttons: WindowInsets, color: Color) {
    val paint = Modifier.background(color).clearAndSetSemantics { }
    Box(
        Modifier.align(Alignment.BottomCenter).testTag("nav-backdrop-bottom")
            .fillMaxWidth().windowInsetsBottomHeight(buttons).then(paint),
    )
    Box(
        Modifier.align(Alignment.CenterStart).testTag("nav-backdrop-start")
            .fillMaxHeight().windowInsetsStartWidth(buttons).then(paint),
    )
    Box(
        Modifier.align(Alignment.CenterEnd).testTag("nav-backdrop-end")
            .fillMaxHeight().windowInsetsEndWidth(buttons).then(paint),
    )
}

/**
 * The colour painted behind the three navigation buttons of the Settings window, or null where
 * none is needed. The buttons follow the device's mode, not the terminal theme: when the theme is
 * as dark or light as the device they already read on the screen's own background, and a painted
 * strip would only be a band of foreign colour (an empty one in a window where the system draws no
 * buttons in its inset). Otherwise it is white under the dark buttons of a light-mode device and
 * black under the light buttons of a dark-mode one, the platform's own scrim colours.
 */
internal fun navigationBarBackdrop(themeDark: Boolean, systemNight: Boolean): Color? = when {
    themeDark == systemNight -> null
    systemNight -> Color.Black
    else -> Color.White
}

/**
 * Whether the Settings window asks for the light navigation bar appearance (a light scrim behind
 * dark buttons). The system draws the three buttons for the device's mode, so the appearance, and
 * with it the scrim, follows the device's mode rather than the terminal theme.
 */
internal fun lightNavigationBarAppearance(systemNight: Boolean): Boolean = !systemNight

private const val BEEP_VOLUME = 60
private const val BEEP_MS = 120

/** A snackbar in the terminal's palette rather than Material's inverse colours. */
@Composable
private fun FerruxSnackbar(data: SnackbarData, modifier: Modifier = Modifier) {
    Snackbar(
        data,
        modifier = modifier,
        shape = RoundedCornerShape(12.dp),
        containerColor = TerminalColors.ExtraKeysBackground,
        contentColor = TerminalColors.Foreground,
        actionColor = TerminalColors.Accent,
        dismissActionContentColor = TerminalColors.KeyLabel,
    )
}

/**
 * Calls [onSwipe] when a single finger sweeps sideways across the terminal (not from
 * the left edge, which opens the drawer). Only observes: the terminal still gets
 * every event, so scrolling and taps keep working. [onSwipe] decides whether a swipe
 * means anything (it closes an exited session).
 */
private fun Modifier.swipeToClose(onSwipe: () -> Unit): Modifier = pointerInput(Unit) {
    val distance = SWIPE_CLOSE_DISTANCE.toPx()
    val edge = SWIPE_EDGE_WIDTH.toPx()
    awaitEachGesture {
        val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        if (down.position.x < edge) return@awaitEachGesture
        while (true) {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            if (event.changes.size > 1) return@awaitEachGesture // pinch zoom
            val change = event.changes.firstOrNull { it.id == down.id } ?: return@awaitEachGesture
            if (!change.pressed) return@awaitEachGesture
            val d = change.position - down.position
            if (abs(d.x) > distance && abs(d.x) > 2 * abs(d.y)) {
                onSwipe()
                return@awaitEachGesture
            }
        }
    }
}

private val SWIPE_CLOSE_DISTANCE = 120.dp
private val SWIPE_EDGE_WIDTH = 24.dp

/** A thin strip on the left edge: swiping right from it opens the session drawer. */
@Composable
private fun EdgeSwipeStrip(onOpen: () -> Unit, modifier: Modifier = Modifier) {
    val threshold = with(LocalDensity.current) { 40.dp.toPx() }
    Box(
        modifier
            .fillMaxHeight()
            .width(24.dp)
            .systemGestureExclusion()
            .pointerInput(Unit) {
                var dragged = 0f
                detectHorizontalDragGestures(
                    onDragStart = { dragged = 0f },
                    onHorizontalDrag = { change, amount ->
                        dragged += amount
                        change.consume()
                        if (dragged > threshold) {
                            dragged = Float.NEGATIVE_INFINITY
                            onOpen()
                        }
                    },
                )
            },
    )
}

/** Runs [action] once this view's window has input focus (now, if it already has). */
private fun android.view.View.whenWindowFocused(action: () -> Unit) {
    if (hasWindowFocus()) {
        action()
        return
    }
    viewTreeObserver.addOnWindowFocusChangeListener(object : android.view.ViewTreeObserver.OnWindowFocusChangeListener {
        override fun onWindowFocusChanged(hasFocus: Boolean) {
            if (!hasFocus) return
            viewTreeObserver.removeOnWindowFocusChangeListener(this)
            action()
        }
    })
}

/**
 * Hides the soft keyboard now, and once more after the system's own restore has had time
 * to run. The later checks only undo that automatic restore: once the terminal was asked
 * to show the keyboard since (a tap, [TerminalView.showKeyboard]) they leave it alone.
 */
private fun TerminalView.keepKeyboardHidden() {
    val imm = context.getSystemService(InputMethodManager::class.java) ?: return
    val requestsAtStart = keyboardRequests
    val run = KeyboardRecheck.begin()
    imm.hideSoftInputFromWindow(windowToken, 0)
    KeyboardRecheck.delaysMs.forEachIndexed { index, delayMs ->
        postDelayed({
            val hide = isAttachedToWindow && mayAutoHideKeyboard(requestsAtStart, keyboardRequests) &&
                rootWindowInsets?.isVisible(android.view.WindowInsets.Type.ime()) == true
            if (hide) imm.hideSoftInputFromWindow(windowToken, 0)
            KeyboardRecheck.record(run, index + 1, requestsAtStart, keyboardRequests, hide)
        }, delayMs)
    }
}

/** An automatic hide may only run if nobody asked for the keyboard since [requestsAtStart]. */
internal fun mayAutoHideKeyboard(requestsAtStart: Int, requestsNow: Int): Boolean = requestsNow == requestsAtStart

/**
 * When [keepKeyboardHidden] looks again. The delays are fixed in the app; CI stretches them
 * (debug builds only) so a real `input tap` can land between the close and the first recheck.
 */
internal object KeyboardRecheck {
    @Volatile
    var delaysMs: LongArray = longArrayOf(100, 300)

    /** How many times a close of Settings started the hide-and-recheck sequence. */
    @Volatile
    var runs = 0
        private set

    /** Starts sequence number [runs] + 1 (main thread): nothing has been rechecked yet. */
    fun begin(): Int {
        completed = emptyList()
        return ++runs
    }

    /** What each recheck of the latest sequence found when it ran, for the CI's debug dump. */
    @Volatile
    var completed: List<String> = emptyList()
        private set

    /**
     * Notes that recheck [number] of sequence [run] finished: how many keyboard requests there
     * were when the sequence started and when this recheck ran (a user's request in between
     * makes them differ), and whether it hid the keyboard. Main thread only.
     */
    fun record(run: Int, number: Int, requestsAtStart: Int, requestsNow: Int, hid: Boolean) {
        // A recheck left over from an earlier sequence says nothing about this one.
        if (run != runs) return
        completed = completed + "$number:start=$requestsAtStart now=$requestsNow hid=$hid"
    }

    /**
     * The debug dump's lines for the two rechecks of the latest sequence, in the form the UI
     * audit reads (scripts/ci-ui-audit.sh, recheck_field): `keyboardRecheckN=start=A now=B hid=C`,
     * or `keyboardRecheckN=pending` until recheck N has run. The dump is built here, next to the
     * writer, so that the two cannot drift apart (KeyboardAutoHideTest pins the exact text).
     */
    fun dumpLines(): List<String> = (1..2).map { number ->
        val entry = completed.firstOrNull { it.startsWith("$number:") }
        "keyboardRecheck$number=${entry?.substringAfter(':') ?: "pending"}"
    }
}

private fun androidx.compose.ui.unit.Dp.px(context: android.content.Context): Int =
    (value * context.resources.displayMetrics.density).toInt()

/** "exit 3" / "signal 9" pill for a session whose process ended. */
@Composable
private fun ExitBadge(code: Int, rowBackground: Color) {
    val signal = code > 128
    val n = if (signal) code - 128 else code
    val label = stringResource(if (signal) R.string.exit_badge_signal else R.string.exit_badge_code, n)
    val description = stringResource(
        if (signal) R.string.exited_description_signal else R.string.exited_description_code, n,
    )
    val paint = LocalChrome.current.exitBadge(code, rowBackground)
    Text(
        label,
        color = paint.text,
        style = MaterialTheme.typography.labelMedium,
        fontFamily = FontFamily.Monospace,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(paint.fill)
            .padding(horizontal = 6.dp, vertical = 2.dp)
            // TalkBack reads the item as "Session 2, Exited with code 3".
            .clearAndSetSemantics { text = AnnotatedString(description) },
    )
}

@Composable
private fun SessionDrawer(
    sessions: List<SessionInfo>,
    currentId: Long,
    onSelect: (Long) -> Unit,
    onKill: (Long) -> Unit,
    onRename: (Long, String) -> Unit,
    onMove: (Long, Int) -> Unit,
    onNew: () -> Unit,
    onSettings: () -> Unit,
) {
    // The id, so an open dialog survives the Activity being recreated.
    var renamingId by rememberSaveable { mutableStateOf<Long?>(null) }
    sessions.firstOrNull { it.id == renamingId }?.let { session ->
        RenameDialog(
            session = session,
            onRename = { name ->
                onRename(session.id, name)
                renamingId = null
            },
            onDismiss = { renamingId = null },
        )
    }
    val drawerDescription = stringResource(R.string.session_drawer)
    val chrome = LocalChrome.current
    val rows: LazyListScope.() -> Unit = {
        itemsIndexed(sessions, key = { _, session -> session.id }) { index, session ->
            val exitCode = session.exitCode
            val selected = session.id == currentId
            NavigationDrawerItem(
                label = {
                    Text(
                        session.label,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        color = when {
                            selected -> chrome.onSelectedDrawerRow
                            exitCode != null -> chrome.muted
                            else -> Color.Unspecified
                        },
                    )
                },
                selected = selected,
                shape = RoundedCornerShape(14.dp),
                onClick = { onSelect(session.id) },
                badge = {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        if (exitCode != null) {
                            ExitBadge(exitCode, if (selected) chrome.selectedDrawerRow else chrome.surface)
                        }
                        SessionMenu(
                            session = session,
                            canMoveUp = index > 0,
                            canMoveDown = index < sessions.size - 1,
                            onRename = { renamingId = session.id },
                            onMove = { delta -> onMove(session.id, delta) },
                        )
                        IconButton(onClick = { onKill(session.id) }) {
                            Icon(painterResource(R.drawable.ic_close), stringResource(R.string.kill_session))
                        }
                    }
                },
                modifier = Modifier.padding(horizontal = 12.dp),
            )
        }
    }
    ModalDrawerSheet(
        modifier = Modifier.semantics { contentDescription = drawerDescription },
        drawerContainerColor = chrome.surface,
        // The badge math uses this exact color, without a second Material overlay.
        drawerTonalElevation = 0.dp,
        windowInsets = DrawerDefaults.windowInsets.union(WindowInsets.ime),
    ) {
        BoxWithConstraints {
            // Measure the height *after* the IME and system insets. Keep the
            // actions pinned when there's room for them and a session row.
            // Allow extra room for the scaled title and multi-line action labels.
            val scaledTextAllowance = with(LocalDensity.current) { 64.sp.toDp() }
            if (maxHeight >= 232.dp + scaledTextAllowance) {
                Column {
                    DrawerHeading(sessions.size)
                    LazyColumn(Modifier.weight(1f, fill = false), content = rows)
                    Spacer(Modifier.height(8.dp))
                    DrawerAction(R.string.new_session, R.drawable.ic_add, onNew)
                    DrawerAction(R.string.settings, R.drawable.ic_settings, onSettings)
                    Spacer(Modifier.height(12.dp))
                }
            } else {
                LazyColumn {
                    item { DrawerHeading(sessions.size) }
                    rows()
                    item { Spacer(Modifier.height(8.dp)) }
                    item { DrawerAction(R.string.new_session, R.drawable.ic_add, onNew) }
                    item { DrawerAction(R.string.settings, R.drawable.ic_settings, onSettings) }
                    item { Spacer(Modifier.height(12.dp)) }
                }
            }
        }
    }
}

@Composable
private fun DrawerHeading(count: Int) {
    val chrome = LocalChrome.current
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.sessions),
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            modifier = Modifier.weight(1f).semantics { heading() },
        )
        Text(
            count.toString(), color = chrome.onSelectedSegment,
            style = MaterialTheme.typography.labelLarge,
            modifier = Modifier.background(chrome.selectedSegment, RoundedCornerShape(12.dp))
                .padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
    HorizontalDivider(Modifier.padding(horizontal = 20.dp), color = chrome.outline)
    Spacer(Modifier.height(10.dp))
}

@Composable
private fun DrawerAction(label: Int, icon: Int, onClick: () -> Unit) {
    if (label == R.string.new_session) {
        Button(
            onClick = onClick,
            shape = RoundedCornerShape(14.dp),
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp).fillMaxWidth(),
        ) {
            Icon(painterResource(icon), null)
            Spacer(Modifier.width(8.dp))
            Text(stringResource(label), modifier = Modifier.padding(vertical = 6.dp))
        }
        return
    }
    NavigationDrawerItem(
        label = { Text(stringResource(label)) },
        icon = { Icon(painterResource(icon), null) },
        selected = false,
        onClick = onClick,
        modifier = Modifier.padding(horizontal = 12.dp),
    )
}

/** The ⋮ menu of a session in the drawer: rename, move up, move down. */
@Composable
private fun SessionMenu(
    session: SessionInfo,
    canMoveUp: Boolean,
    canMoveDown: Boolean,
    onRename: () -> Unit,
    onMove: (Int) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(painterResource(R.drawable.ic_more_vert), stringResource(R.string.session_options, session.label))
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(stringResource(R.string.rename_session)) },
                onClick = {
                    open = false
                    onRename()
                },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.move_session_up)) },
                enabled = canMoveUp,
                onClick = {
                    open = false
                    onMove(-1)
                },
            )
            DropdownMenuItem(
                text = { Text(stringResource(R.string.move_session_down)) },
                enabled = canMoveDown,
                onClick = {
                    open = false
                    onMove(+1)
                },
            )
        }
    }
}

/** Names a session. The field starts with its current name, selected, ready to type over. */
@Composable
private fun RenameDialog(session: SessionInfo, onRename: (String) -> Unit, onDismiss: () -> Unit) {
    var field by rememberSaveable(session.id, stateSaver = TextFieldValue.Saver) {
        mutableStateOf(TextFieldValue(session.label, selection = TextRange(0, session.label.length)))
    }
    val focus = remember { FocusRequester() }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.rename_session_title)) },
        text = {
            Column {
                OutlinedTextField(
                    value = field,
                    onValueChange = { field = it },
                    label = { Text(stringResource(R.string.rename_session_name)) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { onRename(field.text) }),
                    modifier = Modifier.fillMaxWidth().focusRequester(focus),
                )
                // Inside the dialog's own content: from here the field is attached when this runs.
                LaunchedEffect(Unit) { focus.requestFocus() }
                Spacer(Modifier.height(8.dp))
                Text(
                    stringResource(R.string.rename_session_hint),
                    style = MaterialTheme.typography.bodySmall,
                    color = TerminalColors.Muted.withContrast(MaterialTheme.colorScheme.surfaceContainerHigh),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onRename(field.text) }) { Text(stringResource(R.string.rename_session_confirm)) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) }
        },
    )
}

/**
 * The terminal view currently on screen (weakly held), for debug tooling such as the
 * CI `DebugReceiver`, which reads its selection state, identity and font size.
 */
internal object ActiveTerminal {
    @Volatile
    var view: java.lang.ref.WeakReference<TerminalView>? = null
    @Volatile
    var openDrawer: (() -> Unit)? = null
}

/** Shown when libferrux.so is missing (APK built with -Pferrux.skipCargo=true). */
@Composable
fun NativeMissingScreen(error: Throwable) {
    Box(
        Modifier
            .fillMaxSize()
            .background(TerminalColors.Background)
            .windowInsetsPadding(WindowInsets.safeDrawing)
            .verticalScroll(rememberScrollState()),
    ) {
        Text(
            stringResource(R.string.native_missing, error.message.orEmpty()),
            // Outside a Surface the default text colour is black, unreadable on this background.
            color = TerminalColors.Foreground,
            modifier = Modifier.padding(24.dp),
        )
    }
}
