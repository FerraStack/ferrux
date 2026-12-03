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
  '  "am force-stop"*) rm -f "$S/exited"; exit 0 ;;' \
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

# run_case <name> <function> <expected rc> <expected scenario runs> [drop_on deliver drop_dump max_drops]
run_case() {
  local name="$1" fn="$2" want_rc="$3" want_runs="$4"
  export STUB="$WORK/stub-$name"
  rm -rf "$STUB"
  mkdir -p "$STUB"
  [ -n "${5:-}" ] && printf '%s' "$5" > "$STUB/drop_on"
  printf '%s' "${6:-no}" > "$STUB/deliver"
  printf '%s' "${8:-1}" > "$STUB/drop_max"
  [ "${7:-}" = dump ] && : > "$STUB/drop_dump"
  : > "$STUB/runs"
  local rc
  rc="$(
    (
      export PATH="$WORK/bin:$PATH" OUT="$STUB" PKG=pkg ACTIVITY=pkg/.Main
      ensure_device() { return 0; }
      log() { echo "== $*" >> "$STUB/log"; }
      fail() { echo "FAIL: $*" >> "$STUB/log"; exit 1; }
      expect_screen() { command adb shell prompt-check; }
      hide_keyboard() { :; }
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
      audit_step "$fn"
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

[ "$failures" -eq 0 ] || exit 1
echo "all audit_step cases passed"
