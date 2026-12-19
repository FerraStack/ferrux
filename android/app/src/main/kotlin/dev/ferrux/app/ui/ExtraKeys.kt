// SPDX-License-Identifier: Apache-2.0
package dev.ferrux.app.ui

import android.os.SystemClock
import android.view.HapticFeedbackConstants
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.LocalTextStyle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.semantics.testTag
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.ferrux.app.ExtraKeysPreset
import dev.ferrux.app.R
import dev.ferrux.terminal.StickyModifiers
import dev.ferrux.terminal.TerminalKeys
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

// ---------------------------------------------------------------- data model

/** App actions an extra key can trigger. */
enum class ExtraKeyAction { Drawer }

/** Built-in icons for keys whose text label would be cramped. */
enum class KeyIcon { ArrowUp, ArrowDown, ArrowLeft, ArrowRight, Menu }

/** One key of the extra-keys row. */
@Immutable
sealed interface ExtraKey {
    /** Stable id ("CTRL", "Up", "/"); UI tests select on it as resource-id `key-<name>`. */
    val name: String

    /** What TalkBack says: words, not glyphs ("Control", "Up arrow", "Slash"). */
    val description: String

    data class Special(
        override val name: String,
        val code: Int,
        override val description: String,
        val label: String = name,
        val icon: KeyIcon? = null,
        /** Repeats while held, like a hardware key. */
        val repeatable: Boolean = false,
    ) : ExtraKey

    data class Literal(val text: String, val label: String = text) : ExtraKey {
        override val name: String get() = text
        override val description: String get() = SYMBOL_NAMES[text] ?: text
    }

    data class Toggle(override val name: String, val mod: Int, override val description: String) : ExtraKey

    data class Action(override val name: String, val action: ExtraKeyAction, val icon: KeyIcon) : ExtraKey {
        override val description: String get() = name
    }
}

/** Spoken names for symbols that TalkBack would otherwise skip or misread. */
private val SYMBOL_NAMES = mapOf(
    "/" to "Slash", "\\" to "Backslash", "-" to "Minus", "_" to "Underscore", "|" to "Pipe",
    "~" to "Tilde", "`" to "Backtick", "'" to "Single quote", "\"" to "Double quote",
    ":" to "Colon", ";" to "Semicolon", "*" to "Asterisk", "&" to "Ampersand", "$" to "Dollar",
    "#" to "Hash", "!" to "Exclamation mark", "?" to "Question mark", "=" to "Equals", "+" to "Plus",
    "<" to "Less than", ">" to "Greater than", "(" to "Left parenthesis", ")" to "Right parenthesis",
    "[" to "Left bracket", "]" to "Right bracket", "{" to "Left brace", "}" to "Right brace",
)

/**
 * Rows of extra keys. Built from Termux-style key names so a user-editable
 * JSON/TOML layout (TODO(M4)) can feed [parse] directly, e.g.
 * `[["ESC","/","-","HOME","UP","END","PGUP","DRAWER"], ["TAB","CTRL",…]]`.
 */
