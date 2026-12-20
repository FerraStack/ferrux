<div align="center">

<img src="branding/icon/icon-512.png" width="128" alt="Ferrux logo">

# Ferrux

**A real Linux terminal on your Android phone: bash, apt packages and multiple sessions.**

[![Latest release](https://img.shields.io/github/v/release/FerraStack/ferrux)](https://github.com/FerraStack/ferrux/releases/latest)
[![License](https://img.shields.io/github/license/FerraStack/ferrux)](LICENSE)
[![CI](https://github.com/FerraStack/ferrux/actions/workflows/ci.yml/badge.svg)](https://github.com/FerraStack/ferrux/actions/workflows/ci.yml)

<a href="https://github.com/FerraStack/ferrux/releases/latest"><img src="https://img.shields.io/badge/Download-latest%20APK-FF5A2B?style=for-the-badge&logo=android&logoColor=white" height="48" alt="Download the latest APK"></a>

Android 11 or newer · arm64-v8a or x86_64 · free and open source (Apache-2.0)

<img src="docs/screenshots/shell-dark.png" width="200" alt="A bash session with the extra-keys row">
<img src="docs/screenshots/colors-dark.png" width="200" alt="256 colours, truecolor and text styles">
<img src="docs/screenshots/solarized-light.png" width="200" alt="The Solarized Light theme">
<img src="docs/screenshots/settings-dark.png" width="200" alt="Settings with live theme previews">

<sub>Screenshots from the app running on the CI emulator.</sub>

</div>

## Download

### ⬇️ [Get the latest release](https://github.com/FerraStack/ferrux/releases/latest)

**On a phone, download `ferrux-<version>.apk`.** This one file carries the arm64-v8a build for phones
and tablets and the x86_64 build for emulators and Chromebooks. It needs **Android 11 or newer**;
32-bit devices aren't supported.

| Other release files | What they are |
|---|---|
| `ferrux-<version>.aab` | App-store bundle; **not installable** on a device |
| `SHA256SUMS` | Checksums, see [Verify your download](#verify-your-download) |
| `ferrux-package-sources-2026.12.10.tar` and its `.sha256` file | [Build scripts, patches and upstream sources](docs/package-sources/README.md) for the optional Linux environment in the 1.2.0 release |

### Install

1. On your phone, open the [latest release](https://github.com/FerraStack/ferrux/releases/latest) and download `ferrux-<version>.apk`.
2. Open the downloaded file. If Android asks, allow your browser or file manager to
   **install unknown apps**, then go back.
3. Tap **Install**, then **Open**.

On first run Ferrux downloads its Linux environment, so you need a network connection.

### Update

To update, install the new APK over the old one. If Android says the package conflicts with an
existing one, you have a non-release (development) build installed — uninstall it first; in-app
data is lost.

**Ferrux 1.0.0 was signed with a development key; if you have 1.0.0, uninstall it before installing
a newer version.** Copy anything you want to keep out of Ferrux first (push it to a remote, for
example): uninstalling deletes the whole Linux environment, including your home directory.

### Verify your download

Each release carries a `SHA256SUMS` file next to the APK. With both in one folder:

```sh
sha256sum --check --ignore-missing SHA256SUMS
```

To check who signed it, run `apksigner verify --print-certs` on the APK (from the Android SDK
build tools). The certificate SHA-256 digest of the current release is:

```
69feea703d182ad6190b761c674ed15646a09c63892a87c9ac6908ede658fb83
```

## Features

- **A Linux environment in an app**: `bash`, `apt` and `pkg install`, with packages from
  [FerraStack/ferrux-packages](https://github.com/FerraStack/ferrux-packages).
- **Multiple sessions** in a side drawer: rename them, reorder them, and keep them running behind a
  foreground-service notification.
- **Touch-first terminal**: an extra-keys row with Ctrl, Alt and arrows, pinch to zoom, kinetic
  scrollback, and text selection with handles.
- **Full terminal behaviour**: 256 colours and truecolor, tappable links, mouse reporting, and OSC 52
  clipboard writes that ask you first.
- **Six themes**, three cursor shapes, adjustable font size and bell.
- **Hardware keyboard and screen reader support** (TalkBack, Switch Access).
- **Works with [Ferride](https://github.com/FerraStack/ferride)**, the FerraStack code editor.

## About

Ferrux is a terminal emulator and Linux environment for Android, in the spirit of
[Termux](https://termux.dev), built as a **Rust core with a thin Kotlin shell**.
It is part of [FerraStack](https://github.com/FerraStack). Ferride, the FerraStack
code editor, reuses Ferrux's terminal crates and talks to Ferrux over a Binder
service.

On first run the app downloads a bootstrap (bash, apt, coreutils) into
`/data/data/dev.ferrux/files/usr`; sessions run `bash` through the system linker,
and `pkg install` installs packages from
[FerraStack/ferrux-packages](https://github.com/FerraStack/ferrux-packages). See
[docs/PACKAGES.md](docs/PACKAGES.md) for packages and
[docs/RESEARCH.md](docs/RESEARCH.md) for the architecture and design notes.

## Using Ferrux

The app opens straight into a shell, with the terminal edge to edge. The extra-keys
row sits above the soft keyboard. A single tap on CTRL or ALT applies it to the next
key; a double tap locks it. The arrow and page keys repeat while held. To open the
session drawer, swipe from the left edge or tap ☰. In the drawer, a session's ⋮ menu
renames it or moves it up or down; a name you give it stays, whatever title the program
sets (leave it empty to go back to the program's title). With TalkBack or Switch Access,
CTRL and ALT are switches that announce their state (off, on for the next key, or
locked), keys have spoken names ("Escape", "Up arrow", "Slash"), and every key can be
activated.

Selecting text works like in a text field:

- Long-press a word to select it, then keep dragging to extend the selection word by word.
  URLs and `path/file.rs:10:5` count as one word.
- Double-tap selects a word and triple-tap selects the line, following soft wraps.
- Drag either handle to adjust the selection. Dragging past the top or bottom edge scrolls.
- The floating toolbar offers Copy, Open link, Paste, Select all and Share. Open link
  appears for OSC 8 hyperlinks and for a selected URL, and it opens only `http(s)`,
  `mailto` and similar schemes.
- A copied line never includes its trailing newline, so pasting it into a shell doesn't
  run it.
- Long-press blank space to Paste or Select all. On a hardware keyboard, Ctrl+Shift+C
  copies and Ctrl+Shift+V pastes.
- Tap or press Back to end the selection.

Links get a faint underline: OSC 8 hyperlinks, and URLs found in the output (`http(s)`, `ftp`,
`ssh`, `file`, `mailto` and `www.`). Ferrux reads URLs across wrapped lines and leaves out
sentence punctuation and unbalanced brackets. Tap a link for Open link (safe schemes only)
and Copy link. For an OSC 8 link the menu shows its target, not its text.

Scrolling:

- Swipe to scroll through the scrollback (10 000 lines). A fling keeps going after you
  lift your finger, and touching the screen stops it.
- A thin scrollbar shows where you are. A round ↓ button in the corner returns to the
  live screen, and so does typing.
- In full-screen programs on the alternate screen (`less`, `vim`, `htop`), a swipe
  sends Up/Down arrow keys (DECSET 1007).
- If the program turned on mouse reporting (DECSET 1000/1002/1003, in X10, UTF-8 or SGR
  encoding), a swipe sends wheel events and a tap is a left click.
- Mouse wheels and trackpads scroll 3 lines per notch.
- When the soft keyboard opens, lines at the top move into the scrollback so the cursor
  stays visible. When it closes, they come back, but output from before a `clear` stays
  in the scrollback.

A program can write the clipboard with OSC 52 (`printf "\e]52;c;<base64>\a"`), as tmux, vim and
ssh sessions do. Any program can, even `cat` of an untrusted file, so Ferrux asks
first: "Session 1 wants to copy 8 characters to the clipboard". The question appears below
the terminal, which shrinks while it is shown, so it never covers the line you are typing
on. To allow or deny these writes without asking, change the setting in Settings. Writes
over 1 MiB are ignored.

Pinch to zoom, or press Ctrl+Alt+= / Ctrl+Alt+- on a hardware keyboard. The font size
is saved. Also on a hardware keyboard, as in Termux: Ctrl+Alt+C opens a new session,
Ctrl+Alt+↑ / ↓ (or P / N) switch to the previous / next one, and Ctrl+Alt+1…9 jump to
a session. Switching to another app and back keeps the terminal as it was, including the
soft keyboard.

With TalkBack, the terminal reads like a page of text: explore by touch or swipe to hear
it line by line, and read a line by character or word. New output is announced
politely once the screen is quiet (the latest lines, not what you typed).

When a shell exits with an error, its session stays open with its last output and a
notice: press Enter to start a new shell in the same directory, or swipe across the
terminal (or press Esc) to close it. The drawer marks such sessions with their exit
code. A clean `exit` closes the session.

The bundled font is [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono) 2.304
under the SIL Open Font License 1.1, in
[`android/terminal-view/licenses/JetBrainsMono-OFL.txt`](android/terminal-view/licenses/JetBrainsMono-OFL.txt).
Ligatures are turned off so every glyph stays in its own cell.

The default palette is **Ferrux Night**:

| Index | Colour  | Normal    | Bright    |
|-------|---------|-----------|-----------|
| 0 / 8 | black   | `#1C2029` | `#4E5666` |
| 1 / 9 | red     | `#F0717A` | `#FF8E96` |
| 2 / 10| green   | `#9BD68A` | `#B6EBA3` |
| 3 / 11| yellow  | `#EBC47A` | `#F7D99B` |
| 4 / 12| blue    | `#6CB4F5` | `#92CBFF` |
| 5 / 13| magenta | `#C79BF2` | `#DDB8FF` |
| 6 / 14| cyan    | `#5FD1C9` | `#8CE6DF` |
| 7 / 15| white   | `#C9D1DC` | `#F2F5F9` |

- Foreground is `#D6DCE5`, background `#0E1116`, cursor `#F29E4C` and selection `#264166`.
- Entries 16–255 are the standard xterm colour cube and grayscale ramp.
- Source: `crates/ferrux-term/src/color.rs`.

Five more themes are bundled: Gruvbox Dark, Nord, Dracula, Solarized Dark and Solarized
Light. The app's chrome (extra keys, drawer, Settings, system bars) takes its colours from
the current theme.

### Settings

To open Settings, open the session drawer and tap **Settings**. Every change applies at
once and is kept across restarts:

- **Colour theme**: each theme shows a live preview with a prompt, `ls` colours, a diff,
  a selection and the cursor.
- **Font size**: 8–24 sp, with a slider or the A/A buttons. Pinch zoom changes the same
  setting.
- **Cursor**: block, underline or bar, and blinking or steady. A program can still choose
  its own cursor (DECSCUSR).
- **Extra keys**: two rows, one row or hidden. When they are hidden, swipe from the left
  edge to open the drawer. Custom layouts (JSON) will come later.
- **Bell**: vibrate, beep or silent.
- **Keep screen on** while a terminal is on screen.
- **Close sessions that exit cleanly** (on by default). When it is off, a session whose shell
  exits with 0 stays open, like a failed one.
- **Programs copying to the clipboard** (OSC 52): ask, allow or deny.

## Architecture

```
┌──────────────────────────── Android app (Kotlin) ─────────────────────────────┐
│ app/            MainActivity (Compose drawer, title bar, extra-keys row)      │
│                 FerruxService (foreground service, specialUse) owning         │
│                 SessionManager (event thread → titles, bell, exit, redraw)    │
│                 FerruxAppNative: Ferrux-only natives (env, shell, spawn)      │
│ terminal-view/  TerminalView: Canvas renderer, InputConnection (IME),         │
│                 hardware keys, pinch-zoom, scrollback. No Compose deps.       │
│                 TerminalNative: the terminal JNI surface (reusable)           │
└───────────────────────────────────────┬───────────────────────────────────────┘
                                        │ JNI (snapshot as int[], key codes, events)
┌───────────────────────────────────────▼───────────────────────────────────────┐
│ libferrux.so   crates/ferrux-android  JNI_OnLoad + Ferrux app natives         │
│ crates/ferrux-jni-core terminal natives (RegisterNatives), shared manager,    │
│                        attach-fd; no ferrux-env. Also in libferruxterm.so     │
├───────────────────────────────────────────────────────────────────────────────┤
│ crates/ferrux-session  session registry, one poll(2) I/O thread, per-pid      │
│                        waiter threads, input queues, change notifications     │
│ crates/ferrux-term     VT engine facade over alacritty_terminal: feed bytes,  │
│                        snapshot/damage, key + paste encoding, OSC events      │
│ crates/ferrux-pty      openpt + fork/exec (async-signal-safe child), resize,  │
│                        exec modes Direct | Linker (/system/bin/linker64)      │
│ crates/ferrux-env      package/prefix constants, layout, session env,         │
│                        bootstrap installer (verify, extract, atomic rename)   │
└───────────────────────────────────────────────────────────────────────────────┘
```

`ferrux-term`, `ferrux-pty` and `ferrux-session` have no Android dependencies and
are tested on Linux. Other apps (Ferride, API clients) reuse the terminal through
`terminal-view` and `ferrux-jni-core` without Ferrux's environment; see
[docs/REUSE.md](docs/REUSE.md). The renderer is a Kotlin `Canvas` for now; the wgpu renderer
(`ferrux-render`) is an M0 spike.


### Package name and prefix

The application id is **`dev.ferrux`**, so the prefix is
`/data/data/dev.ferrux/files/usr`. It is defined in two places that must agree:

- `crates/ferrux-env/src/lib.rs`: the `app_package!()` macro and `APP_PACKAGE`
- `android/gradle.properties`: `ferrux.applicationId`

### Ferrux API (for Ferride and other FerraStack apps)

Other FerraStack apps run programs and edit files inside Ferrux through
`FerruxApiService`, an exported AIDL service guarded by
`dev.ferrux.permission.API` (`signature|knownSigner`). The design and the full
contract are in [docs/API.md](docs/API.md). The published Ferride and Ferrux
apps use separate signing keys, so the connection needs Android 12 or later.
On Android 11 the terminal works on its own. Clients on that version must
share the Ferrux signing key.

For a multi-file project, open Ferrux Home in Ferride and long-press a folder.
Choose **Open as Project** to use it as the workspace for the terminal and
language servers. See [the editor setup guide](https://github.com/FerraStack/ferride/blob/main/docs/LOCAL-CODING.md)
for server installation and runtime requirements.

- `crates/ferrux-host`: spawning with pipes or a PTY, process ownership and
  cleanup, and file operations confined to `$HOME`. It is platform-neutral and
  tested on Linux.
- `android/api`: the AIDL interface plus `ferrux-client`, a Kotlin library
  with coroutine wrappers. It is published to GitHub Packages as
  `dev.ferrux:ferrux-client`, next to `dev.ferrux:terminal-view`; see
  [docs/REUSE.md](docs/REUSE.md#publishing).
- The trusted signing-certificate digests are in
  [`android/api-signers.properties`](android/api-signers.properties), plus
  `-Pferrux.api.knownSigners=…` for local builds and CI.

## Building

### Rust core (Linux or macOS)

```sh
cargo fmt --all --check
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
```

The tests spawn real `/bin/sh` processes through a pty and check the terminal grid.

### Android APK

Requirements:

- JDK 21. Gradle 9.9 also starts on newer JDKs, but CI uses 21.
- Android SDK with `platforms;android-37.0` (compileSdk 37; targetSdk is 36), `build-tools;36.0.0` and
  `ndk;30.0.16248370`.
- Rust targets and cargo-ndk:
  `rustup target add aarch64-linux-android x86_64-linux-android` and
  `cargo install cargo-ndk`.

```sh
echo "sdk.dir=$HOME/Android/Sdk" > android/local.properties
cd android
./gradlew assembleDebug        # runs cargo-ndk first (task :app:cargoNdkBuild)
# APK: android/app/build/outputs/apk/debug/app-debug.apk
```

To build the native library separately, run `scripts/build-native.sh`. Then pass
`-Pferrux.skipCargo=true` to Gradle; CI does it this way.

### CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) has three jobs:

- **rust**: fmt, clippy and tests.
- **android**: builds with cargo-ndk, checks 16 KB ELF alignment, runs `assembleDebug`
  and the JVM unit tests, and uploads the APK.
- **emulator** (pull requests and manual runs only) runs on two emulators:
  - **API 35 (Pixel 6):** launch, `echo`, `ls` and a colour test, the soft keyboard,
    two sessions in the drawer, CTRL (with the checked state and names that
    accessibility services read), and text selection: long press, double and
    triple tap, handle drag, Copy, Select all, Paste and OSC 8 hyperlinks; scrollback
    drag, fling, scrollbar and jump button; arrow keys on the alternate screen; mouse
    wheel and click reporting; switching apps (same session, view, zoom and keyboard);
    a process restart (saved zoom); exited sessions (notice, drawer badge,
    restart in the same directory, swipe to close, clean exit closes); the
    notification (session count, tap to open, Exit closes everything, wake lock);
    keep screen on; the screen reader (rows as text nodes, announced output); the
    Ctrl+Alt session shortcuts; renaming and reordering sessions; and the
    Settings screen (theme, font size, cursor, extra keys, bell, keep screen
    on, OSC 52).
  - **API 30:** launch and `echo` only.

  Each step is checked against the real terminal grid, read through a debug-only
  `DebugReceiver`, and against the UI tree via uiautomator. Logcat is scanned for
  Java and native crashes, and any failed check fails the job. Steps that only need
  a command typed send it through the terminal's own input path (a debug-only
  broadcast), so they don't depend on the soft keyboard's start-up timing. The echo
  and CTRL steps type with the real soft keyboard, but only once the input method
  reports it is shown and serving the terminal. The API 35 screenshots
  are pushed to the `ci-screenshots` branch and posted in one PR comment, which is
  updated on every run. Older runs for the same PR are pruned so only the latest
  run is retained on `ci-screenshots`.

## Roadmap

Milestones M1–M5 from [docs/RESEARCH.md §12](docs/RESEARCH.md#12-mvp-milestones)
shipped in v1.0.0 (core terminal and sessions, bootstrap and packages in
[FerraStack/ferrux-packages](https://github.com/FerraStack/ferrux-packages),
selection/links/settings, and the Ferride Binder API in
[docs/API.md](docs/API.md)). Future work includes shared API sessions
(`listSessions` / `attachSession`), custom extra-keys JSON layouts, and
evaluating the wgpu renderer (`ferrux-render`).

## License

Ferrux is an independent [Apache-2.0](LICENSE) terminal inspired by
[Termux](https://github.com/termux/termux-app). The terminal emulator uses
[Alacritty](https://github.com/alacritty/alacritty). See [NOTICE](NOTICE)
or **Settings → About Ferrux → Credits and licenses** for the offline texts.

The optional [package repository](https://github.com/FerraStack/ferrux-packages)
forks [the Termux Google Play package build](https://github.com/termux-play-store/termux-packages)
and supplies [termux-exec](https://github.com/termux-play-store/termux-exec).
Individual packages retain their licenses. Find [package sources and patches by version](docs/package-sources/README.md)
and consult the [distribution checks](docs/DISTRIBUTION.md) before updating packages.
