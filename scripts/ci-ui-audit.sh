#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Sourced by ci-screenshots.sh after the full API 35 suite.
# Reuse its device, UI assertions and bootstrapped terminal. Widths are exact
# dp here (mdpi), except the paired shots explicitly taken on the Pixel profile.

# A dropped adb transport reads "device offline" (exit 255 from `adb shell`) and says nothing
# about the app. audit_adb stands in for `adb` inside a scenario (see audit_step): when a call
# fails and the device is not reachable any more, it leaves a marker, so the scenario can tell
# a transport drop from a real failed assertion. Every adb call of a scenario goes through it,
# not only the checkpoints that call ensure_device.
AUDIT_DROP="${OUT:-.}/.audit-transport-dropped"
audit_adb() {
  local rc=0
  command adb "$@" || rc=$?
  # 255 is adb's own "transport failed" status (`device offline`, `closed`): a remote command
  # that happens to exit 255 only costs one restart. The state check covers a drop that was
  # already reconnected when this runs, and one that left the device unreachable.
  if [ "$rc" -ne 0 ] && { [ "$rc" -eq 255 ] || [ "$(command adb get-state 2> /dev/null || true)" != device ]; }; then
    : > "$AUDIT_DROP"
  fi
  return "$rc"
}

# audit_recover: the known state every scenario starts from, whatever the interrupted run did
# (an exited shell, Settings or the drawer open, a rotated or resized display, the keyboard up).
# The process is restarted, because the scenario's last action may or may not have reached the
# device: the app then has one live shell at its prompt and the scenarios' own fixtures (theme,
# font, size) are set again by the scenario. The font scale and density that run_ui_audit set for
# a group of scenarios are left alone.
audit_recover() {
  adb shell wm size reset || true
  adb shell settings put system accelerometer_rotation 0 || true
  adb shell settings put system user_rotation 0 || true
  adb shell settings put system accelerometer_rotation 1 || true
  adb shell am force-stop "$PKG" || true
  adb shell am start -W -n "$ACTIVITY" > /dev/null || true
  expect_screen '^sessions=1 ' "recovered: one fresh session"
  wait_grid_at_prompt
  hide_keyboard
}

# audit_step <function> [args]: runs one audit scenario after making sure adb still reaches the
# emulator. A failure that is not a transport drop fails the job at once (an assertion is never
# retried). When the transport dropped (audit_adb left its marker, whether the scenario then failed
# or only went on with whatever the reconnected device returned, such as an old XML dump), the
# whole scenario's result is discarded: whether the interrupted tap or swipe reached the device is
# unknown, so nothing is replayed; the app is brought to the known state (audit_recover) and the
# scenario runs once more from its start. A second drop, or any failure of that run, fails the job.
audit_step() {
  ensure_device "UI audit: $*" || fail "emulator unavailable before: $*"
  log "audit: $*"
  rm -f "$AUDIT_DROP"
  local rc=0
  set +e
  (
    set -e
    adb() { audit_adb "$@"; }
    "$@"
  )
  rc=$?
  set -e
  if [ ! -e "$AUDIT_DROP" ]; then
    [ "$rc" -eq 0 ] && return 0
    exit "$rc"
  fi
  rm -f "$AUDIT_DROP"
  log "adb dropped during '$*' (exit $rc): its result is discarded and its last action is not replayed; the app is restarted to a live prompt and the scenario starts over"
  ensure_device "UI audit restart: $*" || fail "emulator unavailable after the drop during: $*"
  set +e
  (
    set -e
    adb() { audit_adb "$@"; }
    audit_recover
    "$@"
  )
  rc=$?
  set -e
  [ ! -e "$AUDIT_DROP" ] || fail "adb dropped again during the restart of: $*"
  return "$rc"
}

wait_grid_at_prompt() {
  expect_screen '^~ \$' "live shell prompt"
}

clear_prompt() {
  adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_U
  wait_line '~ $' > /dev/null || fail "could not clear the positive-control input"
}

# assert_prompt_empty <what>: the last line of a fresh terminal dump reads exactly `~ $`. When the
# dump is given as a second argument, that one is judged.
assert_prompt_empty() {
  local what="$1" dump="${2:-}" line
  [ -n "$dump" ] || dump="$(fresh_screen)" || fail "$what: could not read a fresh terminal dump"
  line="$(sed '1,/^---$/d' <<< "$dump" | grep -v '^$' | tail -n1)" || true
  [ "$line" = '~ $' ] || fail "$what: the prompt line shows '$line'"
}

sorted_chars() { printf '%s' "$1" | fold -w1 | LC_ALL=C sort | tr -d '\n'; }

