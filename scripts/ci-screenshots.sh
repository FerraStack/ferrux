#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Emulator smoke test + screenshots for CI. Every step asserts real state:
# the terminal grid (via the debug-only DebugReceiver dump), UI nodes (via
# uiautomator) and crashes (logcat). Any failed assertion fails the job.
#
#   ci-screenshots.sh <app-debug.apk> [full|smoke] [api-apk-directory]
#
# Both modes start from a fresh install: the first-run setup downloads and
# installs the bootstrap, and the session must be $PREFIX/bin/bash.
# full:  + pkg install python git, then the UI checks (API 35, screenshots posted).
# smoke: bootstrap + bash + echo and narrow large-font keys (API 30).
set -euo pipefail

APK="${1:?usage: ci-screenshots.sh <app-debug.apk> [full|smoke]}"
MODE="${2:-full}"
PKG=dev.ferrux
ACTIVITY="$PKG/dev.ferrux.app.MainActivity"
RECEIVER="$PKG/dev.ferrux.app.debug.DebugReceiver"
OUT="${OUT:-screenshots}"
mkdir -p "$OUT"
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/ci-adb-guard.sh
. "$HERE/ci-adb-guard.sh"

log() { echo "== $*"; }
fail() {
  echo "::error::$*" >&2
  exit 1
}

shot() {
  # An adb transport that dropped ("device offline") is not a test failure: reconnect first.
  ensure_device "screenshot $1" || fail "emulator unavailable before screenshot $1"
  adb exec-out screencap -p > "$OUT/$1.png"
  log "screenshot $1"
}

# expect_status_bar <what>: the status bar is painted in the colour of the screen below it,
# and its icons (the clock at the left) contrast with that colour by at least 4.5:1 (see
# ci-frame.py, which reads the raw frame buffer).
expect_status_bar() {
  local result
  result="$(frame_fact status-bar)" ||
    fail "$1: could not read the screen buffer"
  log "status bar ($1): $result"
  set -- "$1" $result
  [ "$2" = same ] || fail "$1: the status bar is $3, but the screen below it is $4"
  awk -v r="$5" 'BEGIN { exit !(r >= 4.5) }' || fail "$1: status bar icons are only $5:1 against $3"
}

# frame_fact <ci-frame.py arguments>: a fact about the painted frame. A screen capture that comes
# back cut short (ci-frame.py exits 3) is captured again, up to three times; any other failure
# is the caller's.
frame_fact() {
  local attempt rc=0
  for attempt in 1 2 3; do
    rc=0
    adb exec-out screencap | python3 -I "$HERE/ci-frame.py" "$@" || rc=$?
    [ "$rc" -eq 3 ] || return "$rc"
    log "the screen capture was cut short ($attempt/3)" >&2
    sleep 1
  done
  return "$rc"
}

# nav_icons <what>: "<background> <glyph> <ratio>" for the three navigation buttons of the
# current frame (they occupy the bottom 48 dp; their glyph colour is the system's, not the app's).
nav_icons() {
  local y0
  y0=$(($(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -n1 | cut -dx -f2) - $(px_of_dp 40)))
  frame_fact nav-icons "$y0" ||
    fail "$1: could not read the screen buffer"
}

# expect_row_contrast <row> <what>: the painted glyphs of a terminal row contrast with the
# terminal background by at least 4.5:1 (the WCAG floor for text), measured on the frame.
expect_row_contrast() {
  local origin cell cw ch x0 y0 cols result ratio
  origin="$(ui_field origin)"
  cell="$(ui_field cell)"
  cols="$(ui_field cols)"
  cw="${cell%,*}"
  ch="${cell#*,}"
  x0="${origin%,*}"
  y0="${origin#*,}"
  y0=$(awk -v y="$y0" -v r="$1" -v c="$ch" 'BEGIN { printf "%d", y + r * c }')
  result="$(frame_fact region "${x0}" "${y0}" \
    "$(awk -v x="$x0" -v n="$cols" -v c="$cw" 'BEGIN { printf "%d", x + n * c }')" \
    "$(awk -v y="$y0" -v c="$ch" 'BEGIN { printf "%d", y + c }')")" || fail "$2: could not read the screen buffer"
  ratio="${result#* }"
  log "text contrast ($2): $result"
  awk -v r="$ratio" 'BEGIN { exit !(r >= 4.5) }' || fail "$2: painted text is only $ratio:1 on ${result% *}"
}

# --- terminal state ----------------------------------------------------------

# dump_screen [scroll rows]: optionally scroll before reading the native viewport.
dump_screen() {
  local -a extra=()
  if [ "$#" -gt 0 ]; then extra=(--ei scrollRows "$1"); fi
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.DUMP_SCREEN "${extra[@]}" > /dev/null || return
  adb exec-out run-as "$PKG" cat files/debug-screen.txt
}

# A negative assertion must not pass on a failed read or a prior dump.
fresh_screen() {
  adb shell run-as "$PKG" rm -f files/debug-screen.txt || return
  dump_screen
}

# expect_screen <ERE> <what> [seconds]: waits (default 30 s) for the
# grid/header to match.
expect_screen() {
  local i
  for i in $(seq 1 "${3:-30}"); do
    if dump_screen > "$OUT/screen.txt" 2> /dev/null && grep -Eq -- "$1" "$OUT/screen.txt"; then
      log "ok: $2"
      return 0
    fi
    sleep 1
  done
  echo "--- last screen dump ---"
  cat "$OUT/screen.txt" || true
  fail "$2: /$1/ not found in terminal dump"
}

# titles: the sessions' names in drawer order, "|"-separated (they may contain spaces).
titles() { dump_screen | head -n1 | sed 's/.* titles=//'; }

# expect_titles <names> <what>: waits up to 10 s for the session names to be exactly <names>.
expect_titles() {
  local i t=""
  for i in $(seq 1 20); do
    t="$(titles)"
    if [ "$t" = "$1" ]; then
      log "ok: $2 ($t)"
      return 0
    fi
    sleep 0.5
  done
  fail "$2: sessions are '$t', expected '$1'"
}

header_field() { dump_screen | head -n1 | tr ' ' '\n' | sed -n "s/^$1=//p"; }

# The grid lines of the dump (no header).
grid_lines() { dump_screen | sed '1,/^---$/d'; }

# grid_row <ERE>: 0-based row of the last grid line matching (short lines only:
# soft-wrapped rows are joined in the dump).
grid_row() { grid_lines | grep -nE -- "$1" | tail -n1 | cut -d: -f1 | awk '{ print $1 - 1 }'; }

# --- terminal view state (selection UI, geometry, clipboard) -----------------

# The previous dump is removed first: after a dropped transport a failed broadcast must read as
# no data, never as the old file.
ui_state() {
  adb shell run-as "$PKG" rm -f files/debug-ui.txt || return
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.DUMP_SCREEN > /dev/null
  adb exec-out run-as "$PKG" cat files/debug-ui.txt
}

ui_field() { ui_state | sed -n "s/^$1=//p" | head -n1; }

# expect_ui <key> <ERE> <what>: waits up to 10 s for a debug-ui field to match.
expect_ui() {
  local i v
  for i in $(seq 1 20); do
    v="$(ui_field "$1")"
    if printf '%s\n' "$v" | grep -Eq -- "$2"; then
      log "ok: $3 ($1=$v)"
      return 0
    fi
    sleep 0.5
  done
  ui_state > "$OUT/ui-state.txt" || true
  cat "$OUT/ui-state.txt" || true
  fail "$3: $1='$v' does not match /$2/"
}

# cell_xy <row> <col>: screen coordinates of the centre of a terminal cell.
cell_xy() {
  local st
  st="$(ui_state)"
  awk -v r="$1" -v c="$2" -F'[=,]' '
    $1 == "origin" { ox = $2; oy = $3 }
    $1 == "cell" { cw = $2; ch = $3 }
    END { printf "%d %d", ox + (c + 0.5) * cw, oy + (r + 0.5) * ch }' <<< "$st"
}

# cell_width: the width of one cell in pixels (float).
cell_width() { ui_field cell | cut -d, -f1; }

# word_xy <line ERE> <word>: screen coordinates of the middle of <word> on the
# last grid line matching <line ERE>.
word_xy() {
  local row line col
  row="$(grid_row "$1")"
  [ -n "$row" ] || fail "no grid line matches /$1/"
  line="$(grid_lines | sed -n "$((row + 1))p")"
  col="$(awk -v l="$line" -v w="$2" 'BEGIN { i = index(l, w); print (i ? i - 1 + int(length(w) / 2) : -1) }')"
  [ "$col" -ge 0 ] || fail "'$2' is not on line '$line'"
  cell_xy "$row" "$col"
}

# long_press <x> <y>
long_press() { adb shell input swipe "$1" "$2" "$1" "$2" 1200; }

# drag_rows <rows> <duration ms>: swipes down (towards older output) by <rows>
# terminal rows, starting a few rows from the top in the middle column.
drag_rows() {
  local x y ch dy
  read -r x y <<< "$(cell_xy 4 "$(($(ui_field cols) / 2))")"
  ch="$(ui_field cell | cut -d, -f2)"
  dy="$(awk -v ch="$ch" -v n="$1" 'BEGIN { printf "%d", ch * n }')"
  adb shell input swipe "$x" "$y" "$x" "$((y + dy))" "$2"
}

# tap_rect <left,top,right,bottom>
tap_rect() {
  local l t r b
  IFS=, read -r l t r b <<< "$1"
  adb shell input tap $(((l + r) / 2)) $(((t + b) / 2))
}


# expect_field <field> <awk condition on v> <what>: waits up to 20 s for a
# numeric header field to satisfy the condition, e.g. expect_field cols 'v < 60' ….
expect_field() {
  local i v=""
  for i in $(seq 1 40); do
    v="$(header_field "$1")"
    if [ -n "$v" ] && awk -v v="$v" "BEGIN { exit !($2) }"; then
      log "ok: $3 ($1=$v)"
      return 0
    fi
    sleep 0.5
  done
  dump_screen | head -n1 || true
  fail "$3: $1=$v does not satisfy '$2'"
}

# The IME service's own view of whether the soft keyboard is shown.
ime_shown() { adb shell dumpsys input_method | grep 'mInputShown=true' > /dev/null; }

# expect_ime_shown <what>: the keyboard is shown and the grid shrank above it.
expect_ime_shown() {
  local i
  for i in $(seq 1 20); do
    ime_shown && break
    sleep 0.5
  done
  ime_shown || fail "$1: the soft keyboard is not shown"
  expect_field rows "v < $ROWS_FULL" "$1"
}

# full_rows: hides the soft keyboard if it is up (whatever the grid size, e.g.
# after a zoom), waits for the grid to settle and prints its row count.
full_rows() {
  local i rows prev=""
  if ime_shown; then adb shell input keyevent KEYCODE_BACK; fi
  for i in $(seq 1 20); do
    ime_shown || break
    sleep 0.5
  done
  for i in $(seq 1 20); do
    rows="$(header_field rows)"
    [ -n "$rows" ] && [ "$rows" = "$prev" ] && break
    prev="$rows"
    sleep 0.5
  done
  ime_shown && rows=""
  printf '%s' "$rows"
}

