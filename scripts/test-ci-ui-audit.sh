#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Checks audit_step (scripts/ci-ui-audit.sh) against a stub `adb` that drops the transport at a
# chosen moment, with the interrupted action either delivered or not. No device is needed.
#
# The stub device has one piece of state: whether the shell has exited (`exit 3` delivered).
# A scenario needs a live prompt, runs `exit 3`, and then needs the exit notice. After a drop the
# wrapper must bring the app back to a live prompt (force-stop + start clears the exit) before
# it runs the scenario again, and must not retry a failed assertion.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

# The stub adb. Behaviour is controlled by files in $STUB:
#   drop_on=<action>     the first time <action> is sent, the transport drops (exit 255);
#   deliver=yes|no       whether that interrupted action reached the device;
#   offline_once         get-state reports "offline" once after a drop, then "device".
printf '%s\n' '#!/usr/bin/env bash' \
  'S="$STUB"' \
  'echo "$*" >> "$S/calls"' \
  '[ "${1:-}" = get-state ] && { if [ -e "$S/offline" ]; then rm -f "$S/offline"; echo offline; else echo device; fi; exit 0; }' \
  '[ "${1:-}" = shell ] || exit 0' \
  'shift' \
  'case "$*" in' \
  '  "am force-stop"*) rm -f "$S/exited" "$S/exited_sessions"; exit 0 ;;' \
  '  "input keycombination"*) if [ "$(cat "$S/focus")" != true ]; then exit 0; fi; if [ -s "$S/lose" ] && [ "$(cat "$S/lose")" -gt 0 ]; then echo $(( $(cat "$S/lose") - 1 )) > "$S/lose"; else echo $(( $(cat "$S/sessions") + 1 )) > "$S/sessions"; fi; exit 0 ;;' \
  '  "exited-add") echo s >> "$S/exited_sessions"; exit 0 ;;' \
  '  "exited-count") if [ -e "$S/exited_sessions" ]; then wc -l < "$S/exited_sessions" | tr -d " "; else echo 0; fi; exit 0 ;;' \
  '  "am start"*|"wm size reset"|"settings put"*) exit 0 ;;' \
  '  "prompt-check") [ -e "$S/exited" ] && exit 1; exit 0 ;;' \
  '  "notice-check") [ -e "$S/exited" ] && exit 0; exit 1 ;;' \
  '  "uiautomator dump"*) if [ -e "$S/drop_dump" ] && [ "$(cat "$S/dropcount" 2>/dev/null || echo 0)" -lt "$(cat "$S/drop_max")" ]; then echo $(( $(cat "$S/dropcount" 2>/dev/null || echo 0) + 1 )) > "$S/dropcount"; : > "$S/offline"; exit 255; fi; exit 0 ;;' \
  '  "run-action "*) a="${2:-}"' \
  '     if [ "$(cat "$S/drop_on" 2>/dev/null)" = "$a" ] && [ "$(cat "$S/dropcount" 2>/dev/null || echo 0)" -lt "$(cat "$S/drop_max")" ]; then' \
  '       echo $(( $(cat "$S/dropcount" 2>/dev/null || echo 0) + 1 )) > "$S/dropcount"; : > "$S/offline"' \
  '       [ "$(cat "$S/deliver")" = yes ] && : > "$S/exited"' \
  '       exit 255' \
  '     fi' \
  '     : > "$S/exited"; exit 0 ;;' \
  'esac' \
  'exit 0' > "$WORK/bin/adb"
chmod +x "$WORK/bin/adb"

failures=0
check() {
  if [ "$2" = "$3" ]; then echo "ok: $1"; else echo "FAIL: $1 (got '$2', want '$3')"; failures=$((failures + 1)); fi
}