# expect_typed_at_prompt <word> <what>: types <word> with real key events (`adb shell input text`)
# at an empty prompt and waits for the line to read exactly that. `input text` now and then delivers
# two characters swapped ("omdalkeys" for "modalkeys"), which says nothing about the app: when the
# line holds the same characters in another order, it is cleared and typed once more. Anything else
# (no key, a lost key, an extra key, keys that arrived late) fails at once.
expect_typed_at_prompt() {
  local word="$1" what="$2" line attempt
  for attempt in 1 2; do
    assert_prompt_empty "$what: before typing '$word'"
    adb shell input text "$word"
    # wait_line matches the end of the line; the whole line must be the prompt and the word.
    if line="$(wait_line "~ \$ $word")" && line="$(grid_lines | grep -v '^$' | tail -n1)" &&
      [ "$line" = "~ \$ $word" ]; then
      log "ok: $what"
      return 0
    fi
    [ "$attempt" = 1 ] || break
    case "$line" in '~ $ '*) ;; *) break ;; esac
    [ "$(sorted_chars "${line#'~ $ '}")" = "$(sorted_chars "$word")" ] || break
    echo "::warning::$what: typed '$word' but the line shows '$line'; clearing and typing once more"
    clear_prompt
  done
  fail "$what: typed '$word' but the line shows '$line'"
}

# assert_no_keys_behind_settings: keys were just sent at the open Settings, with the shell behind it
# back at its prompt. After a short wait for late keys, the word must be nowhere on the screen and
# that prompt must still be empty: any text there is a leak, including swapped letters or a command
# that a leaked DPAD_UP recalled.
assert_no_keys_behind_settings() {
  local dump
  sleep 2
  dump="$(fresh_screen)" || fail "could not read a fresh terminal dump with Settings open"
  grep -Fx 'MODAL-OSC-SENT' <<< "$dump" > /dev/null || fail "fresh dump lacks the OSC fixture marker"
  if grep -F modalkeys <<< "$dump" > /dev/null; then
    fail "physical keys reached the shell behind Settings"
  fi
  assert_prompt_empty "physical keys reached the shell behind Settings" "$dump"
}

assert_settings_isolated() {
  local xml="$1"
  adb shell rm -f /sdcard/ferrux-audit.xml
  adb shell uiautomator dump /sdcard/ferrux-audit.xml > /dev/null
  adb exec-out cat /sdcard/ferrux-audit.xml > "$xml"
  grep -F 'text="Settings"' "$xml" > /dev/null || fail "no Settings root in fresh accessibility dump"
  if grep -E 'content-desc="(Terminal|Session drawer|Sessions|Dismiss)"|text="Allow"|wants to copy' "$xml" > /dev/null; then
    fail "a background action was exposed to accessibility in Settings"
  fi
}

# expect_settings_nav_bar <what>: Settings is scrolled to its end. The list ends above the
# three-button bar (nothing scrolls under the buttons), the last item is whole and its painted
# text reaches 4.5:1, and the system's navigation glyphs reach 3:1 (the WCAG floor for icons)
# against the bar behind them, measured on the frame. The glyphs follow the device's mode, not
# the app theme, so the check is made in both palettes and both device modes by the caller.
expect_settings_nav_bar() {
  local what="$1" screen_h list_bottom footer_top footer_bottom footer_left footer_right
  local text nav ratio about_l about_t about_r about_b
  screen_h="$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -n1 | cut -dx -f2)"
  list_bottom="$(node_edge 'scrollable="true"' 4)"
  # The package link also starts with "Ferrux ". Read the version and
  # the separate attribution paragraph from one frame of the same list.
  read -r footer_left footer_top footer_right footer_bottom about_l about_t about_r about_b < <(
    ui_dump | python3 -I -c '
import re, sys, xml.etree.ElementTree as ET
nodes = list(ET.parse(sys.stdin).iter("node"))
def box(pattern):
    node, = [n for n in nodes if re.match(pattern, n.get("text", ""))]
    coords = re.findall(r"\d+", node.get("bounds"))
    if len(coords) != 4:
        raise ValueError(node.get("bounds"))
    return coords
print(*box(r"Ferrux \d+\."), *box(r"Independent terminal inspired by Termux"))
'
  ) || fail "$what: missing About paragraph or version footer"
  [ -n "$list_bottom" ] && [ -n "$footer_bottom" ] || fail "$what: no Settings list or version footer in the dump"
  # A three-button bar is 48 dp: a list that reached under it would end within 40 dp of the bottom.
  [ "$list_bottom" -le $((screen_h - $(px_of_dp 40))) ] ||
    fail "$what: the Settings list runs under the navigation bar (ends at y=$list_bottom of $screen_h)"
  [ "$footer_bottom" -le "$list_bottom" ] ||
    fail "$what: the last Settings item is cut by the list edge (ends at y=$footer_bottom, list at $list_bottom)"
  text="$(frame_fact region "$footer_left" "$footer_top" "$footer_right" "$footer_bottom")" ||
    fail "$what: could not read the screen buffer"
  log "Settings end text contrast ($what): $text"
  awk -v r="${text#* }" 'BEGIN { exit !(r >= 4.5) }' || fail "$what: the last item's painted text is only ${text#* }:1"
  text="$(frame_fact region "$about_l" "$about_t" "$about_r" "$about_b")" ||
    fail "$what: could not sample the About paragraph"
  log "About Ferrux contrast ($what): $text"
  awk -v r="${text#* }" 'BEGIN { exit !(r >= 4.5) }' || fail "$what: About Ferrux is only ${text#* }:1"
  nav="$(nav_icons "$what")"
  ratio="$(echo "$nav" | cut -d' ' -f3)"
  log "navigation glyphs in Settings ($what): $nav"
  awk -v r="$ratio" 'BEGIN { exit !(r >= 3.0) }' || fail "$what: the navigation buttons are only $ratio:1 against the bar ($nav)"
  log "ok: $what: list ends at y=$list_bottom of $screen_h, last item whole, navigation glyphs $ratio:1"
}

# The end of Settings in the app theme $1 on a device in light and in dark mode.
audit_settings_end() {
  local theme="$1" mode
  fixture_settings --es theme "$theme"
  expect_ui settings "^theme:$theme," "theme applied"
  for mode in no yes; do
    adb shell cmd uimode night "$mode"
    sleep 2
    open_settings
    for _ in $(seq 1 8); do adb shell input swipe 540 1700 540 600 250; done
    sleep 1
    shot "audit-settings-end-nav-$theme-night-$mode"
    expect_settings_nav_bar "$theme, device night=$mode"
    close_settings
  done
  adb shell cmd uimode night auto
}

audit_settings_modal() {
  local theme="$1" edge_left edge_right y before view_before
  fixture_settings --es theme "$theme" --es keys TWO_ROWS
  expect_ui settings "^theme:$theme," "modal fixture theme"
  before="$(ui_field clipboard)"
  view_before="$(header_field view)"
  # Run a real OSC 52 command from the terminal's debug input while the modal
  # window is already up. This bypass is only to produce a background event.
  local value="modal-$theme" b64
  b64="$(printf '%s' "$value" | base64 | tr -d '\n')"
  adb shell "run-as $PKG sh -c 'cat > files/home/osc52-modal.sh'" <<SCRIPT
printf '\033]52;c;$b64\007'
echo MODAL-OSC-SENT
SCRIPT
  local dim
  dim="$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -n1)"
  edge_left=2
  edge_right=$(("${dim%x*}" - 2))
  y=$(("${dim#*x}" / 2))

  open_settings
  expect_status_bar "Settings modal, theme $theme"
  shot "audit-settings-modal-top-$theme"
  send_text 'sh osc52-modal.sh\n'
  expect_screen '^MODAL-OSC-SENT$' "a running shell asked for clipboard permission while Settings was open"
  adb shell input tap "$edge_left" "$y"
  adb shell input tap "$edge_right" "$y"
  adb shell input swipe 12 "$y" 500 "$y" 240
  adb shell input keyevent KEYCODE_TAB KEYCODE_TAB KEYCODE_TAB KEYCODE_TAB KEYCODE_DPAD_DOWN \
    KEYCODE_TAB KEYCODE_TAB KEYCODE_TAB KEYCODE_TAB KEYCODE_DPAD_UP
  adb shell input text modalkeys
  assert_no_keys_behind_settings
  [ "$(ui_field clipboard)" = "$before" ] || fail "Settings allowed a hidden clipboard action"
  expect_ui terminalFocused '^false$' "Settings has isolated native focus"
  ime_shown && fail "a tap or swipe in Settings focused the terminal IME"
  assert_settings_isolated "$OUT/audit-settings-modal-$theme.xml"
  shot "audit-settings-modal-$theme"

  close_settings
  wait_node 'wants to copy' > /dev/null
  shot "audit-settings-clipboard-after-$theme"
  if [ "$theme" = nord ]; then
    tap_node 'content-desc="Dismiss"'
    [ "$(ui_field clipboard)" = "$before" ] || fail "Dismiss unexpectedly changed clipboard"
  else
    tap_text Allow
    # No regexp interpolation for the clipboard value.
    wait_for "Allow handles the pending request" clipboard_equals "$value"
  fi
  expect_ui terminalFocused '^true$' "terminal focus is restored"
  expect_field view "v == $view_before" "Settings kept the same terminal view"
  expect_typed_at_prompt modalkeys "the same keystrokes reach the shell after closing Settings"
  clear_prompt

  open_settings
  settings_tap 'text="Underline"'
  expect_ui settings ',cursor:UNDERLINE,' "selected segment shown"
  shot "audit-settings-segment-$theme"
  for _ in $(seq 1 8); do adb shell input swipe 540 1700 540 600 250; done
  wait_node 'Programs copying to the clipboard' > /dev/null
  shot "audit-settings-end-$theme"
  close_settings
}

# Closing Settings with the keyboard hidden must not bring it back, and must not cancel a
# keyboard the user asks for between the close and the app's own rechecks. The rechecks are
# stretched (debug hook) so that a real `input tap` lands inside the window. The oracle is the
# device's own record of each recheck (keyboardRecheck1/2: the keyboard requests there were when
# the sequence started and when the recheck ran, and whether it hid the keyboard), never the
# runner's clock: a recheck that ran after the request must have found the count changed and left
# the keyboard alone. Cases: (1) an idle close, where nothing asks for the keyboard: both rechecks
# ran and the keyboard stays hidden; the keyboard is then asked for by a tap (2) on the ordinary
# prompt, where the view waits out the double-tap timeout, and (3) with the program's mouse
# reporting on, where the view requests the keyboard directly (TerminalView.onSingleTap).
IME_FIRST_MS=8000
IME_SECOND_MS=12000

# wait_rechecks_done <what>: both rechecks of the latest sequence have run (device state; up to
# ~90 s). Prints nothing; the two results are read with ui_field afterwards.
wait_rechecks_done() {
  local i first second
  for i in $(seq 1 45); do
    first="$(ui_field keyboardRecheck1)"
    second="$(ui_field keyboardRecheck2)"
    if [ -n "$first" ] && [ "$first" != pending ] && [ -n "$second" ] && [ "$second" != pending ]; then
      return 0
    fi
    sleep 1
  done
  fail "$1: the keyboard rechecks never ran (recheck1='$first' recheck2='$second')"
}

# recheck_field <n> <key>: one value of the device's record of recheck n (start, now, hid). The
# device prints it as `keyboardRecheckN=start=A now=B hid=C` (KeyboardRecheck.dumpLines).
recheck_field() { ui_field "keyboardRecheck$1" | tr ' ' '\n' | sed -n "s/^$2=//p"; }

# wait_recheck_sequence <what> <runs before>: a recheck sequence newer than number <runs before>
# has started (up to ~10 s). Every read of keyboardRecheck1/2 after this one is of the new
# sequence: the device clears the old results when it starts a sequence, so without this wait an
# earlier sequence's finished record could be mistaken for the one under test.
wait_recheck_sequence() {
  local what="$1" before="$2" i now
  for i in $(seq 1 20); do
    now="$(ui_field keyboardRechecks)"
    if [[ "$now" =~ ^[0-9]+$ ]] && [ "$now" -gt "$before" ]; then
      return 0
    fi
    sleep 0.5
  done
  fail "$what: Settings closed but the keyboard recheck sequence never started (still number '$now', was $before)"
}

# close_settings_then_tap <what> <shot> <w> <h>: opens Settings, closes it, taps the terminal once
# the recheck sequence has started, and checks the device's record of both rechecks. The frame
# <shot> is taken after both rechecks have run and the keyboard is still up.
close_settings_then_tap() {
  local what="$1" name="$2" w="$3" h="$4" before runs n
  open_settings
  before="$(ui_field keyboardRequests)"
  runs="$(ui_field keyboardRechecks)"
  adb shell input keyevent KEYCODE_BACK
  wait_recheck_sequence "$what" "$runs"
  adb shell input tap "$((w / 2))" "$((h / 3))"
  wait_for "$what: an explicit tap after Settings closed shows the keyboard" ime_shown
  [ "$(ui_field keyboardRequests)" -gt "$before" ] ||
    fail "$what: the tap did not ask the terminal for the keyboard"
  wait_rechecks_done "$what"
  for n in 1 2; do
    [ "$(recheck_field "$n" now)" -gt "$(recheck_field "$n" start)" ] ||
      fail "$what: recheck $n ran before the tap's request ($(ui_field "keyboardRecheck$n")); the tap came too late to test it"
    [ "$(recheck_field "$n" hid)" = false ] ||
      fail "$what: recheck $n hid the keyboard the user asked for ($(ui_field "keyboardRecheck$n"))"
    log "ok: $what: recheck $n found the request ($(ui_field "keyboardRecheck$n"))"
  done
  ime_shown || fail "$what: the keyboard the user asked for was hidden again after Settings closed"
  shot "$name"
  hide_keyboard
}

audit_ime_explicit_show() {
  local theme="$1" w h n runs
  hide_keyboard
  read -r w h <<< "$(window_size)"
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SET_KEYBOARD_RECHECK --es ms "$IME_FIRST_MS,$IME_SECOND_MS" > /dev/null

  # (1) Control: an idle close leaves the keyboard hidden, and both rechecks ran and saw no request.
  open_settings
  runs="$(ui_field keyboardRechecks)"
  adb shell input keyevent KEYCODE_BACK
  wait_recheck_sequence "idle close" "$runs"
  wait_rechecks_done "idle close"
  for n in 1 2; do
    [ "$(recheck_field "$n" now)" = "$(recheck_field "$n" start)" ] ||
      fail "idle close: a request appeared by recheck $n ($(ui_field "keyboardRecheck$n"))"
  done
  ime_shown && fail "an idle close of Settings left the keyboard up after the rechecks"
  log "ok: idle close ($theme): both rechecks ran and the keyboard stayed hidden"

  # (2) The ordinary prompt: the tap waits out the double-tap timeout, then asks for the keyboard.
  close_settings_then_tap "prompt tap ($theme)" "audit-ime-prompt-tap-$theme" "$w" "$h"

  # (3) Mouse reporting on: the same tap is a click for the program and asks for the keyboard at once.
  adb shell "run-as $PKG sh -c 'cat > files/home/mouse.sh'" < "$HERE/ci-mouse.sh"
  send_text 'sh mouse.sh mouse\n'
  expect_screen '^ALTSCREEN mouse' "the probe started with mouse reporting"
  hide_keyboard
  close_settings_then_tap "mouse-mode tap ($theme)" "audit-ime-mouse-tap-$theme" "$w" "$h"
  send_text q
  expect_screen '^ALTSCREEN done$' "the probe exited"
  hide_keyboard
  # Back to the default delays. The empty value is quoted for the device's shell: `adb shell`
  # joins its arguments, drops an empty one, and `am` then exits 255 ("Argument expected after
  # ms"), which audit_adb reads as a dropped transport.
  adb shell "am broadcast -n $RECEIVER -a dev.ferrux.debug.SET_KEYBOARD_RECHECK --es ms ''" > /dev/null
}

clipboard_equals() { [ "$(ui_field clipboard)" = "$1" ]; }

# A request raised under Ask while Settings is open must not survive switching to Deny.
audit_clipboard_deny_after_ask() {
  local value="deny-after-ask" b64 before
  b64="$(printf '%s' "$value" | base64 | tr -d '\n')"
  adb shell "run-as $PKG sh -c 'cat > files/home/osc52-deny.sh'" <<SCRIPT
printf '\033]52;c;$b64\007'
echo DENY-OSC-SENT
SCRIPT
  fixture_settings --es clipboard ASK
  expect_ui settings ',clipboard:ASK$' "policy Ask"
  before="$(ui_field clipboard)"
  open_settings
  send_text 'sh osc52-deny.sh\n'
  expect_screen '^DENY-OSC-SENT$' "a program asked for the clipboard while Settings was open"
  settings_tap 'text="Deny"'
  expect_ui settings ',clipboard:OFF$' "Deny saved while the request was waiting"
  close_settings
  sleep 3
  [ -z "$(node 'wants to copy')" ] || fail "a request raised under Ask was offered after Deny"
  [ "$(ui_field clipboard)" = "$before" ] || fail "the clipboard changed after Deny"
  log "ok: Deny discarded the request raised under Ask"
  fixture_settings --es clipboard ASK
  expect_ui settings ',clipboard:ASK$' "policy back to Ask"
  clear_prompt
}

audit_rename() {
  local theme="$1" title
  title="$(titles)"
  tap_node 'content-desc="Sessions"'
  tap_node "content-desc=\"Options for $title\""
  tap_text Rename
  expect_node 'class="android.widget.EditText"' 'focused="true"'
  adb shell input text workspace
  expect_node 'class="android.widget.EditText"' 'text="workspace"'
  shot "audit-rename-$theme"
  tap_text Rename
  expect_titles workspace "Rename saves the draft"
  hide_keyboard
  if [ -n "$(node 'content-desc="Close navigation menu"')" ]; then
    tap_node 'content-desc="Close navigation menu"'
  fi
}

audit_jump() {
  local theme="$1" left top right bottom
  send_text 'seq 1 100\n'
  expect_screen '^100$' "scrollback fixture output"
  drag_rows 10 1100
  expect_ui jumpButton '^[0-9]+,[0-9]+,[0-9]+,[0-9]+$' "jump control is visible"
  shot "audit-jump-target-$theme"
  IFS=, read -r left top right bottom <<< "$(ui_field jumpButton)"
  # 2 dp beyond the visible 40 dp circle, within the 48 dp touch rectangle.
  adb shell input tap "$((right + $(px_of_dp 2)))" "$(((top + bottom) / 2))"
  expect_ui offset '^0$' "outer part of the jump target returns to live output"
  expect_screen '^100$' "live output is visible again"
}

# expect_notice_contrast <label>: every row of the exit notice reaches 4.5:1 on the painted frame.
expect_notice_contrast() {
  local line row
  for line in 'Process completed' 'Exit code 3' 'Press Enter to restart' 'Swipe to close'; do
    row="$(grid_row "^$line")"
    [ -n "$row" ] || fail "no '$line' row in the exit notice ($1)"
    expect_row_contrast "$row" "exit notice '$line' ($1)"
  done
}

# row_paint <ERE> <characters>: "<background> <glyph> <ratio>" of the first <characters> cells of
# the grid row matching <ERE>, read from the painted frame.
row_paint() {
  local row origin cell cw ch x0 y0
  row="$(grid_row "$1")"
  [ -n "$row" ] || fail "no row matching $1 on the screen"
  origin="$(ui_field origin)"
  cell="$(ui_field cell)"
  cw="${cell%,*}"
  ch="${cell#*,}"
  x0="${origin%,*}"
  y0="${origin#*,}"
  y0=$(awk -v y="$y0" -v r="$row" -v c="$ch" 'BEGIN { printf "%d", y + r * c }')
  frame_fact glyph "$x0" "$y0" \
    "$(awk -v x="$x0" -v n="$2" -v c="$cw" 'BEGIN { printf "%d", x + n * c }')" \
    "$(awk -v y="$y0" -v c="$ch" 'BEGIN { printf "%d", y + c }')" || fail "could not read the screen buffer"
}

# expect_program_colours <label>: the two rows a program painted in palette slot 255 (text, then a
# background) still have the colours they were drawn in (kept in $PROGRAM_FG and $PROGRAM_BG).
expect_program_colours() {
  local fg bg
  fg="$(row_paint '^PROGRAM-FG-255$' 14 | cut -d' ' -f2)"
  bg="$(row_paint '^PROGRAM-BG-255$' 14 | cut -d' ' -f1)"
  log "program slot 255 text $fg, background $bg ($1)"
  [ -z "${PROGRAM_FG:-}" ] && { PROGRAM_FG="$fg"; PROGRAM_BG="$bg"; return 0; }
  [ "$fg" = "$PROGRAM_FG" ] || fail "$1: the program's slot 255 text changed from $PROGRAM_FG to $fg"
  [ "$bg" = "$PROGRAM_BG" ] || fail "$1: the program's slot 255 background changed from $PROGRAM_BG to $bg"
}

# The exit notice at the normal terminal size: Solarized Light's own foreground is only 4.13:1,
# so the notice has a stronger colour there (ExitNotice.color). The notice is written in $theme,
# then the theme is switched to the other one and back: the notice that is already on the screen
# has to be readable in the displayed theme every time, while the colours the program itself
# painted in palette slot 255 (text and background) stay exactly what they were.
audit_exit_contrast() {
  local theme="$1" failed other
  PROGRAM_FG=""
  PROGRAM_BG=""
  fixture_settings --es theme "$theme" --ef font 13.0
  expect_ui textSizeSp '^13\.0$' "normal terminal size"
  wait_grid_at_prompt
  adb shell "run-as $PKG sh -c 'cat > files/home/slot255.sh'" <<'SCRIPT'
printf '\033[38;5;255mPROGRAM-FG-255\033[0m\n'
printf '\033[38;5;16;48;5;255mPROGRAM-BG-255\033[0m\n'
SCRIPT
  send_text 'sh slot255.sh\n'
  expect_screen '^PROGRAM-BG-255$' "the program painted slot 255 as text and as background"
  hide_ime
  expect_program_colours "before the exit ($theme)"
  failed="$(header_field current)"
  send_text 'exit 3\n'
  expect_screen '^Swipe to close$' "the exit notice is complete"
  hide_ime
  expect_notice_contrast "$theme, 13 sp"
  expect_program_colours "after the exit ($theme)"
  shot "audit-exit3-normal-$theme"
  if [ "$theme" = nord ]; then other=solarized-light; else other=nord; fi
  fixture_settings --es theme "$other"
  expect_ui settings "^theme:$other," "theme switched with the notice on screen"
  expect_screen '^Swipe to close$' "the notice survived the theme switch"
  expect_notice_contrast "written in $theme, shown in $other"
  expect_program_colours "shown in $other"
  shot "audit-exit3-switched-$theme-to-$other"
  fixture_settings --es theme "$theme"
  expect_ui settings "^theme:$theme," "theme switched back with the notice on screen"
  expect_notice_contrast "written in $theme, shown in $theme again"
  expect_program_colours "shown in $theme again"
  adb shell input keyevent KEYCODE_ENTER
  expect_field current "v != $failed" "Enter started a new shell"
  wait_grid_at_prompt
}

audit_narrow_exits() {
  local theme="$1" failed clean failed_title clean_title
  adb shell wm size 360x720
  fixture_settings --es theme "$theme" --ef font 24.0 --ez closeClean false
  expect_ui textSizeSp '^24\.0$' "terminal uses 24 sp"
  expect_field cols 'v >= 22 && v <= 24' "narrow, high-zoom grid"
  failed="$(header_field current)"
  failed_title="$(titles)"
  send_text 'exit 3\n'
  expect_screen '^Exit code 3$' "nonzero status at high zoom"
  expect_screen '^Press Enter to restart$' "restart fits on one line"
  expect_screen '^Swipe to close$' "close fits on one line"
  expect_notice_contrast "$theme, 24 sp"
  shot "audit-exit3-360-$theme"
  tap_node 'content-desc="Sessions"'
  tap_node 'text="New session"'
  expect_field current "v != $failed" "second shell is running"
  wait_grid_at_prompt
  clean="$(header_field current)"
  clean_title="$(titles)"
  clean_title="${clean_title##*|}"
  send_text 'exit\n'
  expect_screen '^Exit code 0$' "clean exit stays when automatic close is off"
  shot "audit-exit0-360-$theme"
  tap_node 'content-desc="Sessions"'
  wait_node 'Exited with code 3' > /dev/null
  wait_node 'Exited with code 0' > /dev/null
  shot "audit-exit-badges-selected-0-$theme"
  tap_node "text=\"$failed_title\""
  expect_field current "v == $failed" "selected the failed session"
  tap_node 'content-desc="Sessions"'
  wait_node 'Exited with code 3' > /dev/null
  wait_node 'Exited with code 0' > /dev/null
  shot "audit-exit-badges-selected-3-$theme"
  tap_node "text=\"$clean_title\""
  expect_field current "v == $clean" "selected the clean exit"
}

# The exited sessions are a fixture and the expanded notification is what depends on them
# ("2 sessions · 2 exited"): the pair is one restartable unit for audit_step. A force-stop after a
# dropped transport removes the exited sessions, so retrying only the notification would find
# none; the retry starts again from the fixture. A failed assertion in either part is not retried.
audit_exit_notification() {
  # A restart can come from the middle of the notification scenario (font scale 1.5, a device
  # mode); the fixture starts from the settings run_ui_audit left.
  adb shell settings put system font_scale 1.0
  audit_narrow_exits "$1"
  audit_long_notification "$1" "$2"
}

audit_long_notification() {
  local theme="$1" night="$2" runner pid
  runner=dev.ferrux.apiclient.sample.test/androidx.test.runner.AndroidJUnitRunner
  adb shell cmd uimode night "$night"
  adb shell wm size 320x720
  adb shell settings put system font_scale 1.5
  tap_bounds "$(shade_node 'text="Acquire wakelock"')"
  wait_for "wake lock held for the notification" wake_lock_held
  adb shell cmd statusbar collapse
  expect_focus yes "Ferrux is visible before acquiring the API keep-alive"

  # The sample holds a real Binder keep-alive for 30 seconds. Together with two
  # exited sessions this exercises the expanded notification's full summary.
  adb shell am instrument -w -e expect granted -e keepalive 1 \
    -e class 'dev.ferrux.apiclient.sample.ApiCrossAppTest#keepAliveHold' "$runner" \
    > "$OUT/audit-notification-instrument-$theme.txt" 2>&1 &
  pid=$!
  shade_node 'text="2 sessions · 2 exited · wake lock held · in use by other apps"' > /dev/null
  wait_node 'resource-id="android:id/big_text"' > /dev/null
  shot "audit-notification-expanded-$theme"
  adb shell cmd statusbar collapse
  wait "$pid"
  grep -E '^OK \(' "$OUT/audit-notification-instrument-$theme.txt" > /dev/null ||
    fail "notification's keep-alive fixture did not complete"
  adb shell settings put system font_scale 1.0
}

audit_first_frame() {
  local theme="$1" expected="$2" appearance
  fixture_settings --es theme "$theme"
  expect_ui settings "^theme:$theme," "saved theme before cold start"
  adb shell am force-stop "$PKG"
  # Start and capture back-to-back on device, without a hierarchy dump in between.
  adb exec-out "am start -W -n $ACTIVITY >/dev/null 2>&1 && screencap -p" > "$OUT/audit-first-activity-frame-$theme.png"
  expect_screen '^sessions=1 ' "fresh Activity launched"
  appearance="$(ui_field barAppearance)"
  [[ "$appearance" =~ ^[0-9]+$ ]] || fail "system bar appearance unavailable"
  # APPEARANCE_LIGHT_STATUS_BARS = 8, APPEARANCE_LIGHT_NAVIGATION_BARS = 16.
  [ "$((appearance & 24))" -eq "$expected" ] || fail "wrong system bar appearance ($appearance) for $theme"
}

# Return a node with the entire action label above the keyboard, scrolling
# the real sheet if necessary. Scroll in small swipes to avoid overshooting.
short_drawer_action() {
  local label="$1" height="$2" n top bottom
  for _ in $(seq 1 20); do
    n="$(node "text=\"$label\"")"
    if [ -n "$n" ]; then
      read -r _ top _ bottom <<< "$(grep -oE 'bounds="[^"]+"' <<< "$n" | grep -oE '[0-9]+' | xargs)"
      if [ "$top" -ge 24 ] && [ "$bottom" -le "$height" ] && [ "$((bottom - top))" -ge 16 ]; then
        printf '%s' "$n"
        return 0
      fi
    fi
    adb shell input swipe 150 "$((height - 8))" 150 32 430
  done
  fail "$label did not scroll completely into the viewport above the IME"
}

# new_session_from_drawer <n>: session <n> made with the drawer's New session button, the way
# audit_narrow_exits does. The hardware shortcut is checked by step 26 of ci-screenshots.sh; here
# it was unusable: in the 320 dp-tall window the first new session brought the soft keyboard up by
# itself and the terminal never got its focus back, so the next key combination went nowhere.
new_session_from_drawer() {
  local n="$1"
  tap_node 'content-desc="Sessions"'
  tap_node 'text="New session"'
  expect_screen "^sessions=$n " "created session $n from the drawer"
  wait_grid_at_prompt
}

audit_short_drawer() {
  local theme="$1" ime_bottom ytop height screen_h usable new_action settings_action
  fixture_settings --es keys TWO_ROWS --ef font 13.0
  expect_ui textSizeSp '^13\.0$' "terminal zoom reset"
  hide_keyboard
  # Nine sessions, made at the normal window size; the window is shrunk afterwards.
  for i in $(seq 2 9); do
    new_session_from_drawer "$i"
  done
  adb shell wm size 640x320
  wait_grid_at_prompt
  # Gboard versions differ in panel height. Use the first configuration that
  # leaves the short (but usable) viewport this regression needs.
  for screen_h in 320 360 300; do
    adb shell wm size "640x$screen_h"
    adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SHOW_IME > /dev/null
    wait_for "landscape keyboard shown" ime_shown
    expect_ui imeBottom '^[1-9][0-9]*$' "terminal receives landscape IME insets"
    ime_bottom="$(ui_field imeBottom)"
    ytop="$(ui_field origin | cut -d, -f2)"
    height="$((screen_h - ime_bottom))"
    usable="$((height - ytop))"
    if [ "$usable" -ge 64 ] && [ "$usable" -le 160 ]; then break; fi
  done
  [ "$usable" -ge 64 ] && [ "$usable" -le 160 ] || fail "expected 64–160dp for the short drawer, got ${usable}dp"
  log "drawer viewport: ${usable}dp above the IME at 640x${screen_h}dp"
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.OPEN_DRAWER > /dev/null
  wait_node 'content-desc="Session drawer"' > /dev/null
  wait_for "IME stays up when the drawer opens" ime_shown
  new_action="$(short_drawer_action 'New session' "$height")"
  shot "audit-drawer-ime-new-$theme"
  tap_bounds "$new_action"
  expect_screen '^sessions=10 ' "New session works in the short drawer"
  wait_grid_at_prompt

  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SHOW_IME > /dev/null
  wait_for "landscape keyboard shown again" ime_shown
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.OPEN_DRAWER > /dev/null
  wait_node 'content-desc="Session drawer"' > /dev/null
  wait_for "IME stays up before Settings is tapped" ime_shown
  settings_action="$(short_drawer_action Settings "$height")"
  shot "audit-drawer-ime-settings-$theme"
  tap_bounds "$settings_action"
  wait_node 'content-desc="Back"' > /dev/null
  wait_for "opening Settings hides the landscape keyboard" not ime_shown
  shot "audit-settings-landscape-$theme"
  # The device mode here is the one that matches the theme (set by the notification scenario).
  expect_no_empty_band "wide window, $theme"
  close_settings
}

# settings_scroll_to <selector> <width>: scrolls the Settings list in small steps until the first
# node matching the selector lies completely between the title bar and the navigation bar.
settings_scroll_to() {
  local selector="$1" width="$2" top bottom
  for _ in $(seq 1 30); do
    top="$(node_edge "$selector" 2)"
    bottom="$(node_edge "$selector" 4)"
    if [ "${top:-0}" -ge 90 ] && [ "${bottom:-999}" -le 660 ]; then return 0; fi
    adb shell input swipe "$((width / 2))" 590 "$((width / 2))" 430 530
  done
  return 1
}

audit_narrow_settings() {
  local theme="$1" width="$2" selector name
  adb shell wm size "${width}x720"
  open_settings
  # All six bundled previews, in the order of the grid (two per row).
  for name in 'Ferrux Night' 'Gruvbox Dark' Nord Dracula 'Solarized Dark' 'Solarized Light'; do
    selector="content-desc=\"$name theme\""
    settings_scroll_to "$selector" "$width" || fail "$name preview is not fully visible"
    shot "audit-theme-preview-${name// /-}-$theme-$width"
  done
  close_settings
}

# expect_within_width <selector> <width> <what>: the node lies between the screen's side edges
# (a clipped preview is wider than its card, which the screen then cuts).
expect_within_width() {
  local left right
  left="$(node_edge "$1" 1)"
  right="$(node_edge "$1" 3)"
  [ -n "$left" ] && [ -n "$right" ] || fail "$3: no node for $1"
  [ "$left" -ge 0 ] && [ "$right" -le "$2" ] || fail "$3 spans x=$left..$right outside the ${2}dp screen"
  log "ok: $3 spans x=$left..$right of $2"
}

# The app-owned previews at the largest terminal size and the One row preset, at the system's
# large font: the Font size sample and the key caps ("CTRL" in a 24 dp cap) stay whole.
audit_narrow_samples() {
  local theme="$1" width="$2"
  adb shell wm size "${width}x720"
  fixture_settings --es theme "$theme" --es keys ONE_ROW --ef font 24.0
  expect_ui textSizeSp '^24\.0$' "terminal at the largest size"
  open_settings
  settings_scroll_to 'text="~ $ echo hello"' "$width" || fail "the font size sample is not fully visible"
  expect_within_width 'text="~ $ echo hello"' "$width" "font size sample ($theme, ${width}dp)"
  shot "audit-font-sample-$theme-$width"
  settings_scroll_to 'text="CTRL"' "$width" || fail "the CTRL key cap preview is not fully visible"
  expect_within_width 'text="CTRL"' "$width" "CTRL key cap preview ($theme, ${width}dp)"
  shot "audit-key-preview-$theme-$width"
  close_settings
  fixture_settings --es keys TWO_ROWS --ef font 13.0
}

# A real rotation (not a `wm size` override) with Settings open: the modal window must follow
# the new configuration, keep its 640 dp column centred, and survive the way back.
audit_rotation() {
  local theme="$1" left right screen_w
  open_settings
  adb shell settings put system accelerometer_rotation 0
  adb shell settings put system user_rotation 1
  wait_for "the display rotated to landscape" landscape_display
  wait_node 'content-desc="Back"' > /dev/null
  screen_w="$(window_size | cut -d' ' -f1)"
  left="$(node_edge 'scrollable="true"' 1)"
  right="$(node_edge 'scrollable="true"' 3)"
  [ "$((left + right))" -le "$((screen_w + 2))" ] && [ "$((left + right))" -ge "$((screen_w - 2))" ] ||
    fail "rotated Settings list is not centred ($left..$right of $screen_w)"
  shot "audit-settings-rotated-landscape-$theme"
  adb shell settings put system user_rotation 0
  wait_for "the display rotated back to portrait" not landscape_display
  wait_node 'content-desc="Back"' > /dev/null
  shot "audit-settings-rotated-portrait-$theme"
  close_settings
  adb shell settings put system accelerometer_rotation 1
}

# window_size: "<width> <height>" of the foreground window's root node (the real, rotated size;
# `wm size` keeps reporting the unrotated panel).
window_size() {
  local b
  b="$(ui_dump | grep -oE 'bounds="\[0,0\]\[[0-9]+,[0-9]+\]"' | head -n1 | grep -oE '[0-9]+' | tr '\n' ' ')"
  set -- $b
  echo "${3:-0} ${4:-0}"
}

landscape_display() {
  local w h
  read -r w h <<< "$(window_size)"
  [ "$w" -gt "$h" ]
}

# expect_no_empty_band <what>: with the theme as dark or light as the device, Settings paints no
# black or white strip in the bottom inset. In a size-override window the system can report that
# inset and draw no buttons in it, so such a strip would be an empty band. (Where the system does
# draw its own bar there, its colour is neither pure black nor pure white.)
expect_no_empty_band() {
  local w h result
  read -r w h <<< "$(window_size)"
  result="$(frame_fact region 0 $((h - $(px_of_dp 40))) "$w" "$h")" ||
    fail "$1: could not read the screen buffer"
  case "$result" in
    '#000000 1.00' | '#ffffff 1.00') fail "$1: an empty ${result% *} band in the bottom inset" ;;
  esac
  log "ok: $1: no empty band in the bottom inset ($result)"
}

