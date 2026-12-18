# Third-party notices

## Clipboard image input

Image paste uses `pasteboard` `0.6.2` (Apache License 2.0), with `uuid`
`4.6.0` (MIT License) and `fixnum` `1.1.1` (BSD 3-Clause).
The macOS AppKit reader uses `ffi` `2.2.0` (BSD 3-Clause) to keep image paste
available in local development builds. AppKit is supplied by macOS.
Clipboard content is read only after the user pastes into the composer; no
clipboard polling or external processing is used.

- https://pub.dev/packages/pasteboard
- https://pub.dev/packages/uuid
- https://pub.dev/packages/fixnum
- https://pub.dev/packages/ffi

The macOS file chooser uses AppKit and is built with Dart packages
[`hooks` 2.0.2](https://pub.dev/packages/hooks) and
[`code_assets` 1.2.1](https://pub.dev/packages/code_assets), both under
the BSD 3-Clause license (copyright 2025, the Dart project authors).

## Conversation Markdown and README rendering

Replies are rendered locally using `flutter_markdown_plus` version `1.1.0`
(BSD 3-Clause, copyright The Flutter Authors and contributors) and `markdown`
version `7.3.1` (BSD 3-Clause, copyright 2012 the Dart project authors).
The README renderer uses the same Markdown parser. Conversation content is not
sent to a rendering service. Markdown image references are shown as links;
resources are not fetched automatically.

- Renderer: https://pub.dev/packages/flutter_markdown_plus
- Parser: https://github.com/dart-lang/tools/tree/main/pkgs/markdown
- Parser license text: `docs/readme-viewer/markdown-LICENSE.txt` at the repository root.
- Full runtime licenses: Flutter's generated license registry, in Documentation → About and license.

## External links

Links open through the host system using these BSD 3-Clause licensed Flutter
packages (copyright The Flutter Authors):

| Package | Version |
| --- | --- |
| `url_launcher` | `6.3.3` |
| `url_launcher_android` | `6.3.35` |
| `url_launcher_ios` | `6.4.2` |
| `url_launcher_linux` | `3.2.3` |
| `url_launcher_macos` | `3.2.6` |
| `url_launcher_platform_interface` | `2.3.2` |
| `url_launcher_web` | `2.4.3` |
| `url_launcher_windows` | `3.1.7` |

Source and licenses: https://github.com/flutter/packages/tree/main/packages/url_launcher.
Versions and checksums are recorded in `frontend/pubspec.lock`.
The Android implementation also declares AndroidX Core `1.17.0`, Annotation
`1.10.0` and Browser `1.9.0`, published under the Apache License 2.0:
https://android.googlesource.com/platform/frameworks/support/.

## Native Codex terminal

The Flutter terminal uses these packages. Their complete licenses are included
in Flutter's generated license registry, available from Documentation → About
and license. No code from the Codex CLI is embedded in the Android application;
the workstation runs its own installed CLI as a peer of its existing daemon.

| Package | Version | License |
| --- | --- | --- |
| `xterm2` | `5.6.0` | MIT, copyright 2020 xuty |
| `xterm2_core` | `1.1.0` | MIT, copyright 2020 xuty |
| `zmodem` | `0.0.6` | MIT, copyright 2023 xuty |
| `equatable` | `2.1.0` | MIT, copyright 2026 Felix Angelov |
| `convert` | `3.1.2` | BSD 3-Clause, copyright 2015 The Dart project authors |
| `quiver` | `3.2.2` | Apache License 2.0 |

Sources: https://pub.dev/packages/xterm2, https://pub.dev/packages/xterm2_core,
https://pub.dev/packages/zmodem, https://pub.dev/packages/equatable,
https://pub.dev/packages/convert and https://pub.dev/packages/quiver.

The backend's PTY host uses Python 3 standard-library modules (`pty`, `termios`,
`fcntl`, `select`), supplied by the workstation. Python itself is not bundled.

## Appearance icons

The light and dark mode switch uses the sun and crescent icons from
[cupertino_icons 1.0.9](https://pub.dev/packages/cupertino_icons/versions/1.0.9)
(MIT License, copyright 2016 Vladimir Kharlampidi).

## Flutter localizations

The interface uses `flutter_localizations` from the installed Flutter SDK for
French and English Material, Cupertino and widget translations. It adds no
external translation service. Its `intl` dependency was already included.

- Project: https://github.com/flutter/flutter/tree/master/packages/flutter_localizations
- License: BSD 3-Clause License (Flutter SDK)
- Copyright © The Flutter Authors

## Local Codex console connection

The backend uses `golang.org/x/net/websocket` version `v0.39.0` to connect
to the existing Codex daemon over a local Unix socket. This module was already
present as a transitive dependency and is now also used directly.

- Project: https://go.googlesource.com/net/
- License: BSD 3-Clause License
- Copyright © The Go Authors

## Firebase Cloud Messaging

Codex Bridge uses the following FlutterFire packages to receive filtered
Android push messages without keeping the application, its VPN, or an HTTP
stream active in the background:

- `_flutterfire_internals` version `1.3.77`;
- `firebase_core` version `4.14.0`;
- `firebase_core_platform_interface` version `8.1.1`;
- `firebase_core_web` version `3.11.0`;
- `firebase_messaging` version `16.6.0`;
- `firebase_messaging_platform_interface` version `4.10.0`;
- `firebase_messaging_web` version `4.2.5`.

- Project: https://github.com/firebase/flutterfire
- License: BSD 3-Clause License
- Copyright © 2017 The Chromium Authors

The Android application consequently includes the Firebase Android SDK,
published at https://github.com/firebase/firebase-android-sdk under the Apache
License 2.0. Message transport is provided by Firebase Cloud Messaging and is
subject to the Google APIs Terms of Service.

## Mobile QR code scanner

Codex Bridge uses `mobile_scanner` version `7.4.0` to scan enrollment QR
codes with the Android camera.

- Project: https://github.com/juliansteenbakker/mobile_scanner
- License: BSD 3-Clause License

The Android implementation uses the bundled Google ML Kit barcode scanner so
enrollment works without downloading a scanner component on first use.

It consequently includes:

- Google ML Kit Barcode Scanning, governed by the Google APIs Terms of Service
  and the ML Kit Terms: https://developers.google.com/ml-kit/terms
- AndroidX CameraX, licensed under the Apache License 2.0:
  https://github.com/androidx/androidx

ML Kit processes camera images and scan results on-device. Its SDK may send
device, application and performance metrics to Google as described at
https://developers.google.com/ml-kit/android-data-disclosure.

## QR code encoder

The Codex Bridge backend uses `github.com/skip2/go-qrcode` version
`v0.0.0-20200617195104-da1b6568686e` to render enrollment QR codes directly in
the terminal.

- Project: https://github.com/skip2/go-qrcode
- License: MIT License
- Copyright © 2014 Tom Harwood

## WireGuard Android tunnel library

Codex Bridge embeds `com.wireguard.android:tunnel` version `1.0.20260102`.

- Project: https://www.wireguard.com/
- Source: https://git.zx2c4.com/wireguard-android/
- License: Apache License 2.0

Copyright © WireGuard LLC. Licensed under the Apache License, Version 2.0.

## WireGuard userspace backend

The Codex Bridge backend embeds `wireguard-go` and its userspace TCP/IP stack.

- WireGuard Go `v0.0.0-20260522210424-ecfc5a8d5446`:
  https://git.zx2c4.com/wireguard-go/ — MIT License
- gVisor netstack `v0.0.0-20250503011706-39ed1f5ac29c`:
  https://github.com/google/gvisor/ — Apache License 2.0
- WireGuard control types `v0.0.0-20241231184526-a9ab2273dd10`:
  https://github.com/WireGuard/wgctrl-go — BSD-style license

The complete dependency graph and checksums are recorded in the source
distribution’s `backend/go.mod` and `backend/go.sum`.

## Nunito Sans

- Typeface: Nunito Sans, from the Connectiva/MyPBX resources.
- License: SIL Open Font License 1.1.
- Copyright: The Nunito Sans Project Authors.
- License text: `assets/fonts/OFL.txt`.
- The font is bundled locally; no runtime font service is used.

## Connectiva resources and Cake design

The semantic theme model and palette are reused from the neighbouring
`cake_pbx` project at the owner's request. The Codex Bridge icon is newly
generated and its wordmark uses outlined Nunito Sans typography.

## Release automation and desktop packaging

The GitHub Actions workflow uses these MIT-licensed build tools. Exact commits
and their upstream license texts are preserved in `.github/actions.lock.json`
and `.github/licenses/`: `actions/checkout` v6, `actions/setup-go` v6,
`actions/setup-java` v5, `actions/upload-artifact` v6,
`actions/download-artifact` v6, and `subosito/flutter-action` v2.
The workflow pins Flutter 3.47.1, Go 1.26.5 and Java 17. These build tools are
not application runtime dependencies.

Windows installers use Inno Setup 6, under the Inno Setup License, copyright
1997–2026 Jordan Russell and portions copyright 2000–2026 Martijn Laan.
Its original installer engine notices are preserved.
License: https://jrsoftware.org/files/is/license.txt

Windows bundles include application-local Microsoft Visual C++ runtime DLLs
from the build host's licensed Visual Studio installation. Those redistributable
files remain subject to Microsoft Software License Terms, not the project's
GPL license. CMake's `InstallRequiredSystemLibraries` supplies the runtime files.
Redistribution terms: https://learn.microsoft.com/en-us/cpp/windows/redistributing-visual-cpp-files

Native Flutter runners and SDK components retain the Flutter/Dart BSD licenses.
Desktop plugin licenses remain available in Flutter's license registry and in
the locked dependency graph. No personal signing certificate, keystore password
or Apple account credential is included in source or public packages.

## Native Windows host

The Windows host uses `golang.org/x/sys/windows` v0.32.0 under the BSD
3-Clause license for ConPTY, process management, console modes and access
control. Its Go Authors license text is reproduced below with x/image.

## Bridge image thumbnails

The Go bridge uses `golang.org/x/image` v0.25.0 (BSD 3-Clause) to decode WebP and scale uploaded images.

Copyright 2009 The Go Authors.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
   * Neither the name of Google LLC nor the names of its
contributors may be used to endorse or promote products derived from
this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

## Build wrapper and Ubuntu system packages

The Gradle wrapper is distributed under Apache License 2.0. Its distribution
version is pinned in `frontend/android/gradle/wrapper/gradle-wrapper.properties`.

On Ubuntu the package manager installs the system libraries separately. The
client uses libglvnd (libegl1, libgles2 and libgl1, MIT-style licenses),
Mesa (libegl-mesa0 and libgl1-mesa-dri, primarily MIT-style licenses) and
GNOME Keyring (GPL/LGPL components) through GTK, Flutter and libsecret.
See `/usr/share/doc/<package>/copyright` on the target system for the applicable
notices and component-specific terms. These packages are not embedded in the
client archive.
