# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

The iOS/iPadOS app (SwiftUI, iOS 26+) is the design reference. Echo for Android (Capacitor web app in `Android/`, Android 7+) and Echo for Windows (Electron, React, TypeScript in `Windows/`, Windows 11) deliberately mirror the iOS interface rather than adopting Material or Fluent. Design decisions are made on iOS first and then carried to the ports, adapted only for input and form factor: back gesture and edge-to-edge layout on Android; wide windows, keyboard shortcuts and native caption buttons on Windows.

## Users

Echo is a personal project used by its maker, friends and family. They install it by sideloading: an IPA through SideStore/AltStore (`apps.json` source), an unsigned APK on Android, an installer or portable `.exe` on Windows. They own their music as files, and Echo is the one place where that collection, their podcasts and new downloads come together.

What they do in it:
- Play and organize a personal library offline, on the phone and on the PC.
- Bring music in with Fetch (YouTube Music, YouTube, Spotify links, anything yt-dlp supports), or move Spotify playlists over.
- Follow, download and resume podcasts.
- Shape the app to their taste: the Home layout, smart playlists, accent, background, app icon and transitions.

## Product Purpose

Echo is a native music and podcast player that collects a personal library, podcast subscriptions and audio discovery in one app with one player and one queue. It exists so listening does not depend on a streaming subscription: the music is files the listener keeps, playable offline, sounding consistent (EBU R128 normalization, EQ, gapless, crossfade, beat-matched Mix). Success means people in the circle reach for Echo every day instead of a streaming app, and switch between phone and PC without losing their place.

## Positioning

- **Your files, offline, owned.** A local library you keep. Fetch brings music in, and nothing stops working when a subscription ends.
- **All listening in one app.** Music, podcasts, Spotify transfer, synced lyrics and downloads share one player and one queue.
- **Phone and PC together.** Echo Link pairs the phone with the Windows app over home Wi-Fi. Each device controls the other's player and queue, browses the other's library, copies music in both directions, and continues playback at the same position.
- **Deep personal shaping.** Every Home section can be added, removed and reordered, alongside smart playlist rules, accent and background, 13 app icons, transition modes and EQ. The app bends to the listener.

## Operating Context

- Everyday listening on iPhone (and iPad), often in the background or locked: Lock Screen controls, AirPlay, Home Screen and Lock Screen widgets, Siri, Apple Watch companion (`EchoWatch/`).
- Desktop listening on Windows 11 with media keys, the taskbar, keyboard shortcuts and drag-and-drop import.
- Android phones (mainly Samsung Galaxy) with the lock screen, notification shade, Bluetooth and car controls.
- Moving between devices with Echo Link; `.echobackup` files restore on any platform.
- Social layer through Echo Online (Supabase): accounts, friends, activity, inbox, shared playlists, live rooms, leaderboard, stats.
- Mornye (LGPL-3.0, Flutter) is embedded on iOS and opened full screen from Fetch. It has its own identity and files.

## Capabilities and Constraints

- Areas: Home, Library, Search, Fetch, Podcasts, Now Playing (lyrics, queue), Settings, Onboarding, Echo Link, Echo Online, Echo Share, Echo Intelligence (experimental, off by default, under Settings → Experimental).
- Terminology in use: Fetch, Echo Link, Echo Online, Echo Intelligence, Quick picks, Quick access, Mix, smart playlists, Favorite albums, Now Playing, mini player.
- iOS 26+ only, which is why the system Liquid Glass materials are available. Android uses frosted glass instead of refraction, and Windows recreates refraction with SVG displacement, with a Frosted fallback for slower GPUs.
- Sideloaded, unsigned distribution: there is no App Store or Play Store presence, and store review and store screenshots don't apply.
- Online features depend on external services (Spotify, Apple podcast search and RSS, LRCLIB, Musixmatch, Genius, Apify, yt-dlp, Supabase), and their availability varies.
- Device-level behavior (audio continuity, AirPlay, widgets, latency targets) is validated on hardware, not assumed. Don't claim results that haven't been measured.

## Brand Commitments

- Name: **Echo**. Sub-features keep the "Echo ___" naming (Echo Link, Echo Online, Echo Intelligence, Echo Share).
- **Native iOS 26 chrome:** Liquid Glass belongs to the navigation layer (tab bar, toolbars, mini player, sheets), never to content. Navigation and controls stay standard iOS.
- **Default look is the category standard:** Echo sits alongside Apple Music and Spotify, and their craft level is the bar. Album art is the colour in the app, and Now Playing is driven by the cover.
- **Switchable feel (Settings → Appearance → Style):** Standard (default), Hi-fi (calm graphite and grey with one signal yellow, plus a tick-scale progress bar, like a well-made 1960s audio object), and Crate (each section in its own printed-sleeve ink, compressed heavy titles, album shelves that flip like records in a crate). Styles change type, palette, density and one signature move. They never change layout, navigation or controls.
- **Light / dark choice is untouchable:** System, Light and Dark appearance stay available in every style.
- The accent picker, custom solid and gradient backgrounds, and the cover-tinted app background are no longer commitments. The redesign may simplify or replace them.
- 13 app icons in `Design/AppIcons/` are the existing marks.
- Voice in shipped copy and docs: plain, direct and factual. It says what happens and what it depends on, without hype.

## Evidence on Hand

- App icon artwork: `Design/AppIcons/*.png` (13 icons).
- 48 built-in playlist covers: 24 procedural, 24 illustrations, all original to Echo.
- Two original synthesized transition-preview recordings.
- Complete string catalogs in 12 languages: `Echo.swiftpm/Echo/Localizable.xcstrings`, `Windows/src/i18n/strings/*.json`.
- Feature and validation notes: `README.md`, `FEATURES.md`, `PODCASTS.md`, `WIDGETS.md`, `Documentation/`.
- There are no testimonials, user counts, press or measured performance figures. Do not invent them.

## Product Principles

1. **The library belongs to the listener.** Offline first, files they keep. Online services add to the library and never gate it.
2. **One player, one queue.** Music, podcasts, previews and devices share the same playback model, so nothing feels like a separate app.
3. **Shaped by the person, not the product.** Personalization is a core capability. Defaults should be good, and every choice remains editable.
4. **Same Echo on every device.** iOS sets the design. The Android and Windows apps carry it faithfully, and Echo Link makes them feel like one system.
5. **Honest about what depends on what.** Say plainly when a feature relies on an outside service, a permission or the OS's own scheduling.

## Accessibility & Inclusion

- **12-language parity:** English, Nederlands, Français, Deutsch, Español, Italiano, Português, Polski, Türkçe, 日本語, 한국어 and 简体中文. Every new string ships in all of them, and layouts must hold up with long (German, Dutch) and CJK text. (Echo Intelligence strings are currently English and Dutch only, with an English fallback.)
- Dynamic Type including accessibility sizes, where controls switch to horizontal layouts as the EQ already does. Support VoiceOver on iOS and TalkBack on Android.
- Reduce Motion is respected: motion such as the breathing cover, the waveform and the Intelligence sphere has a reduced or static form.
- On Windows, every primary action has a keyboard path, as the existing shortcut set shows.