# nav_bar_on <RIGHT|LEFT>: the system reports its navigation bar on that side of the display.
nav_bar_on() {
  local dump
  dump="$(adb shell dumpsys window displays)" || return 1
  grep -E "type=navigationBars .*sideHint=$1" <<< "$dump" > /dev/null
}

# expect_side_nav_bar <RIGHT|LEFT> <what>: each of the three buttons on that side reaches 3:1
# against the bar behind it, measured on the frame (up to five captures while it repaints).
expect_side_nav_bar() {
  local side="$1" what="$2" w h x0=0 x1 nav ratio
  read -r w h <<< "$(window_size)"
  x1="$(px_of_dp 40)"
  if [ "$side" = RIGHT ]; then x0=$((w - x1)); x1="$w"; fi
  for _ in 1 2 3 4 5; do
    nav="$(frame_fact side-nav-icons "$x0" "$x1")" || fail "$what: could not read the screen buffer"
    ratio="$(echo "$nav" | cut -d' ' -f3)"
    if awk -v r="$ratio" 'BEGIN { exit !(r >= 3.0) }'; then
      log "ok: $what: navigation glyphs on the side $ratio:1 ($nav)"
      return 0
    fi
    sleep 1
  done
  fail "$what: the navigation buttons on the side are only $ratio:1 against the bar ($nav)"
}

