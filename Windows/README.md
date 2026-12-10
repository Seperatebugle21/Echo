# Echo for Windows

Echo rebuilt for Windows 11 as a desktop app (Electron, React and TypeScript), with the same design as the iOS app: Liquid Glass surfaces, the floating tab bar and mini player, the Now Playing screen with its drifting cover backdrop, and the same string catalog in the same 12 languages.

## Install

1. Open the [Windows build workflow](https://github.com/Seperatebugle21/Echo/actions/workflows/WindowsBuild.yml) and pick the latest successful run.
2. Download **Echo-Windows-Setup** (installer) or **Echo-Windows-Portable** (a single `.exe` that runs without installing).
3. Unzip the artifact and run the `.exe`. The app is not code-signed, so Windows SmartScreen may ask you to confirm: choose **More info → Run anyway**.

You can also start the workflow yourself with **Run workflow** on that page.

## What is included

| Area | Windows version |
| --- | --- |
| Look | Liquid Glass with real refraction (an SVG displacement map per glass shape bends the background along a convex rim), specular edges, pointer glow and press swelling. A *Frosted* mode is available for slower GPUs. Native Windows 11 caption buttons and snap layouts. Wide windows use the room: Home places the Now Playing card next to Quick access and small sections side by side, Quick picks become a grid, song lists get album and date-added columns, and settings show the list and the page side by side. |
| Home | All 22 sections from iOS: Now Playing card with live 32-band waveform, Quick access, Quick picks, For you mixes, recently played/added, favorite artists, albums, discovery, podcasts, Hidden Gems, Albums Worth Revisiting, Your Week in Music, Pick a Vibe, Surprise Me, Echo Flow, Time Machine, Up Next, playlists and favorite albums shortcuts. Order and visibility in Settings → App customization → Home layout. |
| Library | Songs, albums, artists, playlists (with the 48 built-in covers or your own image), smart playlists with the same rules, presets and sorting as iOS, favorites, favorite albums, recently added and played. Import files or whole folders, or drag them onto the window. |
| Playback | Gapless and crossfade (1–12 s, equal-power) between songs, volume normalization (EBU R128, measured once per song in the background, played around −14 LUFS), 6-band equalizer with the iOS presets, mono, output device picker, autoplay of fitting songs, sleep timer, shuffle/repeat, queue with drag-and-drop. |
| Now Playing | Opens out of the mini player with the flying cover, breathing cover, scrubbing bar that swells, swipe the cover to skip, synced lyrics (LRCLIB, Musixmatch, Genius) that follow the music and seek on click, queue panel. On wide windows lyrics and queue sit next to the cover. The controls stay visible while the lyrics are open. |
| Fetch | YouTube Music search (songs, albums, artists), plain YouTube search, Spotify and YouTube Music links (songs, albums, playlists), and any link [yt-dlp](https://github.com/yt-dlp/yt-dlp) supports. Downloads use the official `yt-dlp.exe` and the included FFmpeg to make tagged MP3s (128/192/320 kbps) with square covers. Spotify playlists can be transferred: existing songs are reused and missing ones download into the right position. Up to 12 songs download at the same time (default 4). |
| Podcasts | Apple Podcasts search and charts, the publisher's RSS feed, saving shows and episodes, downloads, resume points, playback speed, 15/30 s skips, transcripts, and notifications for new episodes of shows you follow. |
| Phone (Echo Link) | Settings → Connect phone. Pair the Echo app on your iPhone or Android phone (Settings → Connect to PC) with a 6-digit code or QR code over your home Wi-Fi. Both sides control each other: the phone shows the PC's player with seek, volume, shuffle, repeat, favorite and the full queue (play from here, move, remove, clear, played songs), and the PC shows the same for the phone while Echo is open on it. Browse the other device's songs, albums and playlists, play or queue them there, and copy single songs, whole playlists, favorites or everything missing in either direction, with covers, lyrics and favorites. Continue listening on the other device at the same position. Any other phone gets a remote page in its browser. The connection only runs while it is switched on, and only paired devices are allowed. |
| Windows | Media keys and the Windows media overlay, taskbar buttons (previous/play/next), download progress on the taskbar icon, notifications, "Open with Echo" for audio files, single instance. |
| Other | Back up & restore to one `.echobackup` file (optionally with music), Echo Intelligence (OpenAI, Gemini or a compatible server, with tools to search and play your library), 12 languages, accent colors and backgrounds from the cover, light/dark/custom themes. |

### Keyboard

| Keys | Action |
| --- | --- |
| Space | Play / pause |
| Ctrl+→ / Ctrl+← | Next / previous |
| Ctrl+↑ / Ctrl+↓ | Volume |
| Ctrl+F | Search |
| Ctrl+L | Lyrics |
| Ctrl+S / Ctrl+R | Shuffle / repeat |
| Ctrl+O | Import music |
| Ctrl+1…6 | Switch tab |
| Ctrl+, | Settings |
| Alt+← or mouse back button | Back |
| Esc | Close Now Playing or a sheet |

## Where Echo keeps your data

- Library, playlists, settings and artwork: `%APPDATA%\Echo`
- Music files: `Music\Echo` in your user folder (change it in Settings → Storage)
- yt-dlp: `%APPDATA%\Echo\bin\yt-dlp.exe`, updated from Settings → Developer

## Build from source

Requires Node.js 22.

```bash
cd Windows
npm install
npm run build
npm start
```

Create the Windows installer (on Windows):

```bash
npm run dist:win
```

Run the logic tests (YouTube Music parsing with the fixtures in `../Tests/Fixtures`, smart playlists, lyrics, loudness, search, podcast feeds):

```bash
npm test
```

`npm run strings` regenerates `src/i18n/strings/*.json` from the iOS string catalog (`Echo.swiftpm/Echo/Localizable.xcstrings`). Windows-only texts live in `src/i18n/extra.ts` (English and Dutch).

## Layout

```
Windows/
  electron/    main process: window, echo:// media protocol, library import, yt-dlp, downloads,
               YouTube Music, Spotify links, lyrics, podcasts, backups
  shared/      types used by both sides
  src/         interface (React)
    audio/       Web Audio engine (two decks, EQ, mono, normalization) and loudness measurement
    components/  Liquid Glass, tab bar, mini player, lists, controls
    store/       library, player, settings, podcasts, downloads, navigation
    views/       Home, Library, Search, Fetch, Podcasts, Settings, Now Playing, sheets
  resources/   icon, playlist covers, taskbar glyphs
  tests/       node:test logic tests
```

## Not carried over

Features that depend on iOS itself are replaced or left out: Home Screen widgets, Live Activities and Siri (Windows has the media overlay and taskbar buttons instead), AirPlay (replaced by the output device picker), Apple Intelligence and the on-device Qwen model (Echo Intelligence uses an API key), Apify downloads (yt-dlp runs natively on Windows), and the beat-matched *Mix* transition (gapless and crossfade are available). Spotify sign-in is not needed: public Spotify links are read without an account.
