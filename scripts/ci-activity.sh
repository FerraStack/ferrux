# SPDX-License-Identifier: Apache-2.0
# Activity-state helpers for scripts/ci-screenshots.sh, kept apart so
# scripts/test-ci-activity.sh can replay `dumpsys activity activities` output.
# Sourced; needs $PKG. Reads the dump on stdin.

# app_activity_records: one summary line per task member of $PKG, as
#   <ActivityRecord line> | state=<STATE|?> finishing=<true|false|?>
# Only task members count ("* Hist #N:" lines), not ActivityRecord references in
# other parts of the dump. Android 11 prints "Hist #0:", Android 15 "Hist  #0:",
# so any whitespace may separate the label from the index. A record's lines are
# those indented deeper than its header; state and finishing are both read from
# the record'"'"'s first line that starts with state= (Android 11 and 15 print
# "state=X stopped=.. delayedResume=.. finishing=.." together there). A missing
# value prints as ?.
app_activity_records() {
  awk -v component="$PKG/" '
    function indent(s) { match(s, /^[[:space:]]*/); return RLENGTH }
    function flush() {
      if (rec != "") print rec " | state=" (state == "" ? "?" : state) " finishing=" (fin == "" ? "?" : fin)
      rec = ""
    }
    /^[[:space:]]*\* Hist[[:space:]]+#[0-9]+:[[:space:]]*ActivityRecord\{/ {
      flush()
      if (index($0, " " component) != 0) {
        rec = $0; sub(/^[[:space:]]+/, "", rec)
        base = indent($0); state = ""; fin = ""
      }
      next
    }
    rec != "" {
      if ($0 !~ /[^[:space:]]/ || indent($0) <= base) { flush(); next }
      # Only the Activity'"'"'s own state line counts: it starts with state= and
      # carries finishing= beside it. Other lines (taskDescription label=...,
      # intent extras) may contain look-alike tokens.
      if (state == "" && $0 ~ /^[[:space:]]*state=[A-Z_]+([[:space:]]|$)/) {
        line = $0; sub(/^[[:space:]]*state=/, "", line)
        match(line, /^[A-Z_]+/); state = substr(line, 1, RLENGTH)
        if (match(line, /[[:space:]]finishing=(true|false)([[:space:]]|$)/)) {
          s = substr(line, RSTART, RLENGTH); sub(/^[[:space:]]*finishing=/, "", s); sub(/[[:space:]]+$/, "", s); fin = s
        }
      }
    }
    END { flush() }
  '
}

# A genuine onStop: STOPPED with an explicit finishing=false. PAUSED, STOPPING,
# FINISHING, finishing=true and unknown finishing do not prove it.
app_activity_stopped() {
  grep -E ' \| state=STOPPED finishing=false$' > /dev/null
}