# zoom <EQUALS|MINUS>: Ctrl+Alt+= / Ctrl+Alt+- from a hardware keyboard.
zoom() { adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_ALT_LEFT "KEYCODE_$1"; }

# ctrl_alt <KEY>: Ctrl+Alt+<KEY> from a hardware keyboard, e.g. ctrl_alt DPAD_UP.
ctrl_alt() { adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_ALT_LEFT "KEYCODE_$1"; }

# --- UI nodes ----------------------------------------------------------------

ui_dump() {
  adb shell rm -f /sdcard/ui.xml > /dev/null 2>&1 || true
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1 || true
  adb exec-out cat /sdcard/ui.xml 2> /dev/null || true
}

# node <fixed-string>: the first UI node whose attributes contain it.
node() { ui_dump | tr '<' '\n' | grep -F -- "$1" | head -n1 || true; }

wait_node() {
  local i n ui
  for i in $(seq 1 20); do
    ui="$(ui_dump | tr '<' '\n')"
    n="$(printf '%s' "$ui" | grep -F -- "$1" | head -n1 || true)"
    if [ -n "$n" ]; then
      printf '%s' "$n"
      return 0
    fi
    # Emulator flake: an ANR dialog of another app (e.g. "Pixel Launcher
    # isn't responding") covers the screen. Choose Wait and look again.
    if grep "isn't responding" <<< "$ui" > /dev/null; then
      echo "== dismissing ANR dialog: $(grep -o "text=\"[^\"]*isn't responding\"" <<< "$ui" | head -n1)" >&2
      n="$(grep -F 'text="Wait"' <<< "$ui" | head -n1 || true)"
      if [ -n "$n" ]; then tap_bounds "$n"; fi
    fi
    sleep 1
  done
  ui_dump > "$OUT/ui-missing.xml"
  fail "no UI node matching $1 (see ui-missing.xml)"
}

# tap_bounds <node>: taps the centre of a node's bounds.
tap_bounds() {
  local b
  b="$(printf '%s' "$1" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | tr '\n' ' ')"
  set -- $b
  adb shell input tap $(((${1} + ${3}) / 2)) $(((${2} + ${4}) / 2))
}

tap_node() { tap_bounds "$(wait_node "$1")"; }

# expect_node <selector> <attr="value">...: waits up to 10 s for the first node
# matching <selector> to have all the given attributes.
expect_node() {
  local sel="$1" i n a ok
  shift
  for i in $(seq 1 10); do
    n="$(node "$sel")"
    ok=1
    for a in "$@"; do printf '%s' "$n" | grep -qF -- "$a" || ok=0; done
    if [ "$ok" = 1 ]; then
      log "ok: $sel has $*"
      return 0
    fi
    sleep 1
  done
  echo "node: $n"
  ui_dump > "$OUT/ui-node-failed.xml"
  fail "$sel lacks one of: $*"
}

# All windows, including popups such as the floating text toolbar.
ui_dump_windows() {
  adb shell uiautomator dump --windows /sdcard/ui-all.xml > /dev/null 2>&1 || true
  adb exec-out cat /sdcard/ui-all.xml 2> /dev/null || true
}

# tap_text <text>: taps the node whose text is exactly <text>, in any window.
tap_text() {
  local i n
  for i in $(seq 1 10); do
    n="$(ui_dump | tr '<' '\n' | grep -F -- "text=\"$1\"" | head -n1 || true)"
    [ -n "$n" ] || n="$(ui_dump_windows | tr '<' '\n' | grep -F -- "text=\"$1\"" | head -n1 || true)"
    if [ -n "$n" ]; then
      tap_bounds "$n"
      return 0
    fi
    sleep 1
  done
  ui_dump_windows > "$OUT/ui-missing.xml"
  fail "no UI node with text '$1' (see ui-missing.xml)"
}

# node_edge <fixed-string> <n>: the <n>th number (1 left, 2 top, 3 right, 4 bottom) of the
# bounds of the first node matching it, in pixels.
node_edge() {
  node "$1" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | sed -n "${2}p"
}

# px_of_dp <dp>: device pixels in <dp> density-independent pixels.
px_of_dp() { echo $(($1 * $(adb shell wm density | grep -oE '[0-9]+' | tail -n1) / 160)); }

# insets_evidence <name>: what the system says about its bars, for the artifact (the
# cause of a clipped node is read from here, not guessed).
insets_evidence() {
  { echo "== wm size: $(adb shell wm size | tr '\n' ' ')"
    echo "== wm density: $(adb shell wm density | tr '\n' ' ')"
    adb shell dumpsys window 2> /dev/null | grep -iE 'InsetsSource|navigationBar|mStable|mDisplayFrame|mParentFrame' | head -n 40
  } > "$OUT/insets-$1.txt" || true
}

# expect_touch_target <fixed-string> <what>: the node is at least 48dp tall (the platform's
# minimum touch target; one pixel of rounding allowed).
#
# `uiautomator dump` clips every node at the end of the display's usable area, which on the
# API 30 three-button emulator is above the end of the app's own layout (the root views
# themselves report y=664 on a 720 px screen while the key row ends at 672). A bottom-row key
# can therefore read short although it is whole. When the dump says "short", the target is
# checked the way a user meets it: a tap on the last pixel of the nominal 48dp cell must
# reach the key (only the CTRL toggle shows a tap, so only it can be probed this way).
expect_touch_target() {
  local top bottom min full x y
  top="$(node_edge "$1" 2)"
  bottom="$(node_edge "$1" 4)"
  full=$(px_of_dp 48)
  min=$((full - 1))
  [ -n "$top" ] && [ -n "$bottom" ] || fail "$2: no node matching $1"
  if [ $((bottom - top)) -ge "$min" ]; then
    log "ok: $2 is $((bottom - top)) px tall (48dp = $full px)"
    return 0
  fi
  insets_evidence "$(printf '%s' "$2" | tr -c 'A-Za-z0-9' '-')"
  case "$1" in
    *key-CTRL*) ;;
    *) fail "$2: $((bottom - top)) px tall, below 48dp ($min px)" ;;
  esac
  x=$((($(node_edge "$1" 1) + $(node_edge "$1" 3)) / 2))
  y=$((top + full - 2))
  log "$2: the dump reports $((bottom - top)) px (clipped at the display edge); probing a tap at y=$y, the cell's last pixels"
  adb shell input tap "$x" "$y"
  expect_node "$1" 'checked="true"'
  tap_node "$1"
  expect_node "$1" 'checked="false"'
  log "ok: $2 reacts to a tap on its last pixel row (48dp = $full px, dump clipped it to $((bottom - top)) px)"
}

# swipe_node <fixed-string> <from-x%> <to-x%>: a horizontal swipe across a node's
# vertical middle, between two fractions of its width.
swipe_node() {
  local n b
  n="$(wait_node "$1")"
  b="$(printf '%s' "$n" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | tr '\n' ' ')"
  set -- $b "$2" "$3"
  local y=$(((${2} + ${4}) / 2)) w=$((${3} - ${1}))
  adb shell input swipe $((${1} + w * ${5} / 100)) "$y" $((${1} + w * ${6} / 100)) "$y" 300
}

# --- system UI -----------------------------------------------------------------

app_focused() { adb shell dumpsys window | grep -E 'mCurrentFocus=' | grep "$PKG" > /dev/null; }

# expect_focus <yes|no> <what>: waits up to 10 s for the app window to (not) have focus.
expect_focus() {
  local i
  for i in $(seq 1 20); do
    if app_focused; then [ "$1" = yes ] && break; else [ "$1" = no ] && break; fi
    sleep 0.5
  done
  if app_focused; then [ "$1" = yes ] || fail "$2"; else [ "$1" = no ] || fail "$2"; fi
  log "ok: $2"
}

wake_lock_held() { adb shell dumpsys power | grep -E "PARTIAL_WAKE_LOCK +'ferrux:sessions'" > /dev/null; }

# The window flags (fl=…) of the terminal Activity's window.
window_flags() {
  adb shell dumpsys window windows |
    awk '/Window #/ { w = $0 } /fl=/ && w ~ /dev.ferrux.app.MainActivity/ { print }'
}

screen_kept_on() { window_flags | grep KEEP_SCREEN_ON > /dev/null; }

# wait_for <what> <command…>: waits up to 10 s for a command to succeed.
wait_for() {
  local what="$1" i
  shift
  for i in $(seq 1 20); do
    if "$@"; then
      log "ok: $what"
      return 0
    fi
    sleep 0.5
  done
  fail "$what"
}

not() { ! "$@"; }

service_running() {
  adb shell dumpsys activity services "$PKG" | grep "ServiceRecord.*FerruxService" > /dev/null
}

activity_dump() {
  local dump
  dump="$(adb shell dumpsys activity activities)" || return 1
  [[ "$dump" == *'ACTIVITY MANAGER ACTIVITIES'* ]] || return 1
  printf '%s\n' "$dump"
}

# shellcheck source=ci-activity.sh
. "$HERE/ci-activity.sh"

# wait_activity_stopped <what>: like wait_for, but a timeout shows the Activity
# records it saw, so an unrecognized dump format fails with evidence.
wait_activity_stopped() {
  local i records=""
  for i in $(seq 1 20); do
    records="$(activity_dump | app_activity_records)" || records="(could not read activity state)"
    if app_activity_stopped <<< "$records"; then
      log "ok: $1"
      return 0
    fi
    sleep 0.5
  done
  log "Activity records at timeout:"
  printf '%s\n' "${records:-(none)}"
  adb shell dumpsys activity activities | grep -F "$PKG/" | head -n 20 || true
  fail "$1"
}

# Android keeps a finishing activity in the task until teardown completes.
# Show the actual records while waiting so a persistent Activity fails visibly.
wait_exit_activity_gone() {
  local i dump records last=""
  for i in $(seq 1 20); do
    dump="$(activity_dump)" || fail "could not read activity state after Exit"
    records="$(app_activity_records <<< "$dump")"
    if [ -z "$records" ]; then
      if grep 'ActivityRecord' <<< "$dump" | grep -F " $PKG/" > /dev/null; then
        log "only non-task references to the Activity remain after Exit"
      fi
      log "ok: no Activity left ($i teardown probes)"
      return 0
    fi
    if [ "$records" != "$last" ]; then
      log "activity still present after Exit:"
      printf '%s\n' "$records"
      last="$records"
    fi
    sleep 0.5
  done
  fail "an Activity is still around after waiting for Exit teardown"
}

