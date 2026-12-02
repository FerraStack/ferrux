# UI audit, December 2026

Scope: every Compose screen, dialog, sheet, menu and notification of the Android app, and
the terminal view's own UI (selection handles, link and paste menus, jump-to-live button).
Base: `main` at the 1.0.1 release commit. The original finding references are to
that base. The review-round section names the regression evidence on the fix branch.
Unqualified app UI filenames are under `android/app/src/main/kotlin/dev/ferrux/app/ui/`.

## How this was done

- Read all UI code: `FerruxScreen.kt` (terminal screen, session drawer, rename dialog,
  overflow menu, snackbar), `SettingsScreen.kt`, `BootstrapScreen.kt`, `ExtraKeys.kt`,
  `Theme.kt`, `MainActivity.kt`, `FerruxService.kt` (notification), `ExitedSession.kt`,
  the manifest and resources, and `TerminalView.kt`, `TerminalSelection.kt`,
  `TerminalAccessibility.kt` in `terminal-view`.
- Opened the emulator screenshots of the last merged pull requests on the `ci-screenshots`
  branch (`pr-56/44910653170/…`, `pr-36/43200687470/…`, 1080×2400, API 35). The CI matrix
  baseline has one phone profile and no landscape, tablet, large-font or TalkBack run,
  so those base states were traced in code. The new CI scenarios are listed below.
- Light and dark: the app has six bundled themes; *Solarized Light* is the only light one,
  the other five are dark. The chrome (settings, drawer, extra keys, setup) is derived from
  the theme, so contrast was computed for all six (WCAG 2.x ratio, 4.5:1 for normal text).
- The baseline audit found no P0 or P1 app-interface issue. The follow-up review found a
  P1 build regression on the first audit revision, recorded as UI-29.

Severity: **P0** crash/unusable, **P1** core flow broken, **P2** visible bug,
**P3** polish. "Evidence" is a CI screenshot (`ci-screenshots` branch, run directory
abbreviated to `pr-56/…`) or `file:line`.

## Findings

