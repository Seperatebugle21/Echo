# Echo for Android

Echo as an Android app (an APK for Samsung Galaxy and other Android phones), with the same design as the iOS app: Home, Library, Podcasts, Fetch, Search, the floating tab bar and mini player, and the Now Playing screen with its drifting cover backdrop. Surfaces use frosted glass instead of iOS 26's refracting Liquid Glass.

Requires **Android 7.0 or later**.

## Install on your phone

1. Open the [Android build workflow](https://github.com/Seperatebugle21/Echo/actions/workflows/AndroidBuild.yml) and pick the latest successful run.
2. Download **Echo-Android** (for Samsung and every other 64-bit phone; **Echo-Android-32bit** is only for old phones) and unzip it: inside is `Echo-Android-arm64.apk`.
3. Open the APK on your phone. Android asks once to allow installing apps from this source (Samsung: *Settings → Apps → Special access → Install unknown apps*), then installs Echo.

Every build is signed with the same key, so a newer APK installs over the previous one and keeps your library.

## What is included

| Area | Android version |
| --- | --- |
| Look | The interface of the iOS app (shared with Echo for Windows), laid out for a phone: large titles, grouped settings, floating tab bar and mini player, the Now Playing sheet. Edge to edge behind the status and navigation bars; the back gesture closes Now Playing, sheets and pages. |
| Library | Songs, albums, artists, playlists (with the 48 built-in covers or your own image), smart playlists, favorites. Import songs or a whole folder from the phone; files are copied into Echo's own folder with their covers. |
| Playback | Gapless and crossfade, volume normalization, 6-band equalizer, sleep timer, queue. Keeps playing with the screen off; controls on the lock screen, in the notification shade, on Bluetooth headphones and in the car. |
| Fetch | YouTube Music search, YouTube search, Spotify and YouTube Music links (songs, albums, playlists) and any link yt-dlp supports, downloaded as tagged MP3s (128/192/320 kbps) with [yt-dlp](https://github.com/yt-dlp/yt-dlp) and FFmpeg, which come with the app ([youtubedl-android](https://github.com/JunkFood02/youtubedl-android)). yt-dlp updates from Settings → Developer. |
| Podcasts | Apple Podcasts search and charts, RSS feeds, downloads, resume points, speed, transcripts. |
| PC (Echo Link) | Settings → Connect to PC pairs the phone with Echo for Windows (QR code, `echo://link` link or address and 6-digit code). Control the PC's player and queue from the phone, browse its songs, albums and playlists, copy songs and playlists in both directions, and continue listening on the other device. While Echo is open, the PC can control the phone too. |
| App icon | Settings → App customization → App icon: 13 icons. Android briefly restarts the launcher entry when the icon changes; a home-screen shortcut to the old icon may have to be added again once. |
| Other | Lyrics (LRCLIB, Musixmatch, Genius), Back up & restore (the same `.echobackup` files as Echo for Windows), Echo Intelligence, 12 languages, accent colors. |

## Where Echo keeps your data

- Library, playlists, settings and covers: the app's private storage.
- Music and podcast downloads: `Android/data/com.echomusic.android/files/` on the phone's storage. Uninstalling Echo removes them, so make a backup first (Settings → Back up & restore, with music).

## Build from source

Requires Node.js 22, JDK 21 and the Android SDK (platform 35).

```bash
npm ci --prefix ../Windows --ignore-scripts
npm ci
npm run build
cd android && ./gradlew assembleRelease
```

The APKs are in `android/app/build/outputs/apk/release/`. `npm run build:web` and `npx vite preview` show the interface in a desktop browser, with the phone parts stood in by `web/preview.ts`.

## Layout

```
Android/
  web/          Android side of the interface: window.echo bridge, store, Fetch queue, import,
                media controls; the interface itself is Windows/src
  web/backend/  shares Windows/electron's YouTube Music, Spotify, lyrics and podcast code
  android/      native app (Capacitor): media server for audio files, yt-dlp, playback service,
                backups, file picking
```

The signing key `android/app/echo.keystore` (password `echomusic`) is only for installing outside the Play Store. To publish in a store, sign with your own key through `ECHO_KEYSTORE`, `ECHO_KEYSTORE_PASSWORD`, `ECHO_KEY_ALIAS` and `ECHO_KEY_PASSWORD`.