# shade_node <fixed-string>: opens the notification shade and waits for a node,
# expanding our notification if its actions are folded away.
shade_node() {
  local i n
  adb shell cmd statusbar expand-notifications
  for i in $(seq 1 20); do
    n="$(node "$1")"
    if [ -n "$n" ]; then
      printf '%s' "$n"
      return 0
    fi
    # Collapsed notifications hide their actions; the expand button shows them.
    [ "$i" = 5 ] && { n="$(node 'content-desc="Expand"')"; [ -n "$n" ] && tap_bounds "$n"; }
    sleep 1
  done
  ui_dump > "$OUT/ui-missing.xml"
  fail "no notification node matching $1 (see ui-missing.xml)"
}

# --- soft keyboard -----------------------------------------------------------

# Gboard pops up when `input text` starts typing. ROWS_FULL (measured at
# launch, keyboard hidden) is the ground truth: fewer rows = keyboard up.
hide_ime() {
  local i rows
  rows="$(header_field rows)"
  [ -n "$rows" ] && [ "$rows" -lt "$ROWS_FULL" ] || return 0
  adb shell input keyevent KEYCODE_BACK # consumed by the IME while it is shown
  for i in $(seq 1 20); do
    rows="$(header_field rows)"
    [ "$rows" -ge "$ROWS_FULL" ] && return 0
    sleep 0.5
  done
  fail "could not hide the soft keyboard ($rows < $ROWS_FULL rows)"
}

# Uses the IME's own state, independent of font and display changes.
hide_keyboard() {
  if ime_shown; then adb shell input keyevent KEYCODE_BACK; fi
  wait_for "soft keyboard hidden" not ime_shown
}

fixture_settings() {
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SET_UI_FIXTURE "$@" > /dev/null
}

# The CTRL double tap has a 350 ms window, shorter than two separate `input tap` processes
# take, so the Locked state is set through a debug hook (the gesture is a unit test with a
# frozen clock). What this checks is the key as the user meets it: the accessibility node is
# on, and the terminal really keeps the modifier for more than one key, which Once does not.
lock_ctrl() {
  local tag='resource-id="key-CTRL"'
  expect_node "$tag" 'checked="false"'
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SET_MODIFIER --es mod CTRL --es state Locked > /dev/null
  expect_node "$tag" 'checked="true"'
}

# unlock_ctrl: a real tap on a locked CTRL turns it off.
unlock_ctrl() {
  tap_node 'resource-id="key-CTRL"'
  expect_node 'resource-id="key-CTRL"' 'checked="false"'
}

# expect_ctrl_locked_behaviour: two keys sent one after the other with CTRL locked are both
# control characters (the line discipline echoes ^A^B), unlike an armed (Once) CTRL, which
# applies to the first key only (StickyModifierStateTest).
expect_ctrl_locked_behaviour() {
  send_text 'cat\n'
  sleep 1
  lock_ctrl
  send_text 'a'
  send_text 'b'
  expect_screen '\^A\^B' "a locked CTRL applied to two keys in a row"
  send_text 'c' # ^C ends cat
  expect_screen '^~ \$' "back at the prompt after ^C"
  unlock_ctrl
}

# Pair the disputed widths and the midpoint on both Android font-scaling implementations.
large_font_keys() {
  local theme="$1" width="$2" layout="$3"
  local prefix="audit-keys-$theme-$width-$layout"
  adb shell wm size "${width}x720"
  fixture_settings --es theme "$theme" --es keys "$layout"
  expect_ui settings "^theme:$theme,.*extraKeys:$layout," "theme and key layout applied"
  wait_node 'resource-id="key-CTRL"' > /dev/null
  if [ "$layout" = TWO_ROWS ]; then
    wait_node 'resource-id="key-HOME"' > /dev/null
    expect_touch_target 'resource-id="key-PGUP"' "Page Up (top row) at 1.5 font scale, ${width}dp"
    expect_touch_target 'resource-id="key-CTRL"' "Control (bottom row) at 1.5 font scale, ${width}dp"
  else
    expect_touch_target 'resource-id="key-CTRL"' "Control at 1.5 font scale, ${width}dp"
  fi
  lock_ctrl
  shot "$prefix"
  unlock_ctrl
}

# --- input -------------------------------------------------------------------

# wait_ime_settled: if the soft keyboard is coming up, waits (up to 5 s) until the
# grid has shrunk and stopped changing.
wait_ime_settled() {
  local i prev="" rows
  for i in $(seq 1 20); do
    rows="$(header_field rows)"
    if [ -n "$rows" ] && [ "$rows" -lt "${ROWS_FULL:-0}" ] && [ "$rows" = "$prev" ]; then
      return 0
    fi
    prev="$rows"
    sleep 0.25
  done
}

# show_ime: brings the soft keyboard up through the debug hook (if it is hidden)
# and waits for it to settle. Keystrokes injected while Gboard is still starting
# get reordered or lost ("echo" -> "ehco", "errux").
show_ime() {
  local rows
  rows="$(header_field rows)"
  if [ -n "$rows" ] && [ "$rows" -ge "${ROWS_FULL:-0}" ]; then
    adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.SHOW_IME > /dev/null
  fi
  wait_ime_settled
}

# ime_ready: the IME service reports the soft keyboard shown and our terminal as
# the view it serves, so injected keys reach a live input connection. (Keys
# injected while Gboard is still binding get dropped or reordered: "llo ferrux".)
# (Here and above: `cmd | grep PATTERN > /dev/null`, not `grep -q`. Under
# pipefail, grep -q exiting at the first match kills `cmd` with SIGPIPE, and the
# pipeline then reports "no match".)
ime_ready() {
  local d
  d="$(adb shell dumpsys input_method 2> /dev/null)"
  grep 'mInputShown=true' <<< "$d" > /dev/null || return 1
  # The dump lists every client connection; ours must be among the served ones
  # (others, such as fallback connections, show mServedView=null).
  grep 'mServedView=[^ ]*TerminalView' <<< "$d" > /dev/null
}

# wait_ime_ready: brings the keyboard up and waits (up to 10 s) until ime_ready
# holds and the grid has settled above it.
wait_ime_ready() {
  local i
  show_ime
  for i in $(seq 1 20); do
    ime_ready && break
    sleep 0.5
  done
  if ! ime_ready; then
    adb shell dumpsys input_method | grep -E 'mInputShown|mServedView|mCurFocusedWindow' | head -n5 || true
    # A system dialog over the app takes the focus the keyboard needs.
    adb shell dumpsys window | grep -E 'mCurrentFocus=' || true
    fail "the soft keyboard never became ready"
  fi
  wait_ime_settled
}

# stable_rows: the grid's row count once it has stayed the same for a second
# (up to 10 s), e.g. while the window insets settle after launch.
stable_rows() {
  local i rows prev="" same=0
  for i in $(seq 1 20); do
    rows="$(header_field rows)"
    if [ -n "$rows" ] && [ "$rows" = "$prev" ]; then
      same=$((same + 1))
      [ "$same" -ge 2 ] && break
    else
      same=0
    fi
    prev="$rows"
    sleep 0.5
  done
  printf '%s' "$rows"
}

# wait_line <text>: waits (up to 5 s) for the prompt line to end with <text>;
# prints the line and fails if it doesn't.
wait_line() {
  local i line=""
  for i in $(seq 1 20); do
    line="$(grid_lines | grep -v '^$' | tail -n1)"
    case "$line" in *"$1") return 0 ;; esac
    sleep 0.25
  done
  echo "$line"
  return 1
}

# type_text <text>: types into the terminal through its own input path (what an
# IME commit calls), via the debug TYPE broadcast. Most steps test the terminal,
# not the keyboard, so they shouldn't depend on Gboard's start-up timing. The
# keyboard is still brought up first, so the grid has the same size as with real
# typing. Real IME typing is covered by type_text_ime (step 02, the CTRL step).
# Use %s for spaces, as with `adb shell input text`.
type_text() {
  local text="${1//%s/ }" want line
  want="${text% }"
  show_ime
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.TYPE \
    --es b64 "$(printf '%s' "$text" | base64 | tr -d '\n')" > /dev/null
  line="$(wait_line "$want")" || fail "typed '$want' through the terminal, but the line shows '$line'"
}

# send_text <text>: sends text (or keys a running program reads, e.g. q) through
# the terminal's input path, without checking the prompt line. \n is Enter.
send_text() {
  adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.TYPE \
    --es b64 "$(printf "$1" | base64 | tr -d '\n')" > /dev/null
}

type_line() {
  type_text "$1"
  send_text '\n'
}