| ID | Screen / state | Light · dark · form factor | Problem | Evidence | Sev | Status |
|----|----------------|-----------------------------|---------|----------|-----|--------|
| UI-01 | Setup screen, Settings switches, locked CTRL/ALT: text on an accent fill | dark themes with a mid-bright accent (Ferrux Night, Gruvbox, Dracula) · phone | `onAccent` is white unless the accent's luminance is above 0.45. White on Ferrux Night's orange is 2.2:1 (Gruvbox 2.5:1, Dracula 2.4:1): the primary "Download and install" label is hard to read. | `pr-56/…/00a-setup.png`; `Theme.kt:43` | P2 | fixed: label colour is the better of white and the dark colour already in the theme (≥ 5:1 on all six themes) |
| UI-02 | Settings, scrolled | all · phone | The list is padded by the navigation bar's inset instead of scrolling behind the transparent bar, so cards are cut off flat above it (a text line is sliced at the bottom edge). | `pr-56/…/25-settings.png`, `30-settings-font-size.png`, `33-settings-behaviour.png` (bottom edge); `SettingsScreen.kt:95-99` | P2 | fixed: bottom inset moved into the list's content padding |
| UI-03 | Settings opened over the terminal | all · phone, hardware keyboard, TalkBack | Settings is not modal. (a) Touches on parts of the screen that have no pointer handler (the title bar) fall through to the terminal and open the soft keyboard over Settings. (b) The terminal keeps the input focus, so a hardware keyboard types into the shell behind Settings. (c) A screen reader can still reach the drawer and terminal underneath. | `FerruxScreen.kt:390-396`, `SettingsScreen.kt:95-100`; (a)–(c) from code, **unconfirmed on a device** | P2 | fixed: a full-window modal owns taps and key focus; underlying semantics and terminal focus are suppressed, and a new OSC 52 request waits until close. CI checks fresh grid and accessibility dumps, taps, traversal and the return of typing focus |
| UI-04 | Chrome text: muted summaries and "Light/Dark" labels, section headers, extra-key labels, exit badge, armed CTRL/ALT | Solarized Light, Solarized Dark, Gruvbox, Nord · phone | Several derived text colours are below 4.5:1 on the surface they sit on: muted text 2.1:1 (Solarized Light), 2.4:1 (Solarized Dark), 3.8:1 (Nord), 4.3:1 (Gruvbox); accent text 3.2–3.7:1 (both Solarized); key labels 3.1:1 (Solarized Light); error/exit badge 2.3:1 (Gruvbox), 2.6:1 (Nord); armed-key label on its tint 2.4–3.3:1. | contrast computed from `Theme.kt:36-52` and `crates/ferrux-term/src/color.rs`; `pr-56/…/26-settings-solarized-light.png` (grey hint text) | P2 | fixed: retain passing colours and enforce at least 4.5:1 against what is painted, including selected cards, segments, drawer rows and clean/failure/signal badge fills; all six palettes tested |
| UI-05 | Extra-keys row | all · phone | A key's touch target and accessibility node is the inset pill: 38 dp tall (44 dp row minus the 3 dp insets), below the 48 dp minimum, and the 3 dp gaps between rows are dead. Labels have a fixed 13 sp size that scales with the system font: at font scale ≥ 1.3, `HOME`/`PGUP`/`CTRL` no longer fit a 36–41 dp cell and are clipped (`softWrap=false`). | `ExtraKeys.kt:300-312,373,408`; clipping **unconfirmed** (no large-font CI run) | P2 | fixed: the cell fills a 48 dp row and is the touch/semantics node. Text fits against the actual inset pill constraints with platform sp conversion, including locked CTRL. Robolectric checks text range and height; API 30/35 capture narrow and large-font cases. See UI-22 for width |
| UI-06 | "libferrux.so failed to load" screen | all · phone | Text has no colour, so it is black on the dark terminal background (outside a `Surface` the default content colour is black); a long message cannot scroll. | `FerruxScreen.kt:690-702` | P2 | fixed: theme foreground colour, vertical scroll; only reachable in Ferrux Night fallback because the theme catalogue is native |
| UI-07 | Session drawer with the soft keyboard up | all · landscape or many sessions | The drawer sheet only applies system-bar insets, so with the keyboard open the pinned **New session** and **Settings** rows can sit behind it. | `FerruxScreen.kt:537` (default `windowInsets`); `pr-56/…/05-drawer.png` shows the drawer with the keyboard up; hidden rows **unconfirmed** (the screenshot has only two sessions) | P2 | fixed: respect IME insets and scroll the entire sheet when actions plus a session row cannot fit; otherwise keep the actions pinned |
| UI-08 | Settings, font-size slider | all · TalkBack | The slider has no name or value of its own (the visible label is a separate text), so a screen reader says only "slider". | `SettingsScreen.kt:487-500` | P2 | fixed: content description "Font size", state description "13 sp"; Robolectric test |
| UI-09 | Rename dialog | all · phone | (a) `focus.requestFocus()` runs in an effect of the caller, before the dialog's text field is attached: the documented source of "FocusRequester is not initialized" crashes. (b) The dialog and its text are plain `remember`: they are lost when the Activity is recreated (locale change, process-level config change). | `FerruxScreen.kt:526-536,641-646`; `pr-56/…/27-rename-reorder.png` works in CI, so (a) is **unconfirmed** | P2 | fixed: focus requested inside the dialog; the session id and field value survive Activity recreation. CI step 27 changes system font scale with an unsubmitted draft, verifies a new view and commits the restored draft |
| UI-10 | Hard-coded user-visible strings | all | Not in `strings.xml`: the drawer's content description ("Session drawer"), the terminal's ("Terminal"), the selection handles ("Selection start/end handle"), the CTRL/ALT state descriptions ("off", "on for next key", "locked"). An unused string `open_drawer` sat next to them. | `FerruxScreen.kt:537`; `TerminalView.kt:304`; `TerminalSelection.kt:413`; `ExtraKeys.kt:318-322` | P3 | fixed: moved to resources, English text unchanged (the CI script and tests match on it) |
| UI-11 | Foreground-service notification | all | "N process(es) for other apps" is awkward English and reads "0 process(es)" when another app only holds a keep-alive; the one-line text is cut off when long (exited sessions + wake lock + other apps). | `strings.xml:43`; `FerruxService.kt:205,225`; `pr-56/…/22-notification.png` (short case) | P3 | fixed: plural "1 program / N programs for other apps", "in use by other apps" for keep-alives, big-text style so the expanded notification shows the whole line; unit tests |
| UI-12 | Terminal, scrolled back: "jump to live" button | all · phone | The round button is 40 dp, below the 48 dp touch target; it is drawn on the canvas and has no accessibility node. | `TerminalView.kt:837,1248`; `pr-56/…/11-scrollback.png` | P3 | partly fixed: the touch target is now 48 dp around the button. Deferred: exposing it as a virtual accessibility node (needs `TerminalAccessibility` changes and a device to verify with TalkBack) |
| UI-13 | Exited session notice | all · phone | The one-line notice (71 characters) is split by the terminal in the middle of a word ("press Enter to res" / "tart, or swipe to close"). | `pr-56/…/19-exited.png`; `ExitedSession.kt:20` | P3 | fixed: short sentences wrap at words against the exited session’s grid. Unit cases at 10–40 columns; real exit notices captured at 360 dp and 24 sp |
| UI-14 | Settings on tablets / landscape | all · tablet, landscape | Cards stretch to the full window width (a 2-column theme grid several hundred dp wide). | `SettingsScreen.kt:116-119` (no width limit); **unconfirmed** (no such CI run) | P3 | fixed: list limited to 640 dp and centred (the setup screen already limits itself to 480 dp) |
| UI-15 | First frame of a light theme | Solarized Light · phone | The Activity starts with dark-style system bars (light icons) and switches only after the first composition, so a light theme flashes light icons on a light background. | `MainActivity.kt:59-62,73` | P3 | fixed: the bar style is chosen from the saved theme before the first frame |
| UI-16 | Session drawer, exited and selected row | all · phone | The exited session's name keeps the muted colour even when selected, so it is weaker than any other selected row and low-contrast on the selection tint. | `pr-56/…/20-drawer-exited.png`; `FerruxScreen.kt:554` | P3 | fixed |
| UI-17 | Settings, selected theme card | all · phone | The "Dark/Light" caption is muted text on the accent-tinted selected card (3.5–4.1:1). | `pr-56/…/30-settings-font-size.png` (Nord selected); `SettingsScreen.kt:409-413` | P3 | fixed: selected name and caption use a foreground measured against the actual 14% tint |
| UI-18 | Screen reader navigation | all · TalkBack | The setup title and the drawer title are not marked as headings (Settings already marks its own). | `BootstrapScreen.kt:60`; `FerruxScreen.kt:538` | P3 | fixed |
| UI-19 | Drawer: kill button next to the ⋮ menu | all · phone | The close (✕) button is directly beside the overflow menu and kills the session at once, with no confirmation or undo. | `pr-56/…/05-drawer.png`; `FerruxScreen.kt:569` | P3 | deferred: needs a design decision (confirm dialog, undo snackbar, or moving the button); not a rendering bug |
| UI-20 | Extra keys hidden | all · TalkBack | With "Hidden" the only touch way to open the session drawer is an edge swipe, which TalkBack intercepts. Hardware shortcuts, the notification and Settings' "Two rows" remain. | `SettingsScreen.kt` (hidden summary string); `FerruxScreen.kt:446-470` | P3 | deferred: needs a design decision (an accessibility action on the terminal); **unconfirmed** with TalkBack |
| UI-21 | Landscape with the keyboard up | all · landscape phone | Two extra-key rows (96 dp) plus the soft keyboard leave very few terminal rows. | code only (`ExtraKeys.kt`, `FerruxScreen.kt:313`); **unconfirmed** (no landscape CI run) | P3 | deferred: would change behaviour (auto one-row in landscape); needs a decision |
| UI-22 | Extra keys on narrow phones | all · phone | With 2 dp padding per edge, at 360 dp Two rows has 44.5 dp per cell and One row about 39.6 dp. At 320 dp the cells are 39.5 dp and about 35.1 dp respectively. This is below 48 dp horizontally in both presets. | `ExtraKeys.kt:153-161,241-266` | P3 | deferred: requires scrolling or different key counts; the height stays 48 dp and labels fit (UI-05) |
| UI-23 | Settings segmented choices at large font | all · phone, font scale ≥ 1.5 | Labels are `maxLines = 1` with an ellipsis; "Underline", "Two rows" may be shortened in a one-third-width segment. | `SettingsScreen.kt:327`; **unconfirmed** on the base emulator; label length and width are visible in code | P3 | deferred: these labels still ellipsize in the narrow segmented layout; changing their presentation needs an interaction/layout choice |
| UI-24 | Settings font-size readout vs. pinch zoom | all | Pinch zoom allows 6–40 sp but the slider covers 8–24 sp: after a zoom outside that range the readout says e.g. "40 sp" while the thumb sits at the end of the track. | `FerruxSettings.kt:204-205` vs. `TerminalView.kt:1233-1234` | P3 | deferred: aligning the two ranges is a behaviour change |
| UI-25 | Spoken names of extra keys | all | The key names ("Escape", "Slash", …) are Kotlin string literals in `ExtraKeys.kt:83-146`, not resources. | `ExtraKeys.kt:83-146` | P3 | deferred: the layout is built without a `Context`; moving ~45 names to resources needs a small refactor and only matters once a second language ships (English is the only one) |
| UI-26 | Cold start of a light theme | Solarized Light · phone | The window background before the first frame is the fixed dark `@color/ferrux_background` of `Theme.Ferrux`. | `themes.xml`, `colors.xml` | P3 | deferred: a theme XML cannot know the user's choice; would need a splash/background switch |
| UI-27 | Sample API client app | n/a | `apiclient-sample` has fixed colours and an English label; it is a CI fixture, not a shipped screen. | `apiclient-sample/.../SampleActivity.kt:44-62` | P3 | deferred: out of scope (test fixture) |
| UI-28 | Settings theme-card preview | all preview palettes · 320 dp phone and large font | A preview has about 102 dp after horizontal padding. The 19-column filename sample takes 114 dp at default font scale and roughly 171 dp at 1.5× linear scale. The old single-line renderer cuts the filenames off. | `SettingsScreen.kt:382-392,444-470` (base), bundled JetBrains Mono 600/1000-em glyph advance; new frame target `audit-theme-preview-*-320.png` | P3 | fixed: allow preview lines and theme titles to wrap; text range test checks that all sample filenames are intact |
| UI-29 | Android build of the original audit revision | all | Kotlin rejects the original fix's `vararg backgrounds: Color` because Compose Color is a value class. Android CI could not assemble or run unit tests, so both emulator jobs were skipped. | [Android compilation log](https://github.com/FerraStack/ferrux/actions/runs/46979849436/job/143817531095) | P1 | fixed in code: fixed-arity contrast helper; compilation and emulator runs must be verified on the published revision |


