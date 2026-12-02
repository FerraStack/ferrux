#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Sourced by ci-screenshots.sh after the full API 35 suite.
# Reuse its device, UI assertions and bootstrapped terminal. Widths are exact
# dp here (mdpi), except the paired shots explicitly taken on the Pixel profile.

wait_grid_at_prompt() {
  expect_screen '^~ \$' "live shell prompt"
}

clear_prompt() {
  adb shell input keycombination KEYCODE_CTRL_LEFT KEYCODE_U
  wait_line '~ $' > /dev/null || fail "could not clear the positive-control input"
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

audit_settings_modal() {
  local theme="$1" edge_left edge_right y dump before view_before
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
  dump="$(fresh_screen)" || fail "could not read a fresh terminal dump with Settings open"
  grep -Fx 'MODAL-OSC-SENT' <<< "$dump" > /dev/null || fail "fresh dump lacks the OSC fixture marker"
  if grep -F modalkeys <<< "$dump" > /dev/null; then
    fail "physical keys reached the shell behind Settings"
  fi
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
  adb shell input text modalkeys
  expect_screen '^~ \$ modalkeys$' "the same keystrokes reach the shell after closing Settings"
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

audit_short_drawer() {
  local theme="$1" ime_bottom ytop height screen_h usable new_action settings_action
  adb shell wm size 640x320
  fixture_settings --es keys TWO_ROWS --ef font 13.0
  expect_ui textSizeSp '^13\.0$' "landscape terminal zoom reset"
  for i in $(seq 2 9); do
    ctrl_alt C
    expect_screen "^sessions=$i " "created session $i with the hardware shortcut"
  done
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
  close_settings
}

audit_narrow_settings() {
  local theme="$1" width="$2" selector name top bottom
  adb shell wm size "${width}x720"
  open_settings
  for name in 'Ferrux Night' Nord 'Solarized Light'; do
    selector="content-desc="$name theme""
    for _ in $(seq 1 8); do
      top="$(node_edge "$selector" 2)"
      bottom="$(node_edge "$selector" 4)"
      if [ "${top:-0}" -ge 90 ] && [ "${bottom:-999}" -le 660 ]; then break; fi
      adb shell input swipe "$((width / 2))" 590 "$((width / 2))" 430 530
    done
    [ "${top:-0}" -ge 90 ] && [ "${bottom:-999}" -le 660 ] || fail "$name preview is not fully visible"
    shot "audit-theme-preview-${name// /-}-$theme-$width"
  done
  close_settings
}

audit_tablet_settings() {
  local theme="$1" left right
  adb shell wm size 1000x1200
  open_settings
  left="$(node_edge 'scrollable="true"' 1)"
  right="$(node_edge 'scrollable="true"' 3)"
  [ "$((right - left))" -eq 640 ] || fail "tablet Settings list is not 640dp wide"
  [ "$((left + right))" -eq 1000 ] || fail "tablet Settings list is not centred"
  shot "audit-settings-tablet-$theme"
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
    audit_first_frame "$theme" "$bars"
    audit_settings_modal "$theme"
    audit_clipboard_deny_after_ask
    audit_rename "$theme"
    audit_jump "$theme"

    adb shell wm density 160
    audit_narrow_exits "$theme"
    audit_long_notification "$theme" "$night"
    # Fresh running shell after the exit/notification fixture.
    adb shell am force-stop "$PKG"
    adb shell am start -W -n "$ACTIVITY" > /dev/null
    expect_screen '^sessions=1 ' "new session after the exited fixtures"
    audit_short_drawer "$theme"
    audit_tablet_settings "$theme"

    adb shell settings put system font_scale 1.5
    for width in 320 340 360; do
      large_font_keys "$theme" "$width" TWO_ROWS
      large_font_keys "$theme" "$width" ONE_ROW
      audit_narrow_settings "$theme" "$width"
    done
    fixture_settings --es keys TWO_ROWS --ef font 13.0 --ez closeClean true
    adb shell settings put system font_scale 1.0
    adb shell wm size reset
    adb shell wm density reset
  done

  # The missing native library also removes the native theme catalogue, so this
  # screen can only be reached in the fallback dark theme.
  adb shell am start -W -n "$PKG/dev.ferrux.app.debug.NativeMissingFixtureActivity" > /dev/null
  wait_node 'libferrux.so failed to load' > /dev/null
  shot audit-native-missing-fallback-dark
  adb shell input keyevent KEYCODE_BACK
  adb shell cmd uimode night auto
}