# type_text_ime <text>: types through the soft keyboard (`adb shell input text`),
# only once the IME reports itself ready. If keys still go missing, that is
# logged as a warning (so it shows in the run summary) and the line is retyped
# once; a real input bug fails twice. `input text` needs %s for spaces; keep shell
# metacharacters out (adb shell passes the string through the device's sh).
type_text_ime() {
  local want="${1//%s/ }" attempt line
  want="${want% }"
  wait_ime_ready
  for attempt in 1 2; do
    adb shell input text "$1"
    line="$(wait_line "$want")" && return 0
    echo "::warning::IME typing: typed '$want' but the line shows '$line'; retyping"
    # Erase what reached the line (after the 4-character "~ $ " prompt).
    adb shell input keyevent $(printf 'KEYCODE_DEL %.0s' $(seq 1 $((${#line} > 4 ? ${#line} - 4 : 1))))
    sleep 0.5
  done
  fail "could not type '$want' with the soft keyboard (line: '$line')"
}

type_line_ime() {
  type_text_ime "$1"
  adb shell input keyevent KEYCODE_ENTER
}

# run_line <command>: types a command and waits for the next prompt, so the next
# input is not typed ahead into the running command.
run_line() {
  local i
  type_line "$1"
  for i in $(seq 1 40); do
    [ "$(grid_lines | grep -v '^$' | tail -n1)" = '~ $' ] && return 0
    sleep 0.25
  done
  fail "no prompt after '$1'"
}

# --- crash detection ---------------------------------------------------------

check_crash() {
  adb logcat -d -v threadtime > "$OUT/logcat-full.txt" || true
  grep -E "$PKG|AndroidRuntime|DEBUG|crash_dump|libc|ferrux|FerruxDump" "$OUT/logcat-full.txt" > "$OUT/logcat-app.txt" || true
  if grep -A2 'FATAL EXCEPTION' "$OUT/logcat-full.txt" | grep "Process: $PKG" > /dev/null; then
    grep -A30 'FATAL EXCEPTION' "$OUT/logcat-full.txt" | head -60
    fail "Java crash in $PKG"
  fi
  if grep -Eq ">>> $PKG <<<|Fatal signal .*\($PKG\)" "$OUT/logcat-full.txt"; then
    grep -E -A20 ">>> $PKG <<<|Fatal signal" "$OUT/logcat-full.txt" | head -60
    fail "native crash in $PKG"
  fi
  adb shell pidof "$PKG" > /dev/null || fail "$PKG is not running"
}
trap 'check_crash || true' EXIT

# --- run ---------------------------------------------------------------------

adb wait-for-device
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
# No "<app> isn't responding" / crash dialogs from other apps: on a cold emulator
# the launcher sometimes stalls, and its dialog takes window focus from the app
# under test (the soft keyboard then never connects). Our own crashes are still
# caught from logcat by check_crash.
adb shell settings put global hide_error_dialogs 1
adb shell cmd overlay enable com.android.internal.systemui.navbar.threebutton 2>/dev/null || true
adb shell wm size | tee "$OUT/display.txt"

adb install -r -g "$APK"
# The notification-permission dialog would cover the terminal.
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS 2> /dev/null || true
adb logcat -c
adb shell am start -W -n "$ACTIVITY"

log "00a: a fresh install opens the first-run setup"
expect_screen '^sessions=0 .*setup=idle' "setup screen waiting for the user, no session yet"
wait_node 'text="Download and install"' > /dev/null
wait_node 'text="Ferrux package sources' > /dev/null
shot 00a-setup

log "00b: bootstrap download + install"
tap_node 'text="Download and install"'
# The progress UI animates, so uiautomator cannot dump it; the app's own
# state (DebugReceiver header) tells when a screenshot shows progress. One
# device-side command reads the state, takes the screenshot and reads the
# state again (setup takes only seconds): both in progress means the
# screenshot shows the progress screen.
dump_cmd="am broadcast -n $RECEIVER -a dev.ferrux.debug.DUMP_SCREEN > /dev/null; run-as $PKG head -n1 files/debug-screen.txt"
setup_of() { tr ' ' '\n' <<< "$1" | sed -n 's/^setup=//p'; }
progress_re='^(downloading|verifying|extracting|finishing)$'
captured=
seen=
for i in $(seq 1 600); do
  out="$(adb shell "$dump_cmd; screencap -p /data/local/tmp/progress.png; $dump_cmd" | tr -d '\r')"
  before="$(setup_of "$(sed -n 1p <<< "$out")")"
  after="$(setup_of "$(sed -n 2p <<< "$out")")"
  [ "$before" = "${seen##* }" ] || seen="$seen $before"
  # A tap that did not start the download (a run of the full job saw 1200 idle
  # dumps in a row) is repeated, as a user would, instead of waiting it out.
  if [ "$after" = idle ]; then
    idle_run=$((${idle_run:-0} + 1))
    if [ "$idle_run" -ge 20 ] && [ "${idle_taps:-0}" -lt 3 ]; then
      idle_taps=$((${idle_taps:-0} + 1)); idle_run=0
      echo "::warning::setup still idle after the tap; tapping Download and install again ($idle_taps/3)"
      dump_screen
      tap_node 'text="Download and install"'
    fi
  else
    idle_run=0
  fi
  case "$after" in
    failed)
      dump_screen
      # The app already retries server errors; if GitHub is still failing,
      # do what a user would: tap Try again (twice at most).
      retries=$((${retries:-0} + 1))
      [ "$retries" -le 2 ] || fail "bootstrap installation failed"
      echo "::warning::bootstrap setup failed; tapping Try again ($retries/2)"
      tap_node 'text="Try again"'
      continue
      ;;
  esac
  if [ -z "$captured" ] && grep -E "$progress_re" <<< "$before" > /dev/null && grep -E "$progress_re" <<< "$after" > /dev/null; then
    adb exec-out cat /data/local/tmp/progress.png > "$OUT/00b-bootstrap-progress.png"
    captured=1
    log "screenshot 00b-bootstrap-progress (setup=$before -> $after)"
  fi
  [ "$after" = installed ] && break
done
log "setup states seen:$seen"
if [ -z "$captured" ]; then
  # The smoke job publishes no screenshots; only the full job must show it.
  [ "$MODE" = smoke ] || fail "never caught the setup progress screen (states seen:$seen)"
  log "setup finished before a progress screenshot could be taken"
fi
expect_screen '^sessions=1 .*bootstrap=installed setup=installed' "bootstrap installed, session started" 180

log "01: the session is a login bash from \$PREFIX"
expect_screen '^~ \$' "bash prompt visible"
ROWS_FULL="$(stable_rows)" # right after launch the insets may still be settling
log "grid at launch: ${ROWS_FULL} rows x $(header_field cols) cols"
[ "$ROWS_FULL" -ge 30 ] || fail "terminal only has $ROWS_FULL rows on a full screen"
type_line 'echo%s$PREFIX'
expect_screen '^/data/data/dev\.ferrux/files/usr$' "echo \$PREFIX"
# $0 of the session shell with the prefix stripped: it is $PREFIX/bin/bash.
type_line 'echo%sshell=${0#$PREFIX}'
expect_screen '^shell=/bin/bash$' "session shell is \$PREFIX/bin/bash"
type_line 'bash%s--version'
expect_screen '^GNU bash, version [0-9]' "bash --version"
hide_ime
# A terminal canvas can paint over Compose siblings even when UI Automator finds
# their nodes. Check the pixels inside the active tab, excluding the system bar.
tab_node='content-desc="Terminal 1,'
tab_bounds="$(wait_node "$tab_node" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | xargs)"
read -r tab_l tab_t tab_r tab_b <<< "$tab_bounds"
tab_paint="$(frame_fact region "$tab_l" "$tab_t" "$tab_r" "$tab_b")" || fail "could not sample session tab"
awk -v ratio="${tab_paint##* }" 'BEGIN { exit !(ratio >= 3) }' || fail "session tab painted over: $tab_paint"
log "session tab: $tab_paint"
shot 01-bash

log "02: echo"
# Real soft-keyboard typing (most other steps type through the debug hook).
type_line_ime 'echo%shello%sferrux'
expect_screen '^hello ferrux$' "echo output in grid"
hide_ime
shot 02-echo
check_crash

log "02c: CTRL locked keeps applying"
expect_ctrl_locked_behaviour

# --- Settings ----------------------------------------------------------------

# open_settings: drawer → Settings (the ☰ extra key, or an edge swipe when the
# extra keys are hidden), then waits for the theme picker.
open_settings() {
  hide_keyboard
  if [ -n "$(node 'content-desc="Sessions"')" ]; then
    tap_node 'content-desc="Sessions"'
  else
    local y
    y="$(ui_field origin | cut -d, -f2)"
    adb shell input swipe 12 $((y + 600)) 500 $((y + 600)) 250
    sleep 0.5
    if [ -z "$(node 'text="Settings"')" ]; then
      adb shell am start -n "$ACTIVITY" > /dev/null 2>&1 || true
      sleep 0.5
      adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.OPEN_DRAWER > /dev/null
    fi
  fi
  tap_node 'text="Settings"'
  wait_node 'content-desc="Back"' > /dev/null
}

# close_settings [keyboard-up]: Back, then checks that the same terminal has focus and that
# closing did not revive a keyboard that was hidden (open_settings hides it first).
close_settings() {
  adb shell input keyevent KEYCODE_BACK
  local i closed=0
  for i in $(seq 1 20); do
    if [ -z "$(node 'content-desc="Back"')" ]; then closed=1; break; fi
    sleep 0.5
  done
  [ "$closed" = 1 ] || fail "Settings did not close"
  expect_ui focused '^1$' "the terminal has focus after Settings closed"
  [ "${1:-}" = keyboard-up ] && return 0
  # The system restores a keyboard asynchronously; give it time to show itself.
  sleep 2
  ime_shown && fail "closing Settings brought the soft keyboard back"
  log "ok: the soft keyboard stayed hidden after Settings closed"
}

# settings_tap <fixed string>: scrolls the settings list until a node matching
# it is on screen, then taps it.
settings_tap() {
  local i n bottom limit
  # The list scrolls behind the navigation bar, so a node there is "visible" but a tap on
  # it would hit the bar: only tap nodes that end above it.
  limit=$(($(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -n1 | cut -dx -f2) - $(px_of_dp 72)))
  for i in $(seq 1 8); do
    n="$(node "$1")"
    if [ -n "$n" ]; then
      bottom="$(printf '%s' "$n" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | sed -n 4p)"
      if [ "${bottom:-0}" -le "$limit" ]; then
        tap_bounds "$n"
        return 0
      fi
    fi
    adb shell input swipe 540 1700 540 1000 400
    sleep 0.5
  done
  ui_dump > "$OUT/ui-missing.xml"
  fail "no settings item matching $1 (see ui-missing.xml)"
}

# The audit scenarios (also run on API 30 for the large-font previews below).

# The audit scenarios; the large-font previews also run on API 30 (smoke) below.
# shellcheck source=scripts/ci-ui-audit.sh
source "$HERE/ci-ui-audit.sh"

if [ "$MODE" = smoke ]; then
  adb shell wm density 160
  adb shell settings put system font_scale 1.5
  for theme in nord solarized-light; do
    for width in 320 340 360; do
      large_font_keys "$theme" "$width" TWO_ROWS
      large_font_keys "$theme" "$width" ONE_ROW
    done
    # The two app-owned Settings previews (font sample, key cap) at the same narrow viewport.
    audit_step audit_narrow_samples "$theme" 320
  done
  adb shell settings put system font_scale 1.0
  adb shell wm size reset
  adb shell wm density reset
  check_crash
  log "smoke and narrow-key checks passed"
  exit 0
fi

log "02a: pkg install from the Ferrux repository"
# CI only: GitHub's release downloads occasionally answer 504. Retry harder,
# and make `apt update` fail on a failed fetch so the marker below is honest.
printf 'Acquire::Retries "8";\nAPT::Update::Error-Mode "any";\n' |
  adb shell "run-as $PKG sh -c 'cat > files/usr/etc/apt/apt.conf.d/99-ci'"
# Markers are computed by the shell, so they cannot match the typed command
# line, and they only print if the command succeeded.
type_line 'pkg%supdate%s&&%secho%sUPDATED-$((1+1))'
expect_screen '^UPDATED-2$' "pkg update" 300
type_line 'pkg%sinstall%s-y%spython%sgit%s&&%secho%sPKG-$((40+2))'
if ! (expect_screen '^PKG-42$' "pkg install -y python git" 900); then
  shot 02a-pkg-install-failed
  # The grid only holds the tail; apt keeps the whole dpkg transcript.
  echo "--- \$PREFIX/var/log/apt/term.log (tail) ---"
  adb exec-out run-as "$PKG" tail -n 120 files/usr/var/log/apt/term.log || true
  fail "pkg install -y python git failed"
fi
hide_ime
shot 02a-pkg-install
check_crash

log "02a: python and git run"
type_line "python%s-c%s'print(6*7)'"
expect_screen '^42$' "python -c 'print(6*7)' printed 42"
type_line 'git%s--version'
expect_screen '^git version [0-9]' "git --version"
hide_ime
shot 02a-python
check_crash

log "02b: clear empties the screen, also after the keyboard closes (#30)"
# `clear` (toybox) writes ESC[2J ESC[H. With the keyboard up the grid is short;
# hiding the keyboard must not pull the cleared lines back into view.
type_line 'seq%s1%s60'
expect_screen '^60$' "60 lines printed"
run_line 'clear'
[ "$(grid_lines | head -n1)" = '~ $' ] || { grid_lines | head -n5; fail "after clear the first row is not the prompt"; }
rows_clear="$(header_field rows)"
log "ok: cleared with the keyboard up ($rows_clear rows)"
hide_ime
expect_screen "rows=$ROWS_FULL " "keyboard hidden, full grid"
first="$(grid_lines | head -n1)"
[ "$first" = '~ $' ] || { grid_lines | head -n5; fail "the cleared output came back when the keyboard closed (first row: '$first')"; }
[ -z "$(grid_lines | sed -n '2,$p' | grep -v '^$')" ] || { grid_lines | head -n5; fail "rows below the prompt are not empty"; }
log "ok: first row is the prompt, the rest is empty ($rows_clear -> $ROWS_FULL rows)"
shot 02b-clear

log "03: ls + colours"
adb shell "run-as $PKG sh -c 'cat > files/home/colors.sh'" < "$HERE/ci-colors.sh"
type_line 'ls%s-la%s/system'
expect_screen 'build\.prop' "ls -la /system output"
type_line 'sh%scolors.sh'
expect_screen '^truecolor ok$' "colour test ran"
hide_ime
shot 03-colors

log "04: soft keyboard resizes the terminal"
hide_ime
rows_before="$(header_field rows)"
tap_node 'content-desc="Terminal"'
for i in $(seq 1 20); do
  rows_now="$(header_field rows)"
  [ -n "$rows_now" ] && [ "$rows_now" -lt "$rows_before" ] && break
  sleep 1
done
[ "$rows_now" -lt "$rows_before" ] || fail "terminal did not shrink above the IME ($rows_before -> $rows_now rows)"
log "ok: rows $rows_before -> $rows_now with IME"
adb shell dumpsys input_method | grep -E 'mInputShown|isInputViewShown' | head -n3 || true
shot 04-ime

log "05: drawer with two sessions"
tap_node 'content-desc="Sessions"'
wait_node 'text="New session"' > /dev/null
tap_node 'text="New session"'
expect_screen '^sessions=2 ' "second session created"
expect_screen '^~ \$' "second session prompt"
tap_node 'content-desc="Sessions"'
wait_node 'text="Session 1"' > /dev/null
wait_node 'text="Session 2"' > /dev/null
shot 05-drawer
tap_node 'text="Session 2"'
sleep 1

log "06: CTRL toggle, as accessibility services see it"
# The keys are found by resource-id (their test tag); content-desc is the spoken name.
CTRL='resource-id="key-CTRL"'
# Diagnostics: the extra keys' accessibility nodes (and their children) as uiautomator sees them.
ui_dump > "$OUT/ui-06-keys.xml"
tr '<' '\n' < "$OUT/ui-06-keys.xml" | awk '/resource-id="key-/ { n = 3 } n > 0 { print; n-- }' | head -n 40 | cut -c1-400
expect_node "$CTRL" 'content-desc="Control"' 'checkable="true"' 'checked="false"' 'clickable="true"'
expect_node 'resource-id="key-ESC"' 'content-desc="Escape"' 'clickable="true"'
expect_node 'resource-id="key-Up"' 'content-desc="Up arrow"' 'clickable="true"'
expect_node 'resource-id="key-/"' 'content-desc="Slash"' 'clickable="true"'
# Behavioural check: CTRL applies to exactly the next key. Ctrl+A moves to
# the start of the line in mksh, then '#' (unmodified) comments the line out.
type_text_ime 'echo%sX' # the CTRL keys below are typed with the soft keyboard
tap_node "$CTRL"
expect_node "$CTRL" 'checked="true"'
shot 06-ctrl
adb shell input text a
adb shell "input text '#'" # quoted: # starts a comment in the device shell
expect_screen '^~ \$ #echo X$' "CTRL+A then # (modifier applied to one key only)"
expect_node "$CTRL" 'checked="false"'
adb shell input keyevent KEYCODE_ENTER
expect_screen '^sessions=2 ' "sessions still alive"
# A double tap locks CTRL: it stays checked after a key, until tapped again.
xy="$(node "$CTRL" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]\[[0-9]+,[0-9]+\]"' | grep -oE '[0-9]+' | tr '\n' ' ' |
  awk '{ printf "%d %d", ($1 + $3) / 2, ($2 + $4) / 2 }')"
adb shell "input tap $xy; input tap $xy"
expect_node "$CTRL" 'checked="true"'
shot 06b-ctrl-locked
adb shell input text u # ^U on an empty line: harmless
expect_node "$CTRL" 'checked="true"'
log "ok: locked CTRL stays on after a key"
tap_node "$CTRL"
expect_node "$CTRL" 'checked="false"'

log "07: long press selects a word, with handles and the action mode"
run_line 'clear'
type_line 'echo%sselect%sFERRUXWORD%sdone'
expect_screen '^select FERRUXWORD done$' "selection test line"
hide_ime
LINE='^select FERRUXWORD done$'
long_press $(word_xy "$LINE" FERRUXWORD)
expect_ui selection '^FERRUXWORD$' "long press selected the word"
expect_ui handles '^2$' "both selection handles shown"
expect_ui actionMode '^Copy\|.*Select all' "floating action mode with Copy … Select all"
sleep 1 # let the toolbar fade in
shot 07-selection
tap_text Copy
expect_ui clipboard '^FERRUXWORD$' "Copy put the word on the clipboard"
expect_ui selecting '^0$' "Copy ended selection mode"
expect_ui handles '^0$' "handles gone"

log "08: double tap selects a word, triple tap the line"
xy="$(word_xy "$LINE" done)"
adb shell "input tap $xy; input tap $xy"
expect_ui selection '^done$' "double tap selected a word"
sleep 1
adb shell "input tap $xy; input tap $xy; input tap $xy"
expect_ui selection '^select FERRUXWORD done$' "triple tap selected the line"
adb shell input keyevent KEYCODE_BACK
expect_ui selecting '^0$' "Back ended selection mode"

log "09: dragging the end handle extends the selection"
long_press $(word_xy "$LINE" select)
expect_ui selection '^select$' "long press selected 'select'"
expect_ui actionMode 'Copy' "action mode shown"
# At column 0 the start handle would hang off the left edge: it flips inside (#21).
expect_ui startHandle '^[0-9]+,[0-9]+,[0-9]+,[0-9]+:mirrored$' "start handle at column 0 is fully on screen, mirrored"
handle="$(ui_field endHandle)"
[ -n "$handle" ] || fail "end handle not shown"
cw="$(cell_width)"
# The end handle sits after 'select' (column 6); drag it after 'done' (column 22).
read -r hx hy dx <<< "$(awk -F, -v cw="$cw" '{ printf "%d %d %d", ($1 + $3) / 2, ($2 + $4) / 2, 16 * cw }' <<< "$handle")"
adb shell input swipe "$hx" "$hy" "$((hx + dx))" "$hy" 1000
expect_ui selection '^select FERRUXWORD done$' "end handle dragged to the end of the line"
sleep 1
shot 08-handle-drag
tap_text 'Select all'
expect_ui selection '\\n.*select FERRUXWORD done' "Select all covers earlier lines too"
sleep 1
shot 09-select-all
adb shell input keyevent KEYCODE_BACK
expect_ui selecting '^0$' "Back ended selection mode"

log "10: long press on blank space offers Paste"
type_text 'echo%s'
rows="$(ui_field rows)"
long_press $(cell_xy "$((rows - 1))" 10)
tap_text Paste
# The paste is asynchronous: wait for it on the prompt line before pressing Enter,
# or Enter can overtake it.
expect_screen '^~ \$ echo FERRUXWORD$' "pasted text is on the prompt line"
adb shell input keyevent KEYCODE_ENTER
expect_screen '^FERRUXWORD$' "pasted text reached the shell"
hide_ime

log "11: hyperlinks: OSC 8 underline, Open link"
adb shell "run-as $PKG sh -c 'cat > files/home/links.sh'" < "$HERE/ci-hyperlink.sh"
run_line 'clear'
type_line 'sh%slinks.sh'
expect_screen '^links ok$' "hyperlink script ran"
hide_ime
expect_ui links '=https://ferrux\.dev/docs' "OSC 8 link is in the snapshot"
long_press $(word_xy '^Ferrux docs here$' docs)
expect_ui link '^https://ferrux\.dev/docs$' "the selection is on the hyperlink"
expect_ui actionMode 'Open link' "Open link offered"
sleep 1
shot 10-hyperlink
adb shell input keyevent KEYCODE_BACK
expect_ui selecting '^0$' "Back ended selection mode"
long_press $(word_xy '^plain https' 'https://example.com/plain')
expect_ui selection '^https://example\.com/plain$' "long press selected the whole URL"
expect_ui actionMode 'Open link' "Open link offered for a plain URL"
adb shell input keyevent KEYCODE_BACK
expect_ui selecting '^0$' "Back ended selection mode"

log "12: scrollback: drag, fling, scrollbar and the jump button"
run_line 'clear'
type_line 'seq%s1%s400'
expect_screen '^400$' "400 lines printed"
hide_ime
expect_ui history '^[0-9]{3,}$' "hundreds of lines of history"
expect_ui offset '^0$' "starts on the live screen"
expect_ui jumpButton '^$' "no jump button on the live screen"
drag_rows 10 1500
expect_ui offset '^([89]|1[0-2])$' "a slow 10-row drag scrolled back about 10 lines"
expect_ui scrollbar '^1$' "scrollbar shown while scrolled back"
expect_ui jumpButton '^[0-9]+,[0-9]+,[0-9]+,[0-9]+$' "jump-to-live button shown"
off1="$(ui_field offset)"
expect_screen "^$((400 - ROWS_FULL - off1 + 3))\$" "the grid shows older lines"
shot 11-scrollback
# A fast swipe of 10 rows moves the view by exactly 10 lines when no fling follows, and by
# more when the lift-off velocity starts one. A loaded emulator sometimes delivers the swipe
# too slowly for the platform's fling threshold (offset 10 -> 20, nothing after the finger), so
# a quick swipe gets up to three tries, each faster than the last, before it counts as a failure.
flung=
for swipe_ms in 60 40 25; do
  before="$(ui_field offset)"
  drag_rows 10 "$swipe_ms"
  sleep 2 # let the fling settle
  off2="$(ui_field offset)"
  if [ "$off2" -gt $((before + 15)) ]; then
    flung=1
    break
  fi
  log "swipe of $swipe_ms ms moved the view $before -> $off2 without a fling; retrying faster"
done
[ -n "$flung" ] || fail "fling did not carry on after three quick swipes: last offset $before -> $off2"
log "ok: fling carried on after the finger lifted (offset $before -> $off2)"
tap_rect "$(ui_field jumpButton)"
expect_ui offset '^0$' "jump button returned to the live screen"
expect_screen '^400$' "live screen again"

log "13: on the alternate screen a swipe sends arrow keys"
adb shell "run-as $PKG sh -c 'cat > files/home/mouse.sh'" < "$HERE/ci-mouse.sh"
type_line 'sh%smouse.sh%salt'
expect_screen '^ALTSCREEN alt' "full-screen probe started"
hide_ime
drag_rows 3 1000
expect_screen '1b 5b 41 1b 5b 41' "the program received Up arrows"
expect_ui offset '^0$' "the view itself did not scroll"
expect_ui scrollbar '^0$' "no scrollbar on the alternate screen"
shot 12-altscreen-scroll
send_text q
expect_screen '^ALTSCREEN done$' "probe exited"

log "14: with mouse reporting, swipes are wheel events and taps are clicks"
type_line 'sh%smouse.sh%smouse'
expect_screen '^ALTSCREEN mouse' "probe started with mouse reporting"
hide_ime
drag_rows 3 1000
expect_screen '1b 5b 3c 36 34 3b' "the program received wheel-up events (ESC[<64;)"
adb shell input tap $(cell_xy 2 4)
expect_screen '1b 5b 3c 30 3b 35 3b 33 4d 1b 5b 3c 30 3b 35 3b 33 6d' "a tap is a click at column 5, row 3 (ESC[<0;5;3M/m)"
hide_ime
shot 13-mouse
send_text q
expect_screen '^ALTSCREEN done$' "probe exited"

log "15: an OSC 52 clipboard write needs the user's permission"
adb shell "run-as $PKG sh -c 'cat > files/home/osc52.sh'" < "$HERE/ci-osc52.sh"
clip_before="$(ui_field clipboard)"
type_line 'sh%sosc52.sh'
expect_screen '^osc52 sent$' "the program sent OSC 52"
# hide_ime can't be used here: it waits for the full row count, which the snackbar
# now (rightly) takes away until it times out. Ask the IME service instead.
if ime_shown; then adb shell input keyevent KEYCODE_BACK; fi
for i in $(seq 1 20); do
  ime_shown || break
  sleep 0.5
done
ime_shown && fail "could not hide the soft keyboard"
rows_before_ask="$ROWS_FULL"
snack="$(wait_node 'wants to copy 8 characters to the clipboard')"
log "ok: permission snackbar shown"
# The snackbar takes its own space: the terminal shrinks and the prompt line
# (the cursor row) stays above it.
for i in $(seq 1 20); do
  rows_ask="$(ui_field rows)"
  [ "$rows_ask" -lt "$rows_before_ask" ] && break
  sleep 0.5
done
[ "$rows_ask" -lt "$rows_before_ask" ] || fail "terminal did not shrink for the snackbar ($rows_before_ask -> $rows_ask rows)"
snack_top="$(printf '%s' "$snack" | grep -oE 'bounds="\[[0-9]+,[0-9]+\]' | grep -oE '[0-9]+\]$' | tr -d ']')"
read -r _ cursor_bottom <<< "$(cell_xy "$(ui_field cursor | cut -d, -f1)" 0)"
cursor_bottom=$((cursor_bottom + $(ui_field cell | cut -d, -f2 | cut -d. -f1) / 2))
[ "$cursor_bottom" -le "$snack_top" ] || fail "the snackbar (top $snack_top) covers the cursor row (bottom $cursor_bottom)"
log "ok: $rows_before_ask -> $rows_ask rows; cursor row ends at y=$cursor_bottom, snackbar text starts at y=$snack_top"
expect_ui clipboard "^$clip_before\$" "the clipboard is untouched until allowed"
shot 14-osc52-ask
tap_text Allow
expect_ui clipboard '^OSC52-OK$' "Allow copied the program's text"
expect_ui rows "^$ROWS_FULL\$" "the terminal is full height again"

log "16: URLs are detected; tapping a link offers Open link / Copy link"
run_line 'clear'
type_line 'echo%svisit%shttps://ferrux.dev/tap%snow'
expect_screen '^visit https://ferrux.dev/tap now$' "URL line"
hide_ime
expect_ui links '=https://ferrux\.dev/tap' "the URL is in the snapshot's links"
adb shell input tap $(word_xy '^visit https' 'https://ferrux.dev/tap')
expect_ui linkMenu '^Open link\|Copy link$' "tapping the URL opened the link menu"
expect_ui linkMenuUri '^https://ferrux\.dev/tap$' "for that URL"
sleep 1
shot 15-link-tap
tap_text 'Copy link'
expect_ui clipboard '^https://ferrux\.dev/tap$' "Copy link copied the URL"
expect_ui linkMenu '^$' "the menu closed"
type_line 'sh%slinks.sh'
expect_screen '^links ok$' "hyperlink script ran"
hide_ime
adb shell input tap $(word_xy '^Ferrux docs here$' Ferrux)
expect_ui linkMenuUri '^https://ferrux\.dev/docs$' "an OSC 8 link offers its target, not its text"
adb shell input tap $(cell_xy "$(($(ui_field rows) - 2))" 10)
expect_ui linkMenu '^$' "a tap elsewhere closed the menu"

log "17: Open link hands the URL to another app (ACTION_VIEW)"
check_crash
run_line 'clear'
type_line 'echo%sopen%shttps://ferrux.dev/open%snow'
expect_screen '^open https://ferrux.dev/open now$' "URL line"
hide_ime
adb shell input tap $(word_xy '^open https' 'https://ferrux.dev/open')
expect_ui linkMenuUri '^https://ferrux\.dev/open$' "the link menu is for that URL"
tap_text 'Open link'
# ActivityTaskManager logs every activity start; URIs are shortened to scheme://host/...
started=""
for i in $(seq 1 20); do
  started="$(adb logcat -d -v brief -s ActivityTaskManager:I | grep -E 'START u0 \{act=android\.intent\.action\.VIEW dat=https://ferrux\.dev' | tail -n1 || true)"
  [ -n "$started" ] && break
  sleep 0.5
done
[ -n "$started" ] || fail "Open link did not start an ACTION_VIEW activity for https://ferrux.dev"
log "ok: Open link fired ACTION_VIEW: $started"
expect_ui linkMenu '^$' "the menu closed"
sleep 3 # let the browser (or the app chooser) draw
top="$(adb shell dumpsys activity activities | grep -m1 -E 'topResumedActivity|mResumedActivity' || true)"
log "top activity after Open link: $top"
shot 16-link-open
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_screen '^open https://ferrux.dev/open now$' "back in Ferrux, same session"

log "18: switching apps keeps the session, the view, its zoom and the keyboard"
hide_ime
view0="$(header_field view)"
size0="$(header_field textSizeSp)"
cols0="$(header_field cols)"
current0="$(header_field current)"
[ "${view0:-0}" != 0 ] || fail "no terminal view reported"
zoom EQUALS
zoom EQUALS
expect_field textSizeSp "v > $size0 * 1.15" "Ctrl+Alt+= twice zoomed in"
expect_field cols "v < $cols0" "zoom resized the grid"
size1="$(header_field textSizeSp)"
ROWS_FULL="$(full_rows)" # keyboard hidden, at this zoom
[ "${ROWS_FULL:-0}" -ge 25 ] || fail "zoomed grid with the keyboard hidden has only '${ROWS_FULL}' rows"
log "zoomed grid: $ROWS_FULL rows x $(header_field cols) cols"
tap_node 'content-desc="Terminal"'
expect_ime_shown "keyboard up before leaving"
adb shell input keyevent KEYCODE_HOME
for i in $(seq 1 20); do
  adb shell dumpsys window | grep -E 'mCurrentFocus=' | grep "$PKG" > /dev/null || break
  sleep 0.5
done
adb shell dumpsys window | grep -E 'mCurrentFocus=' | grep "$PKG" > /dev/null && fail "HOME did not leave the app"
log "ok: app in the background"
sleep 2
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_screen "^sessions=2 current=$current0 " "same sessions, same current session"
expect_field view "v == $view0" "same TerminalView instance"
expect_field textSizeSp "v == $size1" "zoom kept"
expect_ime_shown "keyboard back after returning"
sleep 1
shot 17-resumed

log "18a: the view, the current session and the scrollback survive HOME, relaunch and rotation"
# background_and_return: wait for onStop before starting the same activity again.
background_and_return() {
  adb shell input keyevent KEYCODE_HOME
  wait_activity_stopped "HOME stopped the Activity"
  adb shell am start -W -n "$ACTIVITY" > /dev/null
  expect_focus yes "relaunch brought the app to the foreground"
}

# rotate_to <0|1>: portrait / landscape, with auto-rotate off so the choice sticks.
rotate_to() {
  adb shell settings put system accelerometer_rotation 0
  adb shell settings put system user_rotation "$1"
}

# keepview_check <what>: same view/session/zoom and the full numbered seed in order.
# Page through the native viewport. If the oldest page is clamped and overlaps
# the previous one, read only the newly exposed rows. Step 12 tests touch scrolling.
keepview_check() {
  local dump rows offset=0 next moved page seen expected
  local header=' rows=([1-9][0-9]*) cols=[0-9]+ offset=([0-9]+) '
  expect_screen "^sessions=2 current=$current0 " "$1: same sessions, same current session"
  expect_field view "v == $view0" "$1: same TerminalView instance"
  expect_field textSizeSp "v == $size1" "$1: same zoom"
  expect_screen '^KEEPVIEW-DONE$' "$1: the last seeded line is on the live screen"
  dump="$(dump_screen)" || fail "$1: could not read the live viewport"
  [[ "${dump%%$'\n'*}" =~ $header && "${BASH_REMATCH[2]}" == 0 ]] || fail "$1: expected a live viewport"
  rows="${BASH_REMATCH[1]}"
  seen="$(sed -n '/^KEEPVIEW-/p' <<< "$dump")"
  expected="$(sh "$HERE/ci-keepview.sh")"
  # DONE is in the live viewport, so at most 300 rows back can contain the first seed line.
  while (( offset < 300 )) && [[ "${seen%%$'\n'*}" != KEEPVIEW-1 ]]; do
    dump="$(dump_screen "$rows")" || fail "$1: could not read scrollback"
    [[ "${dump%%$'\n'*}" =~ $header && "${BASH_REMATCH[1]}" == "$rows" ]] || fail "$1: grid changed during the scrollback check"
    next="${BASH_REMATCH[2]}"
    moved=$((next - offset))
    (( moved >= 0 && moved <= rows )) || fail "$1: unexpected viewport movement ($offset -> $next)"
    (( moved > 0 )) || break
    page="$(sed '1,/^---$/d' <<< "$dump" | sed -n "1,${moved}{ /^KEEPVIEW-/p; }")"
    if [ -n "$page" ]; then seen="$page"$'\n'"$seen"; fi
    offset="$next"
  done
  if [ "$seen" != "$expected" ]; then
    diff -u --label expected-seed --label observed-seed <(printf '%s\n' "$expected") <(printf '%s\n' "$seen") || true
    fail "$1: seeded scrollback changed (read up to $offset rows back)"
  fi
  log "ok: $1: KEEPVIEW-1 through KEEPVIEW-300 and DONE intact ($offset rows back)"
  dump="$(dump_screen "$((-offset))")" || fail "$1: could not return to the live viewport"
  [[ "${dump%%$'\n'*}" =~ $header && "${BASH_REMATCH[2]}" == 0 ]] || fail "$1: did not return to the live viewport"
  grep -Fx 'KEEPVIEW-DONE' <<< "$dump" > /dev/null || fail "$1: live marker missing after scrolling"
}

hide_ime
adb shell "run-as $PKG sh -c 'cat > files/home/keepview.sh'" < "$HERE/ci-keepview.sh"
run_line 'clear'
type_line 'sh%skeepview.sh'
expect_screen '^KEEPVIEW-DONE$' "300 numbered lines printed"
hide_ime
cols_p="$(header_field cols)"
rows_p="$(header_field rows)"
acc0="$(adb shell settings get system accelerometer_rotation | tr -d '\r')"
keepview_check "seeded"

background_and_return
keepview_check "after HOME and relaunch"

rotate_to 1
expect_field cols "v > $cols_p" "landscape widened the grid"
expect_field rows "v < $rows_p" "landscape shortened the grid"
keepview_check "in landscape"

rotate_to 0
expect_field cols "v == $cols_p" "portrait restored the grid width"
expect_field rows "v == $rows_p" "portrait restored the grid height"
keepview_check "after portrait-landscape-portrait"

# Leave auto-rotate as it was found (portrait is already selected).
case "$acc0" in 0 | 1) adb shell settings put system accelerometer_rotation "$acc0" ;; esac

