# Echo

A native music and podcast player for iPhone and iPad, built with Swift and SwiftUI.

Echo brings your local music collection, podcast subscriptions, and audio discovery into one app. Organize your library, transfer Spotify playlists, download audio for offline listening, and control playback from your Home Screen.

This README describes the **Widget** branch. Echo requires **iOS or iPadOS 26.0 or later**.

## Echo for Windows

A Windows 11 version of Echo with the same design (Liquid Glass, Now Playing, Home, Library, Fetch with yt-dlp, Podcasts and Settings) lives in [`Windows/`](Windows/README.md). The [Windows build workflow](https://github.com/Seperatebugle21/Echo/actions/workflows/WindowsBuild.yml) produces an installer and a portable `.exe`.

## Echo for Android

An Android version (APK for Samsung Galaxy and other Android phones) with the iOS design lives in [`Android/`](Android/README.md). The [Android build workflow](https://github.com/Seperatebugle21/Echo/actions/workflows/AndroidBuild.yml) produces the APK.

## Features

### Personalized Home

Settings → Your experience → App customization includes a live layout preview, ten accent color presets and a custom color picker. The selected accent is saved independently of the background and applies to buttons, highlights, favorites and playback states.

In Home layout, add, remove and reorder every Home section, including individual smart music sections. Keep at least two sections, with no additional limit on the available sections you can add. The layout editor includes a preview, descriptive section rows and a searchable gallery for adding sections. Changes save automatically; empty sections appear once they have content. Playlists and Favorite albums are available as extra Home shortcuts.

The Now Playing card shows a waveform between the track information and playback time, driven by 32 frequency bands in the rendered local music after the equalizer. Bass, vocals and treble move independently, with fast attack, softer release and headroom for musical peaks. Its small Canvas requests up to 120 Hz on supported displays and interpolates audio updates smoothly. Animation stops when paused, offscreen, inactive or Reduce Motion is enabled. Actual frame rate still needs ProMotion device validation. Your albums opens the complete searchable album collection, and Quick Access includes Songs.

Settings → App Language offers English, Nederlands, Français, Deutsch, Español, Italiano, Português, Polski, Türkçe, 日本語, 한국어 and 简体中文, each listed in its own language. Until you choose one, Echo follows the first of your iOS languages it supports. Home Screen widgets follow the language chosen in Echo; the widget gallery and Siri follow iOS.

Echo Intelligence is available under Settings → Experimental. Enable it to show its Home button; provider and other configuration remains accessible there when it is disabled.

### Local music library

Build a personal library from imported audio files and listen offline. Organize music into playlists, browse songs, albums, and artists, and edit track metadata and artwork. Favorites, listening history, and library-based recommendations help you return to the music you play most.

### Podcasts, online and offline

Discover podcasts through Apple's podcast search and access episodes from publishers' public RSS feeds. Save shows and episodes, download audio for offline listening, and resume unfinished episodes from your saved playback position.

Tap the bell on a show to get a notification for new episodes. No server is involved: iOS wakes Echo now and then for a background refresh (and for longer processing time while charging), Echo checks the feeds of followed shows in parallel, and while Echo plays in the background it checks every 20 minutes. iOS decides the timing, needs Background App Refresh to be on, and does not wake an app that was swiped away.

Podcast playback shares Echo's player and queue with music, with adjustable playback speed, skip controls, AirPlay, and Lock Screen integration. Transcripts are available when supplied by the publisher in a supported format.

### Spotify integration and playlist transfer

Connect Spotify to browse your library, search its catalog, and transfer playlists into Echo. The transfer process reuses matching songs already in your local library and queues missing tracks through Fetch while preserving their playlist positions.

Spotify provides catalog and playlist information. Audio availability depends on the sources configured in Echo's Fetch system.

### Audio discovery and downloads

Fetch brings audio search, link resolution, downloads, and library import into a single workflow. The app includes YouTube and YouTube Music search, Spotify link handling, direct MP3 sources, and integrations with yt-dlp and Apify.

Downloads support selectable output bitrates of 128, 192, and 320 kbps, with metadata and artwork processing.

The download queue keeps running at full speed when you go to the Home Screen, including yt-dlp resolution and MP3 encoding: Echo asks iOS 26 for continued background processing, and iOS shows its progress and lets you stop it. While iOS runs the background task it shows the progress itself; if iOS does not grant it, Echo shows its own Live Activity with the songs done, the current song and a countdown instead, so there is only ever one. A notification reports how many songs were added. Fetch and the Downloads list show an estimate of the time left, based on how long recent songs took. Swiping Echo away in the app switcher still stops all downloads. Available sources and download results depend on the selected provider and its configuration.

Fetch searches Spotify and YouTube Music for songs, artists, and albums. Open artist catalogs and album releases directly in Echo. From a local album, use **Find missing songs** to choose its online edition and download tracks that are not already in your library or download queue.

Albums can be added to favorites from their detail page, by holding an album cover, or by swiping an album list row. **Favorite albums** appears beside song favorites in **Your library**, with covers from saved albums. Album favorites are saved independently from favorite songs.

### Playback and sound control

Play music in the background, manage a shared music and podcast queue, and route audio to AirPlay devices. Volume normalization (on by default, Settings → Audio) measures each local song once in the background (EBU R128) and plays it around -14 LUFS, so downloads from different sources sound equally loud. A six-band equalizer provides presets and custom adjustments for local music playback.

The mini-player and full-screen player provide a consistent listening interface across the app, with system playback controls available while the device is locked.

### Echo Link: iPhone and PC together

Settings → Connect to PC pairs Echo with Echo for Windows on the same Wi-Fi (scan the QR code or enter the address and 6-digit code). The iPhone becomes a full remote for the PC: cover, seek, volume, shuffle, repeat, favorite and the whole queue (play from here, reorder, remove, clear, played songs). Browse the PC's songs, albums and playlists to play or queue them on the PC or download them, and send single songs (song options → Send to PC), playlists or everything missing the other way. While Echo runs, the PC sees and controls the iPhone's player and queue as well, and can send songs and playlists to it or get them from it. Either side can continue what the other plays at the same position.

### App icons

Settings → App customization → App icon offers 13 icons. The artwork lives in `Design/AppIcons/`; `Scripts/make-app-icons.py` makes the iOS asset sets and the Android launcher icons from it.

### Backup and restore

Settings → Back up & restore saves the library, artwork, playlists, favorites, listening history, podcasts and settings, optionally with all music files, as one `.echobackup` file in Files or iCloud Drive. Restoring checks the file first and applies it the next time Echo starts. Sign-ins such as Spotify are not included.

### Lyrics with synchronized playback

Echo retrieves lyrics through LRCLIB, Musixmatch, and Genius. When synchronized lyrics are available, the lyrics view follows playback and supports seeking to individual lines. Plain lyrics provide a fallback when timing information is unavailable.

Provider availability, credentials, and track matching determine which lyrics can be displayed.

### Interactive Home Screen widgets

Access playback through four player widget layouts and a Quick Picks widget based on Echo's Home recommendations. Supported layouts provide playback controls and favorite actions, while Quick Picks starts selected songs directly.

A Lock Screen launcher provides quick access to Echo. Widgets share playback information and artwork with the app through an App Group.

### Mornye, built in

Echo includes [Mornye](https://github.com/mornyeapp/Mornye) (LGPL-3.0), an extension-driven music app. The button with Mornye's mark at the top of **Fetch**, left of the link button, opens it full screen; the floating chevron returns to Echo and can be dragged out of the way. Mornye keeps playing and downloading after you return to Echo. Whichever player starts last gets the audio and the Lock Screen controls: Echo pauses when Mornye plays, and Mornye stops (keeping its queue) when Echo plays.

Mornye's files stay apart from Echo's, in `Mornye` folders inside Echo's Documents and Application Support. Its Home Screen widget (Mornye Player), its iOS 27 Now Playing extension for Mornye Link, `mornye://` links and audio files opened with Echo go to Mornye too. Mornye's own update check is off: it updates with Echo. Discord presence needs Discord's partner SDK, which Mornye only ships in its own release builds.

The source is in [`Mornye/`](Mornye/ECHO.md): the Flutter module, its Rust backend, and `third_party/mornye_ios_host`, Mornye's iOS app delegate as a plugin. `Scripts/build-mornye.sh` builds it (macOS with Xcode, CocoaPods, Rust and Flutter 3.50.1); then generate the project with `ECHO_WITH_MORNYE=YES xcodegen generate`. Without that variable Echo builds without Mornye, and the button says so.

## Installation

### Install an IPA with SideStore

1. Open the [Widget build workflow](https://github.com/Seperatebugle21/Echo/actions/workflows/WidgetBuild.yml) and select a successful run for the `Widget` branch.
2. Download the `Echo-Release-IPA` artifact and extract `Echo.ipa`.
3. Install the IPA through SideStore, retaining the `EchoWidget` extension.
4. Open Echo and import music or start playback before adding widgets from the Home Screen widget gallery.

The workflow packages an IPA for signing during installation. Both the app and its widget extension must retain access to the same App Group for widgets to receive library and playback data.

See [Widget setup and troubleshooting](WIDGETS.md) for signing requirements and SideStore-specific details.

### Build from source

#### Requirements

- A Mac with Xcode and an iOS 26 SDK.
- XcodeGen 2.45.4 or later.
- An Apple signing team with provisioning that supports the app, widget extension, and shared App Group for device installation.

#### Generate the Xcode project

```bash
git clone --branch Widget --single-branch https://github.com/Seperatebugle21/Echo.git
cd Echo
brew install xcodegen
xcodegen generate --spec project.yml
open Echo.xcodeproj
```

In Xcode:

1. Select the signing team for both `Echo` and `EchoWidget`.
2. Register and enable `group.com.echomusic.app` for both targets, using matching provisioning profiles.
3. Select the `Echo` scheme and an iOS 26 or later device.
4. Build and run the app.

The default bundle identifiers are `com.echomusic.app` and `com.echomusic.app.widget`. If you change them for your signing setup, keep the App Group configuration consistent across both targets.

Release archives also require `ECHO_PYTHON_BIN` to point to the resolved Python dependency's iOS device static library. The [build workflow](.github/workflows/WidgetBuild.yml) documents dependency resolution, Python linking, runtime verification, and IPA packaging.

The repository includes a Swift Playgrounds package, but Swift Playgrounds alone cannot package the WidgetKit extension. Use the generated Xcode project for the complete app with widgets.

## Service configuration

Local music playback works with imported files. Online features use external services and may require additional configuration.

| Integration | Purpose | Configuration or availability |
| --- | --- | --- |
| Spotify | Catalog search, library access, and playlist transfer | Spotify authentication for account features |
| Apple podcast search and public RSS feeds | Podcast discovery and episodes | Internet access; episode availability is determined by the publisher |
| LRCLIB | Plain and synchronized lyrics | Availability depends on the matching track |
| Musixmatch | Lyrics lookup, synced | User token (paste your own or generate one in Settings → Lyrics services) or API key |
| Genius | Lyrics lookup | None (public search); access token optional |
| Apify | Provider-backed audio resolution | Account and provider configuration |
| yt-dlp | Audio source resolution | Embedded Python runtime and a supported source |

Downloaded podcast episodes and imported music can be played offline. New searches, streams, and uncached online content require a connection. Podcast access is based on public feeds; Apple subscriber-only audio is not included.

## Architecture

Echo uses SwiftUI for its interface and Apple's audio frameworks for playback. Local music uses an equalized audio player, while podcasts use `AVPlayer`, coordinated through a shared playback manager.

| Component | Location |
| --- | --- |
| App entry point, views, and models | `Echo.swiftpm/Echo/` |
| Playback, library, lyrics, and recommendations | `Echo.swiftpm/Echo/Managers/` |
| Audio discovery and downloads | `Echo.swiftpm/Echo/Fetch/` |
| Spotify integration | `Echo.swiftpm/Echo/Spotify/` |
| Podcast discovery, storage, and playback support | `Echo.swiftpm/Echo/Podcasts/` |
| Shared widget models and intents | `Echo.swiftpm/Echo/Widgets/` |
| WidgetKit extension | `EchoWidget/` |
| Native audio encoding wrapper | `Packages/EchoNativeAudio/` |
| Signing and extension configuration | `Configuration/` |
| XcodeGen project definition | `project.yml` |
| Unit tests | `Tests/` |

Dependencies include SwiftSoup, YoutubeDL-iOS, PythonKit, Python-iOS, and LAME through the native audio package. Swift Package Manager resolves the dependencies declared by the project.

## Testing

Generate the Xcode project, then run the relevant test scheme on an available iOS 26 or later Simulator:

- `EchoArtistTests`: artist credits and related model behavior.
- `EchoLyricsTests`: lyrics parsing and matching.
- `EchoWidgetModelTests`: widget snapshots, playback links, and shared storage configuration.
- `EchoPodcastTests`: podcast feeds, transcripts, persistence, and tab migration.

Device validation is also needed for background playback, AirPlay, interactive widgets, download behavior, and signing. The presence of a test scheme does not establish that a particular build has passed it.

## Contributing

Use [GitHub Issues](https://github.com/Seperatebugle21/Echo/issues) to report bugs or propose substantial improvements. For bug reports, include the branch or commit, device model, iOS version, installation method, and steps to reproduce the problem.

Keep pull requests focused, describe the resulting behavior, and include relevant build, test, or device validation. Changes to widget sharing or signing should account for both the app and extension.

## Documentation

- [Widgets: setup, shared storage, signing, and validation](WIDGETS.md)
- [Podcasts: behavior, architecture, and validation](PODCASTS.md)
- [Build and IPA packaging workflow](.github/workflows/WidgetBuild.yml)

## License

This branch currently does not include a license file. No open-source license is declared for Echo in this README. Third-party dependencies remain subject to their respective licenses.