@Immutable
data class ExtraKeysLayout(val rows: List<List<ExtraKey>>) {
    companion object {
        /** Maps a key name to a key; anything unknown is sent as literal text. */
        fun key(name: String): ExtraKey = when (name.uppercase()) {
            "ESC" -> ExtraKey.Special("ESC", TerminalKeys.ESCAPE, "Escape")
            "TAB" -> ExtraKey.Special("TAB", TerminalKeys.TAB, "Tab")
            "CTRL" -> ExtraKey.Toggle("CTRL", TerminalKeys.MOD_CTRL, "Control")
            "ALT" -> ExtraKey.Toggle("ALT", TerminalKeys.MOD_ALT, "Alt")
            "UP" -> ExtraKey.Special("Up", TerminalKeys.UP, "Up arrow", icon = KeyIcon.ArrowUp, repeatable = true)
            "DOWN" -> ExtraKey.Special("Down", TerminalKeys.DOWN, "Down arrow", icon = KeyIcon.ArrowDown, repeatable = true)
            "LEFT" -> ExtraKey.Special("Left", TerminalKeys.LEFT, "Left arrow", icon = KeyIcon.ArrowLeft, repeatable = true)
            "RIGHT" -> ExtraKey.Special(
                "Right", TerminalKeys.RIGHT, "Right arrow", icon = KeyIcon.ArrowRight, repeatable = true,
            )
            "HOME" -> ExtraKey.Special("HOME", TerminalKeys.HOME, "Home")
            "END" -> ExtraKey.Special("END", TerminalKeys.END, "End")
            "PGUP" -> ExtraKey.Special("PGUP", TerminalKeys.PAGE_UP, "Page up", repeatable = true)
            "PGDN" -> ExtraKey.Special("PGDN", TerminalKeys.PAGE_DOWN, "Page down", repeatable = true)
            "DEL" -> ExtraKey.Special("DEL", TerminalKeys.DELETE, "Delete", repeatable = true)
            "BKSP" -> ExtraKey.Special("BKSP", TerminalKeys.BACKSPACE, "Backspace", label = "⌫", repeatable = true)
            "DRAWER" -> ExtraKey.Action("Sessions", ExtraKeyAction.Drawer, KeyIcon.Menu)
            else -> ExtraKey.Literal(name)
        }

        fun parse(rows: List<List<String>>) = ExtraKeysLayout(rows.map { row -> row.map(::key) })

        val Default = parse(
            listOf(
                listOf("ESC", "/", "-", "HOME", "UP", "END", "PGUP", "DRAWER"),
                listOf("TAB", "CTRL", "ALT", "LEFT", "DOWN", "RIGHT", "PGDN", "|"),
            ),
        )

        /** One row with the essentials, for small screens. */
        val OneRow = parse(listOf(listOf("ESC", "TAB", "CTRL", "ALT", "LEFT", "DOWN", "UP", "RIGHT", "DRAWER")))

        val Hidden = ExtraKeysLayout(emptyList())

        fun of(preset: ExtraKeysPreset) = when (preset) {
            ExtraKeysPreset.TWO_ROWS -> Default
            ExtraKeysPreset.ONE_ROW -> OneRow
            ExtraKeysPreset.HIDDEN -> Hidden
        }
    }
}

// ---------------------------------------------------------------- modifier state

enum class ModState { Off, Once, Locked }

/**
 * CTRL/ALT toggles. One tap arms a modifier for the next key or character
 * ([ModState.Once]); a double tap locks it until tapped again.
 */
@Stable
class StickyModifierState(
    private val uptimeMillis: () -> Long = SystemClock::uptimeMillis,
) : StickyModifiers {
    var ctrl by mutableStateOf(ModState.Off)
    var alt by mutableStateOf(ModState.Off)
    private val lastTap = LongArray(2)

    fun state(mod: Int): ModState = if (mod == TerminalKeys.MOD_CTRL) ctrl else alt

    fun tap(mod: Int) {
        val slot = if (mod == TerminalKeys.MOD_CTRL) 0 else 1
        val now = uptimeMillis()
        val doubleTap = now - lastTap[slot] < DOUBLE_TAP_MS
        lastTap[slot] = now
        val next = when (state(mod)) {
            ModState.Off -> ModState.Once
            ModState.Once -> if (doubleTap) ModState.Locked else ModState.Off
            ModState.Locked -> ModState.Off
        }
        if (slot == 0) ctrl = next else alt = next
    }

    /** A key armed in one shell must never alter the next shell's input. */
    fun reset() {
        ctrl = ModState.Off
        alt = ModState.Off
        lastTap.fill(0L)
    }

    override fun isActive(): Boolean = ctrl != ModState.Off || alt != ModState.Off

    override fun consume(): Int {
        var mods = 0
        if (ctrl != ModState.Off) mods = mods or TerminalKeys.MOD_CTRL
        if (alt != ModState.Off) mods = mods or TerminalKeys.MOD_ALT
        if (ctrl == ModState.Once) ctrl = ModState.Off
        if (alt == ModState.Once) alt = ModState.Off
        return mods
    }

    private companion object {
        const val DOUBLE_TAP_MS = 350L
    }
}

// ---------------------------------------------------------------- UI

private val KeyFont = FontFamily(
    Font(dev.ferrux.terminal.R.font.jetbrains_mono_regular, FontWeight.Normal),
    Font(dev.ferrux.terminal.R.font.jetbrains_mono_bold, FontWeight.Bold),
)