log "19: the zoom is saved across a process restart"
hide_ime
sleep 1 # DataStore writes asynchronously; give it a moment before the kill
adb shell am force-stop "$PKG"
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_screen '^sessions=1 ' "fresh process, one new session"
expect_screen '^~ \$' "shell prompt visible"
expect_field view "v != $view0" "a new TerminalView"
expect_field textSizeSp "v == $size1" "saved zoom applied"
expect_field rows "v == $ROWS_FULL" "grid sized for the saved zoom"
shot 18-restarted
zoom MINUS
zoom MINUS
expect_field textSizeSp "v > $size0 - 0.02 && v < $size0 + 0.02" "Ctrl+Alt+- twice zoomed back out"
expect_field cols "v == $cols0" "grid back to its original width"
ROWS_FULL="$(full_rows)"
[ "${ROWS_FULL:-0}" -ge 30 ] || fail "grid with the keyboard hidden has only '${ROWS_FULL}' rows"

log "20: a failed shell stays open with a notice; Enter restarts it in the same directory"
type_line 'cd%s/system'
expect_screen '^/system \$' "cd /system"
type_line 'echo%sBEFORE-EXIT'
expect_screen '^BEFORE-EXIT$' "marker line"
failed="$(header_field current)"
type_line 'exit%s3'
expect_screen '^Process completed$' "exit notice in the grid"
expect_screen '^Exit code 3$' "the exit reason"
expect_screen '^Press Enter to restart$' "the restart instruction is a whole line"
expect_screen '^Swipe to close$' "the close instruction is a whole line"
expect_screen "^sessions=1 current=$failed .* exits=3 " "the failed session stays open, marked exited"
expect_screen '^BEFORE-EXIT$' "its output is still readable"
hide_ime
for notice_line in 'Process completed' 'Exit code 3' 'Press Enter to restart' 'Swipe to close'; do
  notice_row="$(grid_row "^$notice_line")"
  [ -n "$notice_row" ] || fail "no '$notice_line' row in the exit notice"
  expect_row_contrast "$notice_row" "exit notice '$notice_line'"
