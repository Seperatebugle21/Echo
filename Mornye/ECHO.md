# Mornye inside Echo

This folder is [Mornye](https://github.com/mornyeapp/Mornye) at commit
`a5ee06b1ab1a385b0fb62167c609be3309a2a5a4` (version 5.5.1), licensed under
the LGPL-3.0 (see `LICENSE`, `COPYING` and `NOTICE`), embedded in Echo as a
Flutter module (add-to-app). Only what the iOS build needs was copied:
Android, desktop, tests and docs were left out, as was the encrypted Discord
SDK payload.

## What changed for Echo

- `pubspec.yaml` declares a Flutter `module` and depends on two local
  plugins:
  - `third_party/mornye_ios_host`: Mornye's `ios/Runner` (AppDelegate,
    backend bridge, folder picker, OAuth, background tasks, cast, Link,
    haptics, audio output, calendar, widget bridge) as a plugin that
    registers on the engine Echo creates. It talks to Echo through
    notifications (`MornyeHost…`).
  - `third_party/mornye_backend`: the Rust backend's UniFFI Swift bindings and
    static library as a pod (`MornyeBackend`), staged by
    `Scripts/build-mornye.sh`.
- `lib/services/echo_host.dart`: Mornye's Documents, Application Support,
  Library and Caches folders become `…/Mornye` inside Echo's container.
- The update check is skipped (Mornye updates with Echo), and the widget
  bridge accepts a `stop` command so Echo can take the audio back.
- `Extensions/`: the Home Screen widget and the Now Playing (Mornye Link)
  extension, built as Echo targets; their shared state files live in
  `third_party/mornye_ios_host/ios/Classes/Shared`. Mornye's widget files go
  to a `MornyePlayerWidget` folder in Echo's App Group.

Echo's side is in `Echo.swiftpm/Echo/Mornye/`.

## Building

On a Mac with Xcode, CocoaPods, Rust and Flutter 3.50.1 (see `.fvmrc`):

```bash
Scripts/build-mornye.sh
ECHO_WITH_MORNYE=YES xcodegen generate
```

The script builds the Rust backend, runs `flutter build ios-framework`, and
writes `Mornye/build/xcodegen.yml`, which links and embeds the frameworks in
Echo. The Now Playing extension is added when the SDK is iOS 27 or later.

## Updating Mornye

Copy the new release over this folder (keeping the changes above), run
`flutter pub get` and `flutter analyze`, update `MornyeVersion` in Echo's
`Info.plist`, and diff `ios/Runner` against `third_party/mornye_ios_host`.