# Settings with the three-button bar on a side: a phone really rotated to landscape (the bar on
# the right, then on the left), on a device in light and in dark mode.
audit_side_nav() {
  local theme="$1" mode rotation side night_before
  night_before="$(adb shell cmd uimode night | tr -d '\r' | awk '{ print $NF }')"
  fixture_settings --es theme "$theme"
  expect_ui settings "^theme:$theme," "side navigation fixture theme"
  adb shell settings put system accelerometer_rotation 0
  for mode in no yes; do
    adb shell cmd uimode night "$mode"
    sleep 2
    open_settings
    for rotation in 1:RIGHT 3:LEFT; do
      side="${rotation#*:}"
      adb shell settings put system user_rotation "${rotation%:*}"
      wait_for "the navigation bar is on the $side" nav_bar_on "$side"
      wait_for "the display is in landscape" landscape_display
      wait_node 'content-desc="Back"' > /dev/null
      sleep 2
      shot "audit-settings-side-nav-$theme-night-$mode-${side,,}"
      expect_side_nav_bar "$side" "$theme, device night=$mode, bar on the $side"
    done
    adb shell settings put system user_rotation 0
    wait_for "the display rotated back to portrait" not landscape_display
    wait_node 'content-desc="Back"' > /dev/null
    close_settings
  done
  adb shell settings put system accelerometer_rotation 1
  adb shell cmd uimode night "$night_before"
}