done
shot 19-exited
tap_node 'content-desc="Sessions"'
wait_node 'Exited with code 3' > /dev/null
log "ok: drawer marks the session as exited"
shot 20-drawer-exited
adb shell input keyevent KEYCODE_BACK # close the drawer
sleep 1
adb shell input keyevent KEYCODE_ENTER
expect_field current "v != $failed" "Enter started a new shell"
expect_screen '^sessions=1 .* exits=- ' "restarted in place, running"
expect_screen '^/system \$' "restarted in /system"
dump_screen | grep 'Process completed' > /dev/null && fail "the restarted session still shows the notice"
shot 21-exit-restarted

log "21: a swipe closes an exited session; a clean exit closes by default"
tap_node 'content-desc="Sessions"'
tap_node 'text="New session"'
expect_screen '^sessions=2 ' "second session"
expect_screen '^~ \$' "second session prompt"
type_line 'exit%s1'
expect_screen '^Exit code 1$' "exit notice"
hide_ime
swipe_node 'content-desc="Terminal"' 80 15
expect_screen '^sessions=1 .* exits=- ' "the swipe closed the exited session"
tap_node 'content-desc="Sessions"'
tap_node 'text="New session"'
expect_screen '^sessions=2 ' "another session"
expect_screen '^~ \$' "its prompt"
type_line 'exit'
expect_screen '^sessions=1 .* exits=- ' "exit 0 closed the session"
hide_ime

