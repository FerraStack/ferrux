# keep-view: what the old branch intended, and where main stands

Source: the 10 commits that `feat/keep-view` carries on top of its merge base
(33 commits behind `main` at 69d3a04). The branch's goal: keep the terminal view across
`onStop` and persist the font size. Line numbers are on `main` at 69d3a04, before this
change; the new parts are named by symbol.

| # | Commit | Behaviour | On main |
|---|--------|-----------|---------|
| 1 | 9d5f230 | Selection, copy, OSC 8 hyperlinks in the snapshot | present: `crates/ferrux-term/src/snapshot.rs:176-191`, `TerminalView.kt:563-571`, `TerminalView.kt:1084` (copy) |
| 2 | 3786e8d | `ActionMode.hide` takes a `Long` | present: `TerminalSelection.kt:150,313,319` |
| 3 | 7b4965f | Floating toolbar stays off the selection handles | present: `TerminalSelection.kt:222` (`onGetContentRect`) |
| 4 | 1ae7f7e | A handle or long-press drag ends where the finger lifts | present: `TerminalSelection.kt:484-491` (handle), `TerminalView.kt:820-822` (long-press drag) |
| 5 | 2db7271 | Select all stops at the last line with content; `expect_ui` matches empty values | present: `crates/ferrux-term/src/tests.rs:489`, `scripts/ci-screenshots.sh:94-108` |
| 6 | 9826998 | Scrolling: fling, scrollbar, alternate scroll, mouse reporting | present: `TerminalView.kt:207-208,273-278,349,851`, `crates/ferrux-term/src/lib.rs:416,564`; CI steps 12-14 |
| 7 | 1964706, 2a92364, e1c5a0f | CI typing and prompt handling (first character alone; keyboard through a debug hook; wait for the prompt after `clear`) | present, superseded: `show_ime`, `type_text`, `run_line` in `scripts/ci-screenshots.sh`; the first-character workaround was not carried because debug-hook typing replaced it |
| 8 | 12e61d1 | MainActivity stays bound from `onStart` to `onDestroy` | present: `MainActivity.kt:110-124` |
| 9 | 12e61d1 | Font size persisted (DataStore), applied before the first layout, saved after zoom | present: `FerruxSettings.kt:72-75,127,141-144,203-209`, `FerruxScreen.kt:185,332-333`, `TerminalView.kt:132,146-150`; unit tests `FerruxSettingsTest.kt:43-54`, run by `ci.yml:106` |
| 10 | 12e61d1 | Ctrl+Alt+= / Ctrl+Alt+- zoom; CI: same view and zoom after HOME, saved zoom after force-stop | present: `TerminalView.kt:1164-1168,1260`; CI steps 18 and 19 (force-stop starts a fresh session and restores the saved zoom, as intended) |
| 11 | 12e61d1 | A pinch must not end as a tap: `tapCounter.reset()` in `onScaleEnd` | **missing on main**, now added in `TerminalView.onScaleEnd`. `onScroll` resets the counter, but a pinch does not scroll; Android cancels its own tap on the second pointer, yet Ferrux's counter kept the series, so tap, quick pinch, tap at the same spot counted as a double tap and selected a word |
| 12 | 12e61d1 | CI coverage that the terminal content survives leaving the app | **partially present**, now completed: step 18 checked view, session, zoom and keyboard but not the content, and the branch checked a single marker after HOME. New step 18a seeds 300 numbered lines and, after HOME + relaunch and after portrait-landscape-portrait, asserts the same view and current session, the last line on the live screen, and an unbroken run of older lines when scrolled back |

Rows 8-12 all come from commit 12e61d1; rows 11 and 12 are the only gaps.

## What this change adds

- `TerminalView.onScaleEnd` resets the tap counter. `lastTapCount` (internal) exposes the
  position of the latest tap in its series for tests.
- `TerminalViewPinchTest` (Robolectric, real `MotionEvent`s with fixed timestamps): two quick
  taps count 1, 2; tap, quick pinch, tap at the same spot counts 1. The test also checks that
  the pinch was recognised as a scale (the font size changes), so it cannot pass vacuously.
- `scripts/ci-screenshots.sh` step 18a and `scripts/ci-keepview.sh` (the seed), described above.
  The existing force-stop font-size check (step 19) is unchanged.

## Not changed

The old `feat/keep-view` branch is left in place; it is neither deleted nor force-pushed.