/**
 * The extra-keys rows. Keys are not focusable, so tapping them never steals
 * focus (and the IME connection) from the terminal. Keys fire on press, with
 * haptic feedback; arrows and page keys repeat while held.
 */
@OptIn(ExperimentalComposeUiApi::class) // testTagsAsResourceId
@Composable
fun ExtraKeysRow(
    layout: ExtraKeysLayout,
    sticky: StickyModifierState,
    onKey: (code: Int) -> Unit,
    onText: (text: String) -> Unit,
    onAction: (ExtraKeyAction) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (layout.rows.isEmpty()) return
    Column(
        modifier
            .fillMaxWidth()
            // Exposes each key's test tag ("key-CTRL") as its resource-id to uiautomator.
            .semantics { testTagsAsResourceId = true }
            .background(TerminalColors.ExtraKeysBackground)
            .padding(horizontal = 2.dp, vertical = 2.dp),
    ) {
        for (row in layout.rows) {
            Row(Modifier.fillMaxWidth().height(KEY_HEIGHT), verticalAlignment = Alignment.CenterVertically) {
                for (key in row) {
                    val fire: () -> Unit = {
                        when (key) {
                            is ExtraKey.Special -> onKey(key.code)
                            is ExtraKey.Literal -> onText(key.text)
                            is ExtraKey.Toggle -> sticky.tap(key.mod)
                            is ExtraKey.Action -> onAction(key.action)
                        }
                    }
                    val state = (key as? ExtraKey.Toggle)?.let { sticky.state(it.mod) } ?: ModState.Off
                    KeyCell(
                        key = key,
                        state = state,
                        repeatable = (key as? ExtraKey.Special)?.repeatable == true,
                        onPress = fire,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    }
}

@Composable
private fun KeyCell(
    key: ExtraKey,
    state: ModState,
    repeatable: Boolean,
    onPress: () -> Unit,
    modifier: Modifier,
) {
    val view = LocalView.current
    val scope = rememberCoroutineScope()
    val currentOnPress by rememberUpdatedState(onPress)
    var pressed by remember { mutableStateOf(false) }
    val stateOff = stringResource(R.string.key_state_off)
    val stateOnce = stringResource(R.string.key_state_once)
    val stateLocked = stringResource(R.string.key_state_locked)

    val keysBackground = TerminalColors.ExtraKeysBackground
    val onceBackground = lerp(keysBackground, TerminalColors.Accent, ONCE_TINT)
    val chrome = LocalChrome.current
    val base = when (key) {
        is ExtraKey.Action -> chrome.selectedSegment
        is ExtraKey.Toggle -> lerp(chrome.surface, chrome.foreground, 0.05f)
        else -> chrome.surface
    }
    val background by animateColorAsState(
        targetValue = when {
            state == ModState.Locked -> chrome.accent
            state == ModState.Once -> onceBackground
            pressed -> chrome.keyPressed
            else -> base
        },
        animationSpec = tween(if (pressed) 35 else 110),
        label = "extra key surface",
    )
    val content = when (state) {
        ModState.Locked -> TerminalColors.OnAccent
        // The accent on its own tint is below the text minimum on several themes.
        ModState.Once -> TerminalColors.Accent.withContrast(onceBackground, keysBackground)
        ModState.Off -> if (key is ExtraKey.Action) chrome.onSelectedSegment.withContrast(base, chrome.keyPressed)
            else chrome.keyLabel.withContrast(base, chrome.keyPressed)
    }

    // The cell is the touch target (the full row height and its share of the width); the
    // visible key is inset inside it.
    Box(
        contentAlignment = Alignment.Center,
        modifier = modifier
            .fillMaxSize()
            // Keys never take input focus, so the IME stays connected to the terminal.
            .focusProperties { canFocus = false }
            // One leaf accessibility node per key, with everything TalkBack, Switch
            // Access and uiautomator need: role, spoken name, state (CTRL/ALT are
            // switches) and a click action. A key with child semantics (its label) got
            // its name reported on a separate child node, away from the action and
            // state, so the label's semantics are cleared. Touch never calls onClick
            // (the press handler below fires the key), so an accessibility click fires
            // it exactly once, like a tap.
            .clearAndSetSemantics {
                contentDescription = key.description
                testTag = "key-${key.name}"
                if (key is ExtraKey.Toggle) {
                    role = Role.Switch
                    toggleableState = if (state != ModState.Off) ToggleableState.On else ToggleableState.Off
                    stateDescription = when (state) {
                        ModState.Off -> stateOff
                        ModState.Once -> stateOnce
                        ModState.Locked -> stateLocked
                    }
                } else {
                    role = Role.Button
                }
                onClick { currentOnPress(); true }
            }
            // Fires on the way down (and repeats while held), so typing feels immediate.
            .pointerInput(key, repeatable) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    pressed = true
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    currentOnPress()
                    var repeater: Job? = null
                    if (repeatable) {
                        repeater = scope.launch {
                            delay(REPEAT_DELAY_MS)
                            while (true) {
                                currentOnPress()
                                delay(REPEAT_INTERVAL_MS)
                            }
                        }
                    }
                    try {
                        waitForUpOrCancellation()
                    } finally {
                        repeater?.cancel()
                        pressed = false
                    }
                }
            },
    ) {
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 2.dp, vertical = 3.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(background),
        ) {
            val icon = when (key) {
                is ExtraKey.Special -> key.icon
                is ExtraKey.Action -> key.icon
                else -> null
            }
            when {
                icon == KeyIcon.Menu -> androidx.compose.material3.Icon(
                    painterResource(R.drawable.ic_menu),
                    contentDescription = null,
                    tint = content,
                    modifier = Modifier.size(18.dp),
                )
                icon != null -> ArrowIcon(icon, content)
                else -> KeyLabel(
                    text = when (key) {
                        is ExtraKey.Special -> key.label
                        is ExtraKey.Literal -> key.label
                        else -> key.name
                    },
                    color = content,
                    locked = state == ModState.Locked,
                )
            }
        }
    }
}

@Composable
private fun KeyLabel(text: String, color: Color, locked: Boolean) {
    val density = LocalDensity.current
    val autoSize = remember(density) {
        with(density) {
            // Use Android's sp conversion (non-linear on newer releases). The measured
            // width of the inset pill, not fontScale, decides if the label needs to shrink.
            val maxSize = minOf(KEY_FONT_SP.sp.toPx(), (KEY_FONT_SP * MAX_KEY_FONT_SCALE).dp.toPx()).toSp()
            TextAutoSize.StepBased(minFontSize = 4.sp, maxFontSize = maxSize, stepSize = 0.1.sp)
        }
    }
    BasicText(
        text,
        style = LocalTextStyle.current.copy(
            color = color,
            fontFamily = KeyFont,
            fontWeight = if (locked) FontWeight.Bold else FontWeight.Normal,
            textAlign = TextAlign.Center,
        ),
        autoSize = autoSize,
        maxLines = 1,
        softWrap = false,
    )
}

/** A crisp arrow drawn on a canvas, centred in the key. */
@Composable
private fun ArrowIcon(icon: KeyIcon, color: Color) {
    val rotation = when (icon) {
        KeyIcon.ArrowUp -> 0f
        KeyIcon.ArrowRight -> 90f
        KeyIcon.ArrowDown -> 180f
        else -> 270f
    }
    Canvas(Modifier.size(16.dp).rotate(rotation)) {
        val stroke = 1.8.dp.toPx()
        val w = size.width
        val h = size.height
        val style = Stroke(width = stroke, cap = StrokeCap.Round)
        // Shaft.
        drawLine(color, Offset(w / 2, h * 0.88f), Offset(w / 2, h * 0.14f), stroke, StrokeCap.Round)
        // Head.
        val head = Path().apply {
            moveTo(w * 0.18f, h * 0.46f)
            lineTo(w / 2, h * 0.12f)
            lineTo(w * 0.82f, h * 0.46f)
        }
        drawPath(head, color, style = style)
    }
}

/** The platform's minimum touch target height; the key cell fills the row. */
internal val KEY_HEIGHT = 48.dp
private const val KEY_FONT_SP = 13f
private const val MAX_KEY_FONT_SCALE = 1.2f

/** How much of the accent the "armed for the next key" state mixes into the key. */
private const val ONCE_TINT = 0.28f
private const val REPEAT_DELAY_MS = 400L
private const val REPEAT_INTERVAL_MS = 50L
