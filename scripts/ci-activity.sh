# SPDX-License-Identifier: Apache-2.0
# Activity-state helpers for scripts/ci-screenshots.sh, kept apart so
# scripts/test-ci-activity.sh can replay `dumpsys activity activities` output.
# Sourced; needs $PKG. Reads the dump on stdin.

# app_activity_records: one summary line per task member of $PKG, as
#   <ActivityRecord line> | state=<STATE|?> finishing=<true|false|?>
# Only task members count ("* Hist #N:" lines), not ActivityRecord references in
# other parts of the dump. Android 11 prints "Hist #0:", Android 15 "Hist  #0:",
# so any whitespace may separate the label from the index. A record's lines are
# those indented deeper than its header; state and finishing come from the first
# state=/finishing= field in them, wherever they sit.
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
      if (state == "" && match($0, /(^|[[:space:]])state=[A-Z_]+/)) {
        s = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*state=/, "", s); state = s
      }
      if (fin == "" && match($0, /(^|[[:space:]])finishing=(true|false)/)) {
        s = substr($0, RSTART, RLENGTH); sub(/^[[:space:]]*finishing=/, "", s); fin = s
      }
    }
    END { flush() }
  '
}

# A genuine onStop: STOPPED and not finishing. PAUSED/STOPPING/FINISHING and
# finishing=true records do not prove it.
app_activity_stopped() {
  grep -E ' \| state=STOPPED finishing=(false|\?)$' > /dev/null
}
