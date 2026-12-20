# Contributing to Ferrux

Thanks for helping. Some ground rules:

- **License.** Contributions are Apache-2.0. **Do not copy code from termux-app**
  or other GPL projects. Reading Apache- or MIT-licensed projects such as
  termux-exec and alacritty is fine; credit them where an idea came from.
  New source files start with `SPDX-License-Identifier: Apache-2.0`.
- **Where code goes.** Logic belongs in the Rust crates. Kotlin should only do
  what needs an Android framework API: Views and IME, services, notifications
  and intents. `ferrux-term`, `ferrux-pty` and `ferrux-session` must stay free
  of Android dependencies, because Ferride reuses them.
- **Before you push**, run:
  ```sh
  cargo fmt --all
  cargo clippy --workspace --all-targets -- -D warnings
  cargo test --workspace
  ```
  CI runs these checks too, along with the Android build and emulator screenshots.
- **Commits** use [Conventional Commits](https://www.conventionalcommits.org/)
  (`feat(term): …`, `fix(pty): …`, `ci: …`). Keep pull requests focused.
- **Design changes** that touch architecture (engine, renderer, IPC, package
  layout) should get an issue first. Reference
  [docs/RESEARCH.md](docs/RESEARCH.md) where it applies.

## Offline notices

After changing registry dependencies, run `python3 scripts/rust-notices.py` with
Python 3.11 or newer and review the changed notices. The script reads archives
matching Cargo.lock, including build tools, and retrieves any missing originals
from crates.io. If a crate omits its license text, review the license in its
upstream revision and add the pinned source and digest to `EXTRA`.

## Debug builds

Anything not signed with the release key (every `debug` build, and the release
variant under `-Pferrux.signReleaseWithDebugKey`) is a separate app:
applicationId `dev.ferrux.debug`, version suffix `-debug`, launcher label
"Ferrux (debug)". It installs beside a released Ferrux and cannot take its place
or block its next update.

Ferrux's packages are compiled for `/data/data/dev.ferrux/files/usr`, so a
`dev.ferrux.debug` install has no Linux environment: it offers no first-run setup
and its sessions run Android's `/system/bin/sh`.

- **Emulator test APK:**
  `./gradlew :app:assembleDebug -Pferrux.emulatorTestApk=true` keeps `dev.ferrux`,
  so the environment works, and packages x86_64 only. CI's emulator jobs (and
  Ferride's cross-app test) use this build. It is signed with a debug key, and
  x86_64 Android devices, including Chromebooks, can install it; it would then
  block the update to a released Ferrux. It is for CI emulators only. The CI
  artifacts that hold it expire after one day.
- **On a phone**, with the environment: use a release build signed with your own
  keystore (`KEYSTORE_PATH`, `STORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`). It
  has the id `dev.ferrux`, so uninstall a released Ferrux first.
- **Clients** (Ferride, `ferrux-client`) talk to `dev.ferrux` by default, also in
  their debug builds; none of them binds `dev.ferrux.debug` unless it passes that
  package name and requests `dev.ferrux.debug.permission.API` itself.