audit_tablet_settings() {
  local theme="$1" night="$2" left right
  adb shell cmd uimode night "$night"
  adb shell wm size 1000x1200
  open_settings
  left="$(node_edge 'scrollable="true"' 1)"
  right="$(node_edge 'scrollable="true"' 3)"
  [ "$((right - left))" -eq 640 ] || fail "tablet Settings list is not 640dp wide"
  [ "$((left + right))" -eq 1000 ] || fail "tablet Settings list is not centred"
  shot "audit-settings-tablet-$theme"
  expect_no_empty_band "tablet window, $theme"
  close_settings
}

run_ui_audit() {
  local api_apks="${1:?API APK directory required for the audit}" theme night bars width
  adb install -r "$api_apks/sample.apk" > /dev/null
  adb install -r -t "$api_apks/sample-test.apk" > /dev/null
  fixture_settings --es clipboard ASK
  for theme in nord solarized-light; do
    if [ "$theme" = nord ]; then night=yes; bars=0; else night=no; bars=24; fi
    log "38: UI audit evidence ($theme, API 35)"
    audit_step audit_first_frame "$theme" "$bars"
    audit_step audit_settings_modal "$theme"
    audit_step audit_settings_end "$theme"
    audit_step audit_clipboard_deny_after_ask
    audit_step audit_rename "$theme"
    audit_step audit_jump "$theme"
    audit_step audit_exit_contrast "$theme"
    audit_step audit_ime_explicit_show "$theme"

    adb shell wm density 160
    audit_step audit_exit_notification "$theme" "$night"
    # Fresh running shell after the exit/notification fixture.
    adb shell am force-stop "$PKG"
    adb shell am start -W -n "$ACTIVITY" > /dev/null
    expect_screen '^sessions=1 ' "new session after the exited fixtures"
    audit_step audit_short_drawer "$theme"
    audit_step audit_tablet_settings "$theme" "$night"

    adb shell settings put system font_scale 1.5
    for width in 320 340 360; do
      audit_step large_font_keys "$theme" "$width" TWO_ROWS
      audit_step large_font_keys "$theme" "$width" ONE_ROW
      audit_step audit_narrow_settings "$theme" "$width"
    done
    audit_step audit_narrow_samples "$theme" 320
    fixture_settings --es keys TWO_ROWS --ef font 13.0 --ez closeClean true
    adb shell settings put system font_scale 1.0
    adb shell wm size reset
    adb shell wm density reset
    audit_step audit_rotation "$theme"
    audit_step audit_side_nav "$theme"
  done

  # The missing native library also removes the native theme catalogue, so this
  # screen can only be reached in the fallback dark theme.
  adb shell am start -W -n "$PKG/dev.ferrux.app.debug.NativeMissingFixtureActivity" > /dev/null
  wait_node 'libferrux.so failed to load' > /dev/null
  expect_status_bar "missing native library, fallback dark theme"
  shot audit-native-missing-fallback-dark
  adb shell input keyevent KEYCODE_BACK
  adb shell cmd uimode night auto
}