## Checked and fine

- Back handling: Back dismisses the focused Settings dialog or closes the drawer; selection mode and the
  link menu consume Back first (`TerminalView.kt` `onKeyPreIme`).
- Rotation: the Activity handles `orientation|screenSize|…` itself, so rotating does not
  recreate it; Settings' open state is saved (`rememberSaveable`).
- Edge-to-edge: the terminal screen, setup and settings apply `safeDrawing` (status bar, cut-outs,
  navigation bar, keyboard); the OSC 52 snackbar shrinks the terminal instead of covering the prompt.
- Dead buttons: none found; every button, switch and menu item has an action.
- Touch targets elsewhere: drawer ✕ and ⋮ are 48 dp `IconButton`s; settings rows are ≥ 56 dp.
- Notification: channel, two actions, public visibility, one text line (see UI-11).

## Observed, not a UI bug

- In `27-terminal-solarized-light.png` the shell prompt's `$` is invisible: the test shell
  draws it in the palette's bright white, which in Solarized Light equals the background.

## Regression evidence to collect in CI

The earlier reviewed head has no emulator artifacts. The light and dark API 35
phone frames from the base-matched [baseline run](https://github.com/FerraStack/ferrux/actions/runs/44910653170)
were opened. The table names target frames on the next successful head, not
already published or inspected results. The review gate must reopen those
frames before merge. English is the only shipped UI language. Selected theme cards
are captured in all six palettes on the Pixel profile. The paired matrix uses Nord
and Solarized Light, the only light palette, and contrast tests cover all six.

| Fixed | Assertion and frames (API 35 unless noted) |
|-------|--------------------------------------------|
| UI-01, UI-04, UI-16, UI-17 | `ThemeContrastTest` checks all six palettes, including the actual selected card, segment and drawer fills and selected/unselected badge paints for exit 0, failure and signal. `26-settings-*.png`, `audit-settings-segment-*.png`, `audit-exit-badges-selected-{0,3}-*.png`. |
| UI-02, UI-03 | `scripts/ci-ui-audit.sh` checks real OSC 52 during Settings, fresh accessibility and grid dumps, taps at both edges, keyboard traversal, no IME leak, Allow/Dismiss after close and positive control for typing on the same terminal view. `25b-settings-end.png`, `audit-settings-{modal,clipboard-after,end}-*.png`. |
| UI-05, UI-28 | `NarrowTextLayoutTest` checks text ranges and ellipsis at scale 1.5 (API 30/35). `ExtraKeysAccessibilityTest` checks the cell height. `audit-keys-*.png` on API 30 and 35 at 320, 340 and 360 dp, both presets with locked CTRL. API 35 also captures all six preview cards in both palettes at those widths (`audit-theme-preview-*.png`). |
| UI-06 | `audit-native-missing-fallback-dark.png` is the shipped error composable with a debug-only missing-library fixture. There is no reachable light version when the native catalogue is absent. |
| UI-07 | 9–10 sessions in a 640 dp-wide landscape window, with 64–160 dp of usable height above the real IME. Scroll to and tap both actions. `audit-drawer-ime-{new,settings}-*.png`. |
| UI-08, UI-10, UI-18 | `SettingsScreenTest`, `ExtraKeysAccessibilityTest`, plus the terminal and drawer UI-tree checks in `scripts/ci-screenshots.sh`. The emulator's accessibility tree is exercised, not a manual TalkBack session. |
| UI-09 | Check draft and focus after a system font-scale change recreates the Activity in step 27. `27b-rename-recreated.png`, paired `audit-rename-*.png`. |
| UI-11 | `NotificationTextTest`; use two exited sessions, a wake lock and the actual sample client's keep-alive to check the expanded long summary in light/dark System UI. `audit-notification-expanded-*.png`. |
| UI-12 | Tap 2 dp outside the visible jump button and assert a return to live output. `audit-jump-target-*.png`. |
| UI-13 | `ExitedSessionTest`; at 360 dp and 24 sp check exit 0/3 and dedicated lines for restart/close. `audit-exit{0,3}-360-*.png`. |
| UI-14 | `audit-settings-landscape-*.png` and `audit-settings-tablet-*.png`. The tablet check verifies the list's 640 dp width and centring at 1000×1200 dp. |
| UI-15 | `audit-first-activity-frame-*.png` is captured immediately after the Activity launch command returns and the check reads the system bar appearance bits. It is not the OS splash or a recording of every compositor frame. |