log "22: the notification: session count, tap to open, Exit closes everything"
tap_node 'content-desc="Sessions"'
tap_node 'text="New session"'
expect_screen '^sessions=2 ' "two sessions"
expect_screen '^~ \$' "its prompt"
hide_ime
current2="$(header_field current)"
adb shell input keyevent KEYCODE_HOME
expect_focus no "app in the background"
shade_node 'text="2 sessions"' > /dev/null
log "ok: notification says 2 sessions"
shade_node 'text="Exit"' > /dev/null
log "ok: notification has an Exit action"
sleep 1
shot 22-notification
tap_bounds "$(shade_node 'text="2 sessions"')"
expect_focus yes "tapping the notification opened the app"
expect_screen "^sessions=2 current=$current2 " "same sessions, same current session"
exit_records="$(activity_dump | app_activity_records)" || fail "could not read active Activity before Exit"
[ -n "$exit_records" ] || fail "no Activity detected before Exit"
tap_bounds "$(shade_node 'text="Exit"')"
for i in $(seq 1 20); do
  service_running || break
  sleep 0.5
done
service_running && fail "the service still runs after Exit"
log "ok: Exit stopped the service"
adb shell cmd statusbar collapse
expect_focus no "Exit closed the app"
wait_exit_activity_gone
adb shell dumpsys notification --noredact | grep -E "NotificationRecord.*pkg=$PKG" > /dev/null && fail "the notification is still posted after Exit"
log "ok: notification removed"
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_screen '^sessions=1 ' "a fresh start after Exit"
expect_field current "v != $current2" "the old sessions are gone"

log "23: the notification's wake lock toggle"
expect_screen '^~ \$' "prompt"
wake_lock_held && fail "a wake lock is held by default"
adb shell input keyevent KEYCODE_HOME
expect_focus no "app in the background"
tap_bounds "$(shade_node 'text="Acquire wakelock"')"
wait_for "Acquire wakelock took the partial wake lock" wake_lock_held
shade_node 'text="1 session · wake lock held"' > /dev/null
shade_node 'text="Release wakelock"' > /dev/null
log "ok: notification shows the held wake lock"
sleep 1
shot 23-wakelock
tap_bounds "$(shade_node 'text="Release wakelock"')"
wait_for "Release wakelock let it go" not wake_lock_held
shade_node 'text="Acquire wakelock"' > /dev/null
adb shell cmd statusbar collapse
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_focus yes "back in the app"

log "24: keep screen on (off by default)"
screen_kept_on && fail "the screen is kept on by default"
log "ok: KEEP_SCREEN_ON not set by default"
adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.KEEP_SCREEN_ON --ez on true > /dev/null
wait_for "keep screen on sets the window flag" screen_kept_on
adb shell am broadcast -n "$RECEIVER" -a dev.ferrux.debug.KEEP_SCREEN_ON --ez on false > /dev/null
wait_for "turning it off clears the flag" not screen_kept_on

log "25: screen reader: rows are text nodes, new output is announced politely"
# `uiautomator events` is an accessibility client, like TalkBack: while it runs,
# the terminal tracks its screen and announces new output, and we capture the
# events. Only one UiAutomation client can run at a time, so the node tree is
# dumped after it stops; the output node keeps its last announcement.
adb shell uiautomator events > "$OUT/a11y-events.txt" 2>&1 &
events_pid=$!
sleep 2
run_line 'true' # a first change sets the baseline that new output is measured from
sleep 1
type_line 'echo%sspeak%sthis%snow'
expect_screen '^speak this now$' "output in the grid"
sleep 2 # announcements wait for the screen to be quiet for a moment
kill "$events_pid" 2> /dev/null || true
wait "$events_pid" 2> /dev/null || true
grep 'CONTENT_CHANGE_TYPE_TEXT' "$OUT/a11y-events.txt" | grep 'speak this now' > /dev/null ||
  { echo "$(grep -c . "$OUT/a11y-events.txt" || true) event lines captured"; fail "no text-change event carried the new output"; }
log "ok: a text-change event announced the new output"
hide_ime
row="$(wait_node 'text="speak this now"')"
printf '%s' "$row" | grep 'class="android.widget.TextView"' > /dev/null || fail "the output row is not a text node: $row"
log "ok: the output row is its own text node"
out="$(wait_node 'resource-id="terminal-output"')"
printf '%s' "$out" | grep 'speak this now' > /dev/null || fail "the live output node lacks the new output: $out"
printf '%s' "$out" | grep -F 'echo speak' > /dev/null && fail "the typed command was announced again: $out"
log "ok: the live output node holds the new output, not the typed command"
shot 25-screen-reader

log "26: hardware-keyboard session shortcuts: Ctrl+Alt+C, Ctrl+Alt+up/down, Ctrl+Alt+1...9"
hide_ime
expect_screen '^sessions=1 ' "one session to start with"
s1="$(header_field current)"
ctrl_alt C
expect_screen '^sessions=2 ' "Ctrl+Alt+C opened a session"
expect_field current "v != $s1" "the new session is shown"
s2="$(header_field current)"
expect_screen '^~ \$' "its prompt"
hide_ime
shot 26-tabs
tap_node 'content-desc="Terminal 1,'
expect_field current "v == $s1" "tap the first tab"
tap_node 'content-desc="Terminal 2,'
expect_field current "v == $s2" "tap the second tab"
expect_screen "rows=$ROWS_FULL " "the tab strip did not resize the grid"
ctrl_alt C
expect_screen '^sessions=3 ' "Ctrl+Alt+C opened another"
expect_field current "v != $s2" "and showed it"
s3="$(header_field current)"
ctrl_alt DPAD_UP
expect_field current "v == $s2" "Ctrl+Alt+Up: previous session"
ctrl_alt DPAD_DOWN
expect_field current "v == $s3" "Ctrl+Alt+Down: next session"
ctrl_alt DPAD_DOWN
expect_field current "v == $s1" "Ctrl+Alt+Down on the last session wraps to the first"
ctrl_alt 2
expect_field current "v == $s2" "Ctrl+Alt+2: the second session"
expect_screen '^sessions=3 ' "no keys leaked into a new session"
tap_node 'content-desc="Sessions"'
wait_node 'text="Session 3"' > /dev/null
sleep 1
# keycombination can leave the soft keyboard up. Hide it before the shot, and
# do not use Back to close the drawer: Back is consumed by the IME, so the
# drawer stays open and the Sessions key is not in the tree.
hide_ime
shot 26-session-shortcuts
if [ -n "$(node 'content-desc="Close navigation menu"')" ]; then
  tap_node 'content-desc="Close navigation menu"'
