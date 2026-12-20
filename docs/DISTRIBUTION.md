# Distribution checks

## Android app and terminal library

The terminal emulator core uses [Alacritty](https://github.com/alacritty/alacritty).
The Ferrux PTY, Android UI and IPC have their own sources in this repository.
[Termux](https://github.com/termux/termux-app) inspired the interaction and
package layout. Its [app license](https://github.com/termux/termux-app/blob/master/LICENSE.md)
is GPLv3-only with file-specific exceptions. This credit gives no permission
to import that app's code, icons or translations into the Apache-licensed app.
Review the original file and license before adding any such material.

The terminal AAR carries the [JetBrains Mono license](../android/terminal-view/licenses/JetBrainsMono-OFL.txt)
with the fonts. The app shows it alongside [NOTICE](../NOTICE) and [LICENSE](../LICENSE)
in Settings. The AAR and APK also include searchable Rust license texts and
versioned links to crate sources. See [regeneration instructions](../CONTRIBUTING.md#offline-notices).
When updating a credit, update the matching text in
`android/app/src/main/assets/licenses`. CI compares those bytes in the APK.

## Separate package distribution

[The build repository](https://github.com/FerraStack/ferrux-packages/blob/main/FERRUX.md)
forks the Google Play Termux package build. Follow [its license](https://github.com/FerraStack/ferrux-packages/blob/main/LICENSE.md)
and the licenses of individual packages and patches. The app license does not replace them.

The [package index](package-sources/README.md) maps both app-pinned bootstraps and
the 2026-12-10 APT snapshots to specific upstream inputs and build trees.
Update the index when the pinned archives change. Match the ZIPs against
the pins in `crates/ferrux-env/src/bootstrap.rs`, and match the .deb files by
SHA-256 against the appropriate `InRelease` and `Packages`. A rolling repository
can change without an Android app update. Keep old snapshots available.

The setup screen and Settings both offer the source index. If there is no
browser on the device, the link is selectable so it can be copied.

For each architecture, keep the binary manifest, exact corresponding upstream
source, modifications, notices and scripts used to build and install each covered
package. Do this for the bootstrap and for the rolling APT repository, including
transitive dependencies. Check source URLs from outside the maintainer account.
For packages distributed using [GPLv3 section 6(d)](https://opensource.org/license/gpl-3.0),
offer equivalent source access at no extra charge next to the binaries, with clear
directions if a different server hosts it. Keep the versioned source available
for as long as required. A moving recipe branch or an archive of recipes alone
does not establish that the corresponding source is available. Audit GPLv2, LGPL,
permissive notices and other package-specific conditions individually.

For an existing distribution, record gaps against the exact release tag before
publishing replacements. The checks in the Android repository verify APK assets
only. They cannot certify the contents of a separate package repository.