# run_case <name> <function> <expected rc> <expected scenario runs> [drop_on deliver drop_dump max_drops fail_notify]
# The function `separately` runs the fixture and the notification as two audit steps, as
# run_ui_audit used to.
run_case() {
  local name="$1" fn="$2" want_rc="$3" want_runs="$4"
  export STUB="$WORK/stub-$name"
  rm -rf "$STUB"
  mkdir -p "$STUB"
  [ -n "${5:-}" ] && printf '%s' "$5" > "$STUB/drop_on"
  printf '%s' "${6:-no}" > "$STUB/deliver"
  printf '%s' "${8:-1}" > "$STUB/drop_max"
  [ "${7:-}" = dump ] && : > "$STUB/drop_dump"
  [ -n "${9:-}" ] && : > "$STUB/fail_notify"
  echo 3 > "$STUB/sessions"
  echo true > "$STUB/focus"
  [ -n "${11:-}" ] && echo false > "$STUB/focus"
  [ -n "${10:-}" ] && printf '%s' "${10}" > "$STUB/lose"
  : > "$STUB/runs"
  local rc
  rc="$(
    (
      export PATH="$WORK/bin:$PATH" OUT="$STUB" PKG=pkg ACTIVITY=pkg/.Main
      ensure_device() { return 0; }
      log() { echo "== $*" >> "$STUB/log"; }
      fail() { echo "FAIL: $*" >> "$STUB/log"; exit 1; }
      expect_screen() { command adb shell prompt-check; }
      hide_keyboard() { echo hide >> "$STUB/hides"; [ ! -e "$STUB/focus" ] || echo true > "$STUB/focus"; }
      # shellcheck source=scripts/ci-ui-audit.sh
      . "$HERE/ci-ui-audit.sh"
      # The scenarios.
      scenario_exit() {
        echo run >> "$STUB/runs"
        wait_grid_at_prompt || exit 1
        adb shell run-action exit3
        adb shell notice-check
      }
      scenario_stale() {
        echo run >> "$STUB/runs"
        adb shell uiautomator dump /sdcard/ui.xml || true   # swallowed, like ui_dump does
        wait_grid_at_prompt || exit 1
      }
      scenario_assertion() {
        echo run >> "$STUB/runs"
        adb shell run-action exit3
        exit 1
      }
      # The fixture and the capture that depends on it, as the real audit has them: the fixture
      # leaves two exited sessions (the real one force-stops nothing, so a retry that skips it
      # finds none), the capture needs both. Stubs replace the two real scenarios; the unit
      # audit_exit_notification and the wrapper are the real ones.
      audit_narrow_exits() {
        echo fixture >> "$STUB/runs"
        wait_grid_at_prompt || exit 1
        adb shell exited-add
        adb shell exited-add
      }
      audit_long_notification() {
        echo notify >> "$STUB/runs"
        [ "$(adb shell exited-count)" = 2 ] || { echo "the notification needs both exited sessions" >> "$STUB/log"; exit 1; }
        [ ! -e "$STUB/fail_notify" ] || exit 1
        adb shell run-action notify
      }
      # The session shortcut: the stub device holds a session count; keys can be lost.
      sleep() { :; }
      ui_field() { cat "$STUB/focus"; }
      expect_ui() { [ "$(cat "$STUB/focus")" = true ]; }
      window_size() { echo "640 320"; }
      ctrl_alt() { adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_ALT_LEFT "KEYCODE_$1"; }
      dump_screen() { echo "sessions=$(cat "$STUB/sessions") current=1 rows=8"; echo '~ $'; }
      scenario_shortcut() { echo run >> "$STUB/runs"; new_session_by_shortcut 4; }
      if [ "$fn" = separately ]; then
        audit_step audit_narrow_exits dark
        audit_step audit_long_notification dark yes
      else
        audit_step "$fn" dark yes
      fi
    ) > /dev/null 2>&1
    echo $?
  )"
  check "$name: exit status" "$rc" "$want_rc"
  check "$name: scenario runs" "$(wc -l < "$STUB/runs" | tr -d ' ')" "$want_runs"
}

# The interrupted `exit 3` reached the device: the retry must not see the exited session.
run_case delivered scenario_exit 0 2 exit3 yes
# It did not reach the device: the retry starts from the same known state.
run_case undelivered scenario_exit 0 2 exit3 no
# No drop: one run.
run_case clean scenario_exit 0 1
# A drop swallowed inside the scenario (a failed `uiautomator dump` whose old XML came back): the
# scenario's result is discarded and it runs again from the recovered state.
run_case stale scenario_stale 0 2 "" no dump
# A genuine assertion failure is never retried.
run_case assertion scenario_assertion 1 1
# A drop that happens again in the retry fails the job.
run_case repeated scenario_exit 1 2 exit3 yes "" 2