fi

log "27: rename and reorder sessions from the drawer"
hide_ime
tap_node 'content-desc="Sessions"'
tap_node 'text="New session"'
for i in $(seq 1 20); do
  before="$(titles)"
  case "$before" in *'|'*) break ;; esac
  sleep 0.5
done
case "$before" in *'|'*) ;; *) fail "expected at least two sessions, got '$before'" ;; esac
last="${before##*|}"          # the new session, at the end
rest="${before%|"$last"}"     # the ones before it
prev="${rest##*|}"            # the one just before it
log "sessions before: $before"
tap_node 'content-desc="Sessions"'
tap_node "content-desc=\"Options for $last\""
tap_text 'Rename'
wait_node 'class="android.widget.EditText"' > /dev/null
sleep 1
shot 27a-rename-dialog
# The field starts with the old name selected, so typing replaces it.
for attempt in 1 2; do
  adb shell input text build
  sleep 1
  node 'class="android.widget.EditText"' | grep 'text="build"' > /dev/null && break
  echo "::warning::rename field shows '$(node 'class="android.widget.EditText"' | grep -oE ' text="[^"]*"')'; retyping"
  adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_A
  adb shell input keyevent KEYCODE_DEL
done
expect_node 'class="android.widget.EditText"' 'text="build"'
view_before_rename_recreation="$(header_field view)"
adb shell settings put system font_scale 1.05
expect_field view "v != 0 && v != $view_before_rename_recreation" "the Activity was recreated"
expect_node 'class="android.widget.EditText"' 'text="build"' 'focused="true"'
shot 27b-rename-recreated
tap_text 'Rename'
expect_titles "$rest|build" "the session is renamed in place"
adb shell settings put system font_scale 1.0
wait_node 'content-desc="Options for build"' > /dev/null
tap_node 'content-desc="Options for build"'
tap_text 'Move up'
expected="${rest%"$prev"}build|$prev"
expect_titles "$expected" "Move up put it one place higher"
sleep 1
shot 27-rename-reorder
# The rename field can leave the soft keyboard up. Back would dismiss the
# IME and leave the drawer open, so tap the scrim instead.
hide_ime
if [ -n "$(node 'content-desc="Close navigation menu"')" ]; then
  tap_node 'content-desc="Close navigation menu"'
fi

# Back to the home directory, so run_line sees the usual "~ $" prompt.
type_line 'cd'
expect_screen '^~ \$' "back in ~"
hide_ime

log "28: Settings screen"
open_settings
expect_ui settings '^theme:ferrux-night,' "default theme"
sleep 1
shot 25-settings
# The themed regression matrix below covers clipboard modality and focus restoration.
# The list ends above the three navigation buttons (nothing scrolls under their icons) and
# its last item still scrolls fully into view.
for i in $(seq 1 8); do adb shell input swipe 540 1700 540 600 250; done
sleep 1
shot 25b-settings-end
expect_settings_nav_bar "Ferrux Night, default device mode"
close_settings
open_settings

log "29: each colour theme recolours the terminal"
for theme in "gruvbox-dark:Gruvbox Dark:#282828" "nord:Nord:#2E3440" "dracula:Dracula:#282A36" \
  "solarized-dark:Solarized Dark:#002B36" "solarized-light:Solarized Light:#FDF6E3" \
  "ferrux-night:Ferrux Night:#0E1116"; do
  IFS=: read -r id name bg <<< "$theme"
  tap_node "content-desc=\"$name theme\""
  expect_ui settings "^theme:$id," "picked $name"
  expect_ui defaultBg "^$bg\$" "the terminal's background is $name's"
  sleep 1
  expect_status_bar "Settings, theme $id"
  shot "26-settings-$id"
done

log "30: a light theme in the terminal"
tap_node 'content-desc="Solarized Light theme"'
expect_ui defaultBg '^#FDF6E3$' "Solarized Light applied"
close_settings
run_line 'clear'
type_line 'sh%scolors.sh'
expect_screen '^truecolor ok$' "colour test ran"
hide_keyboard
shot 27-terminal-solarized-light

log "31: cursor style and blink"
open_settings
tap_node 'content-desc="Nord theme"'
settings_tap 'text="Underline"'
expect_ui settings ',cursor:UNDERLINE,' "Underline saved"
close_settings
expect_ui cursorDrawn '^underline$' "the grid draws an underline cursor"
shot 28-cursor-underline
open_settings
settings_tap 'text="Bar"'
expect_ui settings ',cursor:BAR,' "Bar saved"
close_settings
expect_ui cursorDrawn '^bar$' "the grid draws a bar cursor"
expect_ui cursorBlink '^0$' "not blinking yet"
shot 29-cursor-bar
open_settings
settings_tap 'Blinking cursor'
expect_ui settings ',blink:true,' "blink saved"
close_settings
expect_ui cursorBlink '^1$' "the cursor blinks"

log "32: font size"
cols_before="$(ui_field cols)"
open_settings
for i in 1 2 3; do settings_tap 'content-desc="Larger text"'; done
expect_ui settings ',fontSize:16.0,' "font size 13 -> 16 sp"
sleep 1
shot 30-settings-font-size
close_settings
expect_ui textSizeSp '^16\.0$' "the terminal uses 16 sp"
cols_big="$(ui_field cols)"
[ "$cols_big" -lt "$cols_before" ] || fail "columns did not shrink with a larger font ($cols_before -> $cols_big)"
log "ok: $cols_before -> $cols_big columns"
shot 31-terminal-16sp
open_settings
for i in 1 2 3; do settings_tap 'content-desc="Smaller text"'; done
expect_ui settings ',fontSize:13.0,' "back to 13 sp"
close_settings
expect_ui cols "^$cols_before\$" "columns restored"

log "33: extra-keys presets"
open_settings
settings_tap 'text="One row"'
expect_ui settings ',extraKeys:ONE_ROW,' "One row saved"
close_settings
wait_node 'resource-id="key-ESC"' > /dev/null
[ -z "$(node 'resource-id="key-PGUP"')" ] || fail "PGUP is still shown with one row"
log "ok: one row of extra keys"
shot 32-extra-keys-one-row
open_settings
settings_tap 'text="Hidden"'
expect_ui settings ',extraKeys:HIDDEN,' "Hidden saved"
close_settings
sleep 1
[ -z "$(node 'resource-id="key-ESC"')" ] || fail "extra keys still shown"
log "ok: no extra keys"
open_settings # by edge swipe
settings_tap 'text="Two rows"'
expect_ui settings ',extraKeys:TWO_ROWS,' "Two rows saved"
close_settings
wait_node 'resource-id="key-PGUP"' > /dev/null
expect_screen "rows=$ROWS_FULL " "full grid again, no keyboard"
expect_touch_target 'resource-id="key-PGUP"' "an extra key in the top row"
expect_touch_target 'resource-id="key-CTRL"' "an extra key in the bottom row"

log "33b: toggling session tabs gives the space back to the terminal"
open_settings
settings_tap 'Session tabs'
close_settings
[ -z "$(node 'content-desc="Terminal 1,')" ] || fail "tabs are still present when disabled"
expect_field rows "v > $ROWS_FULL" "hiding the tabs expands the terminal"
shot 33-no-session-tabs
open_settings
settings_tap 'Session tabs'
close_settings
wait_node 'content-desc="Terminal 1,' > /dev/null
expect_field rows "v == $ROWS_FULL" "enabling the tabs restores the grid"

log "34: keep screen on"
screen_kept_on && fail "FLAG_KEEP_SCREEN_ON set before enabling it"
open_settings
settings_tap 'Keep screen on'
expect_ui settings ',keepScreenOn:true,' "keep screen on saved"
close_settings
wait_for "the Settings switch sets FLAG_KEEP_SCREEN_ON" screen_kept_on
open_settings
settings_tap 'Keep screen on'
expect_ui settings ',keepScreenOn:false,' "keep screen on off"
close_settings
wait_for "turning it off clears the flag" not screen_kept_on
open_settings
settings_tap 'Close sessions that exit cleanly'
expect_ui settings ',closeOnCleanExit:false,' "close-on-clean-exit off"
settings_tap 'Close sessions that exit cleanly'
expect_ui settings ',closeOnCleanExit:true,' "and on again"
close_settings

log "35: OSC 52 policy: Deny and Allow"
open_settings
settings_tap 'text="Deny"'
expect_ui settings ',clipboard:OFF$' "Deny saved"
close_settings
clip_before="$(ui_field clipboard)"
[ "$clip_before" != OSC52-OK ] || fail "clipboard already holds the OSC 52 text"
type_line 'sh%sosc52.sh'
expect_screen '^osc52 sent$' "the program sent OSC 52"
hide_keyboard
sleep 2
[ -z "$(node 'wants to copy')" ] || fail "asked although the policy is Deny"
expect_ui clipboard "^$clip_before\$" "Deny left the clipboard alone"
open_settings
settings_tap 'text="Allow"'
expect_ui settings ',clipboard:ALLOW$' "Allow saved"
close_settings
run_line 'clear'
type_line 'sh%sosc52.sh'
expect_screen '^osc52 sent$' "the program sent OSC 52"
hide_keyboard
expect_ui clipboard '^OSC52-OK$' "Allow copied without asking"
[ -z "$(node 'wants to copy')" ] || fail "asked although the policy is Allow"

log "36: bell modes"
adb shell "run-as $PKG sh -c 'cat > files/home/bell.sh'" < "$HERE/ci-bell.sh"
open_settings
settings_tap 'text="Beep"'
expect_ui settings ',bell:BEEP,' "Beep saved"
close_settings
type_line 'sh%sbell.sh'
expect_screen '^bell rung$' "a program rang the bell (Beep)"
hide_keyboard
check_crash
open_settings
settings_tap 'text="Silent"'
expect_ui settings ',bell:SILENT,' "Silent saved"
sleep 1
shot 33-settings-behaviour
close_settings

log "37: settings survive a restart and apply to new sessions"
adb shell am force-stop "$PKG"
adb shell am start -W -n "$ACTIVITY" > /dev/null
expect_screen '^sessions=1 ' "fresh session after the restart"
expect_screen '^~ \$' "shell prompt"
expect_ui settings '^theme:nord,fontSize:13.0,cursor:BAR,blink:true,extraKeys:TWO_ROWS,bell:SILENT,closeOnCleanExit:true,keepScreenOn:false,clipboard:ALLOW$' "all settings kept"
expect_ui defaultBg '^#2E3440$' "the new session uses Nord"
expect_ui cursorDrawn '^bar$' "and the bar cursor"
shot 34-restart-nord

# Review matrix: reset to a known starting state on each pass.
run_ui_audit "${3:-api-apks}"

check_crash
log "all checks passed"
