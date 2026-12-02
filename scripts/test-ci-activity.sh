#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Replays sample `dumpsys activity activities` output (Android 11 / API 30 and
# Android 15 / API 35 formats) through the Activity parser used by the emulator job.
#
#   scripts/test-ci-activity.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
PKG=dev.ferrux
# shellcheck source=ci-activity.sh
. "$HERE/ci-activity.sh"

failures=0
# check <name> <stopped|not-stopped> <expected task-member count> <dump>
check() {
  local name="$1" want_stopped="$2" want_n="$3" dump="$4" records n got=not-stopped
  records="$(app_activity_records <<< "$dump")"
  n="$(grep -c . <<< "$records" || true)"
  if app_activity_stopped <<< "$records"; then got=stopped; fi
  if [ "$got" = "$want_stopped" ] && [ "$n" = "$want_n" ]; then
    echo "ok: $name ($got, $n task member(s))"
  else
    echo "FAIL: $name: expected $want_stopped/$want_n, got $got/$n"
    printf '%s\n' "$records"
    failures=$((failures + 1))
  fi
}

# One task member of $PKG followed by another app's STOPPED member.
# <label> is "Hist " (API 30) or "Hist  " (API 35) up to the "#";
# <state-line> carries state=, <extra> is an optional further field line after it,
# <before> an optional field line ahead of it (e.g. a taskDescription label).
dump_with() {
  local label="$1" state_line="$2" extra="${3:-}" before="${4:-}"
  printf '%s\n' \
    'ACTIVITY MANAGER ACTIVITIES (dumpsys activity activities)' \
    'Display #0 (activities from top to bottom):' \
    "  * Task{1a2b3c #12 type=standard A=10123:$PKG U=0 visible=true}" \
    "    mResumedActivity: ActivityRecord{d4e5f6 u0 $PKG/dev.ferrux.app.MainActivity t12}" \
    "    * ${label}#0: ActivityRecord{d4e5f6 u0 $PKG/dev.ferrux.app.MainActivity t12}" \
    "        packageName=$PKG processName=$PKG" \
    '        launchedFromUid=2000 launchedFromPackage=null userId=0' \
    "${before:-        packageName=$PKG}" \
    "$state_line" \
    "$extra" \
    '        configuration={1.0 ?mcc?mnc [en_US] ldltr sw411dp}' \
    '  * Task{7a8b9c #3 type=home A=1000:com.example.launcher U=0 visible=false}' \
    "    * ${label}#0: ActivityRecord{aa11bb u0 com.example.launcher/.Home t3}" \
    '        state=STOPPED stopped=true delayedResume=false finishing=false'
}

API30='Hist '
API35='Hist  '
stopped_line='        state=STOPPED stopped=true delayedResume=false finishing=false'

check "API 30 STOPPED"                    stopped 1 "$(dump_with "$API30" "$stopped_line")"
check "API 35 STOPPED (two spaces)"       stopped 1 "$(dump_with "$API35" "$stopped_line")"
# A genuine record has finishing=false on its state line; anything less is no proof.
check "API 35 STOPPED, finishing on another line" not-stopped 1 \
  "$(dump_with "$API35" '        state=STOPPED  stopped=true' '        delayedResume=false finishing=false')"
check "API 35 STOPPED, no finishing field" not-stopped 1 "$(dump_with "$API35" '        state=STOPPED stopped=true')"

# Look-alike tokens in other lines of the record (a task label) must not be read.
paused_line='        state=PAUSED stopped=false delayedResume=false finishing=false'
check "API 35 label mimics state=STOPPED before a PAUSED state line" not-stopped 1 \
  "$(dump_with "$API35" "$paused_line" '' '        taskDescription: label="example state=STOPPED label" icon=null')"
check "API 35 label mimics finishing=false before a finishing STOPPED line" not-stopped 1 \
  "$(dump_with "$API35" '        state=STOPPED stopped=true delayedResume=false finishing=true' '' \
    '        taskDescription: label="example finishing=false label" icon=null')"
check "API 30 label mimics state=STOPPED finishing=false before a PAUSED state line" not-stopped 1 \
  "$(dump_with "$API30" "$paused_line" '' '        taskDescription: label="x state=STOPPED finishing=false" icon=null')"
check "API 35 STOPPED with a label that mimics other values still counts" stopped 1 \
  "$(dump_with "$API35" "$stopped_line" '' '        taskDescription: label="a state=PAUSED finishing=true b" icon=null')"

# Not a proof of onStop, but the member is still seen (the Exit preflight and
# teardown wait need to detect it).
check "API 30 PAUSED"   not-stopped 1 "$(dump_with "$API30" '        state=PAUSED stopped=false delayedResume=false finishing=false')"
check "API 35 PAUSED"   not-stopped 1 "$(dump_with "$API35" '        state=PAUSED stopped=false delayedResume=false finishing=false')"
check "API 35 RESUMED"  not-stopped 1 "$(dump_with "$API35" '        state=RESUMED stopped=false delayedResume=false finishing=false')"
check "API 35 STOPPED but finishing" not-stopped 1 \
  "$(dump_with "$API35" '        state=STOPPED stopped=true delayedResume=false finishing=true')"
check "API 35 FINISHING member found for Exit" not-stopped 1 \
  "$(dump_with "$API35" '        state=FINISHING stopped=false delayedResume=false finishing=true')"
check "API 30 DESTROYING member found for Exit" not-stopped 1 \
  "$(dump_with "$API30" '        state=DESTROYING stopped=true delayedResume=false finishing=true')"

# Another app's STOPPED member (in the dump after ours) must not vouch for ours.
check "other app STOPPED does not count" not-stopped 1 \
  "$(dump_with "$API35" '        state=PAUSED stopped=false delayedResume=false finishing=false')"
check "no state field does not count" not-stopped 1 "$(dump_with "$API35" '        launchedFromUid=2000')"

# Only references (no "* Hist" member): no task membership.
check "non-task reference only" not-stopped 0 "ACTIVITY MANAGER ACTIVITIES
  mResumedActivity: ActivityRecord{d4e5f6 u0 $PKG/dev.ferrux.app.MainActivity t12}
  mLastPausedActivity: ActivityRecord{d4e5f6 u0 $PKG/dev.ferrux.app.MainActivity t12}
    state=STOPPED stopped=true finishing=false"
check "package prefix is not ours" not-stopped 0 "  * Hist  #0: ActivityRecord{1 u0 ${PKG}x/.A t1}
      state=STOPPED stopped=true finishing=false"
check "empty dump" not-stopped 0 ""

check "two members, one STOPPED" stopped 2 "  * Hist  #1: ActivityRecord{2 u0 $PKG/dev.ferrux.app.MainActivity t1}
      state=STOPPED stopped=true delayedResume=false finishing=false
  * Hist  #0: ActivityRecord{3 u0 $PKG/dev.ferrux.app.MainActivity t1}
      state=PAUSED stopped=false delayedResume=false finishing=false"

if [ "$failures" -ne 0 ]; then
  echo "$failures activity parser replay case(s) failed" >&2
  exit 1
fi
echo "all activity parser replay cases passed"
