---
version: 1
slug: "echo-swiftpm-echo-contentview-swift"
primary_target: "Echo.swiftpm/Echo/ContentView.swift"
related_targets: []
---

# iOS app redesign (all surfaces)

Scope: every iOS screen of Echo (tab shell, Home, Library and its detail pages, Now Playing with lyrics and queue, mini player, Search, Fetch, Podcasts, Settings, Onboarding, sheets). iOS only; Android and Windows follow later.
Mode: Operate. Audience: the maker, friends and family, listening daily on iPhone.
Job: play and organise an owned library, fetch music, follow podcasts, shape the app.
Constraints: keep every function; light/dark/system stays; native iOS 26 navigation and Liquid Glass on the navigation layer only; 12 languages; Dynamic Type, VoiceOver, Reduce Motion; smooth (no per-frame body rebuilds, no blurred content duplicates).
Open decisions: none blocking; custom backgrounds and the accent picker may be simplified.

## Direction contract

THESIS: Echo is a music app that looks like it belongs next to Apple Music and Spotify: the covers carry the colour, the chrome is native and quiet, and type and spacing are tighter and more confident. It refuses the "customisable theme toy" look of gradient backgrounds, glowing artwork and sections that shrink and fade as they scroll. A Style setting changes the feel (Standard, Hi-fi, Crate) through type, palette, density and one signature move, never through layout or controls.

OWN-WORLD: Standard uses system grounds (white / true black), one tint (the listener's accent, default red), SF Pro with bold large titles and tight section titles, 8 pt cover corners with a hairline edge, and real offset shadows only under the Now Playing cover. Hi-fi uses a neutral light-grey or graphite body, a signal yellow for the one primary action, gold-brown text tint on light, 3 pt corners, medium-weight titles and a tick-scale progress bar. Crate gives each tab its own sleeve ink (tomato, cobalt, green, ochre, violet), compressed heavy titles, square covers, and shelves that tilt like records being flipped.

STORY: Open Echo and see your music right away: the greeting, what is playing, shortcuts, then rails of covers. Tap anything and it plays; the mini player sits on the tab bar; swipe up for a cover-lit Now Playing with lyrics and queue one tap away. Library is a clean index of songs, albums, artists and playlists. Settings → Appearance changes light/dark and Style.

FIRST VIEWPORT: Home: a large bold greeting with the date line under it, account and settings buttons on the right; filter chips; a two-column shortcut grid (56 pt covers); then the first rail of 150 pt covers. The mini player sits in the tab bar's bottom accessory slot. Now Playing: the cover's colour field fills the screen, the cover is 86% of the width with a soft offset shadow, the title and artist are left-aligned bold with the favourite button, then the progress bar, the transport row (54 pt play glyph), volume, and a bottom row for lyrics, AirPlay and queue.

FORM: canon (the standing exit) chosen by the user from the direction round, with switchable Hi-fi and Crate feels requested in their words: "Maybe add something, a setting maybe to change the feel of the app to these and the standard is: "C" The usual". List position: degraded roll, assigned candidate 6 (Hi-fi object) kept as a selectable feel. seed:0fe3cd798f1e2dd3

FINISH: "unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance"
