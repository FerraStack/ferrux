# keep-view: what the old branch intended, and where main stands

This maps the 10 commits on `feat/keep-view` at `12e61d1` against `main` at
`69d3a04e55ac66921722d879557675ce26a984ea` (33 commits of drift). The branch's goal
was to keep the terminal view across `onStop` and persist the font size. All line
numbers below refer to that pinned main revision.

| # | Commit | Behaviour | On main |
|---|--------|-----------|---------|
| 1 | 9d5f230 | Selection, copy, OSC 8 hyperlinks in the snapshot | present: `scripts/ci-screenshots.sh:773-852` (selection, handles, Copy/Paste and links), `TerminalView.kt:1074-1082` and `:1148-1153` (clipboard and copy shortcut), `crates/ferrux-term/src/lib.rs:688-704` (OSC 8 snapshot spans), `TerminalView.kt:478-483` and `:555-563` (decode and lookup) |
| 2 | 3786e8d | `ActionMode.hide` takes a `Long` | present: `TerminalSelection.kt:150,313,319` |
| 3 | 7b4965f | Floating toolbar stays off the selection handles | present: `TerminalSelection.kt:222-224` and `:228-237` extend the content rect past the handles |
| 4 | 1ae7f7e | A handle or long-press drag ends where the finger lifts | present: `TerminalSelection.kt:484-491` (handle), `TerminalView.kt:810-817` (long-press drag) |
| 5 | 2db7271 | Select all stops at the last line with content or the cursor; `expect_ui` matches empty values | present: `crates/ferrux-term/src/lib.rs:511-524`, `crates/ferrux-term/src/tests.rs:489-499`, `scripts/ci-screenshots.sh:94-99` |
| 6 | 9826998 | Scrolling: drag, fling, scrollbar, jump to live, alternate scroll and mouse reporting | present: `TerminalView.kt:257-276` and `:320-352` (drag/fling), `:501-531` (indicators), `:843-852` (mouse clicks), `crates/ferrux-term/src/lib.rs:400-435` (history/arrows/wheel routing), `scripts/ci-screenshots.sh:854-902` (steps 12–14) |
| 7 | 1964706, 2a92364, e1c5a0f | CI typing and prompt handling | present: the separate first-character workaround was superseded by debug input in `scripts/ci-screenshots.sh:484-491`. The IME debug hook remains at `:405-412` and `DebugReceiver.kt:53-56`. The clear/prompt wait is at `scripts/ci-screenshots.sh:532-539` and is used before seeding scrollback at `:854-856` |
| 8 | 12e61d1 | MainActivity stays bound from `onStart` until `onDestroy`, retaining the view and restoring the keyboard on return | present: `MainActivity.kt:110-124` (binding), `FerruxScreen.kt:197-207` (keyboard), `android/app/src/main/AndroidManifest.xml:32-36` (rotation handled without Activity recreation) |
| 9 | 12e61d1 | Font size persisted in sp, set before the first layout and saved after zoom | present: `MainActivity.kt:65-70` (loads settings), `FerruxSettings.kt:112-117,126-127,140-144,209` (DataStore), `FerruxScreen.kt:182-186,325-333` (apply and save), `TerminalView.kt:132-150,284-298` (sp and zoom callbacks). `FerruxSettingsTest.kt:42-55` runs via `.github/workflows/ci.yml:103-106` |
| 10 | 12e61d1 | Ctrl+Alt+= / Ctrl+Alt+- zoom. CI checks the same view and zoom after HOME and saved zoom after force-stop | present: `TerminalView.kt:1155-1165,1251-1252`, `scripts/ci-screenshots.sh:987-1018` (HOME) and `:1020-1034` (fresh process and session with saved zoom) |
| 11 | 12e61d1 | A pinch ends the tap series | **missing**: `TerminalView.kt:295-298` does not reset the tap counter. The reset on scroll at `:257-263` does not cover a pinch, so two taps around a quick pinch could count as a double tap and select a word |
| 12 | 12e61d1 | CI verifies that terminal output survives leaving the app | **partially present**: `scripts/ci-screenshots.sh:1004-1018` checks view, session, zoom and keyboard but not terminal output. The branch checked one live marker after HOME |

Rows 8-12 all come from commit 12e61d1; rows 11 and 12 are the only gaps.

## What this change adds

- `TerminalView.onScaleEnd` resets the tap counter. `lastTapCount` (internal) exposes the
  position of the latest tap in its series for tests.
- `TerminalViewPinchTest` (Robolectric, real `MotionEvent`s with fixed timestamps): two quick
  taps count 1, 2; tap, quick pinch, tap at the same spot counts 1. The test also checks that
  the pinch was recognised as a scale (the font size changes), so it cannot pass vacuously.
- `scripts/ci-screenshots.sh` step 18a verifies the same view, session and zoom and compares all
  300 numbered rows and the live marker with `scripts/ci-keepview.sh` before HOME,
  after stopping and restarting the Activity, in landscape, and back in portrait.
  The existing fresh-process font-size check (step 19) is unchanged.
- `scripts/ci-activity.sh` reads the Activity task records from `dumpsys` for the HOME and Exit
  checks. It accepts the Android 11 (`Hist #0:`) and Android 15 (`Hist  #0:`) labels, counts only
  a STOPPED, non-finishing record as proof of onStop, and still sees a finishing task member.
  `scripts/test-ci-activity.sh` replays sample dumps in both formats (run by the Rust CI job);
  the HOME wait prints the records it saw if it times out.

## Not changed

The old `feat/keep-view` branch is left in place; it is neither deleted nor force-pushed.