# The dependent notification scenario (UI-37). Grouped as run_ui_audit has it, a transport drop
# during the capture restarts the fixture too, so both exited sessions exist again: one clean run
# is fixture + capture; a drop adds a second fixture + capture.
run_case unit_clean audit_exit_notification 0 2
run_case unit_dropped_in_capture audit_exit_notification 0 4 notify no "" 1
run_case unit_dropped_delivered audit_exit_notification 0 4 notify yes "" 1
# Retrying the capture alone (the old structure) finds no exited session after the force-stop.
run_case separate_dropped_in_capture separately 1 3 notify no "" 1
# A failed assertion in the capture is not retried, and the fixture is not run again either.
run_case unit_assertion audit_exit_notification 1 2 "" no "" 1 fail
# A drop that happens again in the retried unit fails the job.
run_case unit_repeated audit_exit_notification 1 4 notify no "" 2

# The hardware shortcut for a new session: a lost key combination is sent again only while the
# session count is still one short, never doubled.
run_case shortcut_clean scenario_shortcut 0 1
check "shortcut_clean: one session added" "$(cat "$WORK/stub-shortcut_clean/sessions")" 4
run_case shortcut_lost_once scenario_shortcut 0 1 "" no "" 1 "" 1
check "shortcut_lost_once: resent once, exactly one session added" "$(cat "$WORK/stub-shortcut_lost_once/sessions")" 4
run_case shortcut_always_lost scenario_shortcut 1 1 "" no "" 1 "" 9
check "shortcut_always_lost: nothing was created" "$(cat "$WORK/stub-shortcut_always_lost/sessions")" 3

# The terminal view lost its focus (the soft keyboard has it): the keyboard is hidden before the
# shortcut is sent, and the terminal is not tapped (a tap asks for the keyboard again). The stub
# device ignores the key combination while unfocused.
run_case shortcut_unfocused scenario_shortcut 0 1 "" no "" 1 "" "" yes
check "shortcut_unfocused: one session added" "$(cat "$WORK/stub-shortcut_unfocused/sessions")" 4
check "shortcut_unfocused: the keyboard was hidden" "$(grep -c hide "$WORK/stub-shortcut_unfocused/hides")" 1
check "shortcut_unfocused: the terminal was not tapped" "$(grep -c 'input tap' "$WORK/stub-shortcut_unfocused/calls")" 0
check "shortcut_clean: nothing hidden when the terminal has focus" "$(cat "$WORK/stub-shortcut_clean/hides" 2>/dev/null | wc -l | tr -d ' ')" 0

# run_ui_audit runs the pair as one unit and no longer as two steps.
grep -q 'audit_step audit_exit_notification "\$theme" "\$night"' "$HERE/ci-ui-audit.sh"
check "run_ui_audit runs the exit fixture and the notification as one unit" "$?" 0
grep -qE 'audit_step audit_(narrow_exits|long_notification)' "$HERE/ci-ui-audit.sh"
check "run_ui_audit has no separate step for the fixture or the notification" "$?" 1

# `adb shell` drops an empty argument, and `am` then exits 255, which the wrapper reads as a
# dropped transport (it did, at the end of audit_ime_explicit_show, in the first and the retried
# run). An empty extra is quoted inside one command string instead.
grep -qE -- "--es [A-Za-z_]+ \"\"" "$HERE/ci-ui-audit.sh"
check "no adb call passes an empty extra as a separate argument" "$?" 1

# The producer-to-dump contract of the keyboard recheck (UI-38). The line below is the text the
# app's unit test pins (KeyboardAutoHideTest, theDumpLinesAreTheTextTheAuditParses); it goes
# through the real ui_field and recheck_field, as the audit reads the debug dump.
contract="$(
  line="$(grep -oE 'keyboardRecheck1=start=3 now=3 hid=true' "$HERE/../android/app/src/test/kotlin/dev/ferrux/app/ui/KeyboardAutoHideTest.kt" | head -n1)"
  [ -n "$line" ] || { echo "no producer line in KeyboardAutoHideTest"; exit 0; }
  ui_state() { printf 'keyboardRechecks=2\n%s\nkeyboardRecheck2=pending\n' "$line"; }
  eval "$(grep -E '^ui_field\(\)' "$HERE/ci-screenshots.sh")"
  eval "$(sed -n '/^recheck_field()/p' "$HERE/ci-ui-audit.sh")"
  echo "$(recheck_field 1 start)/$(recheck_field 1 now)/$(recheck_field 1 hid)/$(ui_field keyboardRecheck2)"
)"
check "the producer's recheck line parses in the audit" "$contract" "3/3/true/pending"

[ "$failures" -eq 0 ] || exit 1
echo "all audit_step cases passed"
