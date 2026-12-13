---
name: Echo
description: A personal music and podcast player for iPhone where the covers carry the colour and the chrome stays native and quiet.
colors:
  accent-red: "#FF3B30"
  standard-ground-light: "#FFFFFF"
  standard-ground-dark: "#000000"
  standard-surface-light: "#F2F2F5"
  standard-surface-dark: "#1A1A1C"
  standard-sunken-light: "#E6E6EB"
  standard-sunken-dark: "#2A2A2D"
  hifi-ground-light: "#ECEDEE"
  hifi-ground-dark: "#121212"
  hifi-surface-light: "#FAFAFA"
  hifi-surface-dark: "#1E1E1E"
  hifi-sunken-light: "#DFE0E2"
  hifi-sunken-dark: "#2B2B2B"
  hifi-edge-light: "#D3D4D7"
  hifi-edge-dark: "#2F2F2F"
  hifi-signal-yellow: "#F2B705"
  hifi-on-signal: "#1A1A1A"
  hifi-tint-gold-brown: "#8A6200"
  crate-ground-light: "#F2F2F2"
  crate-ground-dark: "#0E0E0E"
  crate-surface-light: "#FFFFFF"
  crate-surface-dark: "#1A1A1A"
  crate-sunken-light: "#E4E4E4"
  crate-sunken-dark: "#2A2A2A"
  crate-ink-tomato: "#D9411F"
  crate-ink-tomato-text-dark: "#FF6A45"
  crate-ink-cobalt: "#2550CC"
  crate-ink-cobalt-text-dark: "#6E92FF"
  crate-ink-green: "#0F7F52"
  crate-ink-green-text-dark: "#3FCB8E"
  crate-ink-ochre: "#9A6400"
  crate-ink-ochre-text-dark: "#F0B43C"
  crate-ink-violet: "#6A3ACB"
  crate-ink-violet-text-dark: "#A987FF"
  crate-ink-rose: "#C4305E"
  crate-ink-rose-text-dark: "#FF6F9A"
  crate-ink-teal: "#0A7898"
  crate-ink-teal-text-dark: "#45C2E6"
  crate-ink-graphite: "#3A3A3C"
  crate-ink-graphite-text-dark: "#C7C7CC"
  on-ink-white: "#FFFFFF"
typography:
  display:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "34px"
    fontWeight: 700
  display-hifi:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "32px"
    fontWeight: 600
  display-crate:
    fontFamily: "SF Pro Display Compressed, SF Pro Display, -apple-system, sans-serif"
    fontSize: "38px"
    fontWeight: 900
  nav-inline:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 600
  nav-inline-hifi:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 500
  nav-inline-crate:
    fontFamily: "SF Pro Text Condensed, SF Pro Text, -apple-system, sans-serif"
    fontSize: "18px"
    fontWeight: 800
  section:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "22px"
    fontWeight: 700
  section-hifi:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
  section-crate:
    fontFamily: "SF Pro Display Condensed, SF Pro Display, -apple-system, sans-serif"
    fontSize: "22px"
    fontWeight: 800
  row-title:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 400
  row-title-hifi:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
  row-title-crate:
    fontFamily: "SF Pro Display, -apple-system, system-ui, sans-serif"
    fontSize: "20px"
    fontWeight: 600
  body:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
  label:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 600
  tile-title:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "15px"
    fontWeight: 500
  time:
    fontFamily: "SF Pro Text, -apple-system, system-ui, sans-serif"
    fontSize: "10px"
    fontWeight: 500
    fontFeature: "tnum"
rounded:
  cover-standard-min: "4px"
  cover-standard-max: "10px"
  cover-hifi: "3px"
  cover-crate: "1.5px"
  np-cover-standard: "14px"
  np-cover-hifi: "4px"
  np-cover-crate: "2px"
  card-standard-max: "20px"
  card-hifi-max: "10px"
  card-crate-max: "4px"
  button-standard: "14px"
  button-hifi: "10px"
  button-crate: "4px"
  chip-standard: "18px"
  tile: "10px"
  play-crate: "3px"
  round: "9999px"
spacing:
  hairline: "0.5px"
  chip-gap: "8px"
  grid-gap: "8px"
  heading-gap: "12px"
  chip-inset: "16px"
  button-inset: "18px"
  gutter: "20px"
  section: "34px"
components:
  button-primary:
    backgroundColor: "{colors.accent-red}"
    textColor: "{colors.on-ink-white}"
    typography: "{typography.label}"
    rounded: "{rounded.button-standard}"
    padding: "0 18px"
    height: "48px"
  button-primary-hifi:
    backgroundColor: "{colors.hifi-signal-yellow}"
    textColor: "{colors.hifi-on-signal}"
    rounded: "{rounded.button-hifi}"
    height: "48px"
  button-primary-crate:
    backgroundColor: "{colors.crate-ink-tomato}"
    textColor: "{colors.on-ink-white}"
    rounded: "{rounded.button-crate}"
    height: "48px"
  button-secondary:
    backgroundColor: "{colors.standard-surface-light}"
    textColor: "{colors.accent-red}"
    rounded: "{rounded.button-standard}"
    padding: "0 18px"
    height: "48px"
  chip:
    backgroundColor: "{colors.standard-surface-light}"
    typography: "{typography.label}"
    rounded: "{rounded.chip-standard}"
    padding: "0 16px"
    height: "36px"
  chip-selected:
    backgroundColor: "{colors.accent-red}"
    textColor: "{colors.on-ink-white}"
    rounded: "{rounded.chip-standard}"
    height: "36px"
  shortcut-tile:
    backgroundColor: "{colors.standard-surface-light}"
    typography: "{typography.label}"
    rounded: "{rounded.tile}"
    height: "56px"
  play-round:
    backgroundColor: "{colors.accent-red}"
    textColor: "{colors.on-ink-white}"
    rounded: "{rounded.round}"
    size: "58px"
  play-round-crate:
    backgroundColor: "{colors.crate-ink-tomato}"
    textColor: "{colors.on-ink-white}"
    rounded: "{rounded.play-crate}"
    size: "58px"
  header-button:
    rounded: "{rounded.round}"
    size: "40px"
---

# Design System: Echo

<!-- Recorded from the shipped iOS redesign (EchoDesign.swift, EchoAppearance.swift, EchoMotion.swift, EchoAccentColor.swift and the surfaces built on them) and from CI simulator screenshots. iOS only; Android and Windows follow later. The pre-redesign look (custom gradient backgrounds, glowing artwork, sections that shrink and fade on scroll, staggered entrances) is retired and is not part of this system. -->

## Overview

**Creative North Star: "The Covers Carry the Colour"**

Echo belongs next to Apple Music and Spotify on the same home screen. The listener's own covers are the only loud thing on any screen; everything Echo draws around them is native, flat and quiet. Type and spacing are a notch tighter and more confident than stock iOS: bold large titles, tight section headings, one rhythm of 20 pt gutters and 34 pt between sections.

One system, three feels. **Standard** is the default and the category standard: system grounds, the listener's accent (red by default), SF Pro bold. **Hi-fi** and **Crate** are switchable feels under Settings → Appearance → Style. A style changes ground, surface, signal colour, type weight and width, corner radii and the form of the progress scale. It never changes layout, navigation, controls or content: every screen has the same structure in all three. Light, dark and system appearance work in every style.

The redesign explicitly rejects the "customisable theme toy": no gradient backgrounds behind the UI, no coloured glows around artwork, no content that shrinks or fades while scrolling, no staggered entrances, no uppercase tracked kickers.

**Key Characteristics:**
- Covers are the colour; chrome is neutral and native.
- Liquid Glass lives only on the navigation layer; content sits on flat solid surfaces.
- One primary action per screen, filled with the style's signal colour.
- Three styles share one layout; the style setting is a feel, not a theme editor.
- Sentence case, short plain labels, identical structure across 12 languages.

## Colors

Neutral grounds and surfaces per style, a single signal colour for the one primary action, and cover art for everything else. All colours resolve dynamically for light and dark.

### Primary
- **Listener Accent** (accent-red, #FF3B30 by default): Standard's signal and tint. The listener can pick one of ten presets (red, orange #FF9500, gold #E5AC16, green #248A3D, mint #00A88F, teal #008B9E, blue #007AFF, indigo #5856D6, purple #AF52DE, pink #E83E80) or take it from the playing cover. Labels on an accent fill are white unless the accent is light (relative luminance at or above 0.45, as for gold or mint), then black.
- **Hi-fi Signal Yellow** (#F2B705): Hi-fi's one primary fill, the tick-scale needle and the dark-mode tint. Labels on it are near-black (#1A1A1A). On light grounds text tint drops to **Gold-brown** (#8A6200) for legibility.
- **Crate Sleeve Inks**: each tab has its own printed-sleeve ink: Home tomato (#D9411F), Library, Songs and Playlists cobalt (#2550CC), Podcasts green (#0F7F52), Fetch ochre (#9A6400), Search violet (#6A3ACB), Favourites rose (#C4305E), Social teal (#0A7898), Settings graphite (#3A3A3C). Filled buttons keep the deep ink in both modes so white labels stay legible; text and glyph tints switch to a lighter ink in dark mode (for example cobalt text becomes #6E92FF).

### Neutral
- **Standard Ground**: iOS system background (white / true black). Standard leaves list backgrounds to the system.
- **Standard Surface** (#F2F2F5 / #1A1A1C) and **Sunken** (#E6E6EB / #2A2A2D): chips, shortcut tiles, cards; sunken for pressed rows and tracks.
- **Hi-fi Ground** (light grey #ECEDEE / graphite #121212), **Surface** (#FAFAFA / #1E1E1E), **Sunken** (#DFE0E2 / #2B2B2B) and **Edge** (#D3D4D7 / #2F2F2F, 0.5 pt hairline).
- **Crate Ground** (#F2F2F2 / #0E0E0E), **Surface** (white / #1A1A1A), **Sunken** (#E4E4E4 / #2A2A2A).

### Named Rules
**The One Signal Rule.** A screen has one filled primary action (Play, Shuffle, Download) in the style's signal colour; everything else is a tint, a surface or plain text.

**The Sleeve Ink Rule.** In Crate, colour belongs to the tab you are in: the tab bar tint, chips, primary fills and icon tints on a tab all take that tab's ink, and no tab borrows another's.

**The Cover Field Rule.** Colour fields behind Now Playing, the Home Now Playing card and the top of a Standard collection page are derived from the playing or shown cover (blurred, dimmed and scrimmed for white text). They are the cover carrying colour, not decoration; Echo never draws a gradient of its own choosing behind the UI. The optional **cover wash** (Settings → Appearance → Background from the cover, off by default, all three styles) extends this rule to the top of every scrolling page: two of the playing cover's colours (`ArtworkPalette.lightBackground` / `darkBackground`) run across the top 480 pt at 60 % (light) or 75 % (dark) and fade into the style's ground; one gradient layer, no blur, an 0.8 s blend on track change (none with Reduce Motion). Lists and forms keep their grouped ground.

## Typography

**Display, Body and Label Fonts:** SF Pro (system) throughout, scaled with Dynamic Type through text styles and `UIFontMetrics`. Hi-fi softens weights to semibold and medium; Crate switches display titles to SF Pro Compressed Black and section titles to Condensed Heavy, like printed sleeve lettering.

### Hierarchy
- **Display** (bold 34 pt large title; Hi-fi semibold 32; Crate black compressed 38): navigation large titles, Home's greeting, page headers drawn by Echo.
- **Inline nav title** (semibold 17; Hi-fi medium 17; Crate heavy condensed 18): collapsed navigation bars.
- **Section** (Title 2 bold 22; Hi-fi Title 3 semibold 20; Crate Title 2 heavy condensed): section headings on Home, Library and detail pages, and the Now Playing song title. Single line, scales down to 80% before truncating, marked as a header for VoiceOver.
- **Row title** (Title 3 20 regular; Hi-fi body 17; Crate Title 3 semibold): Library index rows and Settings shortcuts.
- **Body** (17 regular): song rows, list content.
- **Label** (Subheadline 15 semibold): chips, shortcut tile titles, buttons (body semibold; Crate body heavy condensed).
- **Tile title** (Subheadline 15 medium; Hi-fi regular; Crate semibold): titles under covers in rails and grids.
- **Time** (10 medium, tabular figures): elapsed and remaining time on the Home Now Playing card; counts and durations elsewhere use tabular figures.

### Named Rules
**The Sentence Case Rule.** Every label, heading and button is sentence case in every language ("Recently played", "Your top this week"). No taglines, no marketing lines, no uppercase tracked kickers or eyebrows above headings.

## Layout

- One gutter (20 pt) on every page; 34 pt between sections; 12 pt from a section heading to its content (more space above a heading than below it).
- **Home**: header buttons (account, search, settings) on the right; large greeting; horizontally scrolling filter chips (8 pt gap); the Now Playing card; a two-column shortcut grid (8 pt gaps, 56 pt rows with a 56 pt cover square); then numbered lists and rails of 150 pt covers. At accessibility text sizes the shortcut grid becomes one column and the Now Playing card grows to at least 280 pt.
- **Library**: a plain index of Playlists, Artists, Albums, Songs, Favourites, Favourite albums, Recently played, then Podcasts; each row has a tinted 30 pt icon column, a row title, a count in tabular figures and a chevron, separated by inset hairlines.
- **Collection pages** (album, playlist, artist): cover header (inset card cover with 44 pt side padding, or a full-bleed stretching cover that fades into the ground), title, artist, count, an action row (favourite and add on the left; shuffle and a 58 pt play on the right), then numbered track rows with a horizontal ellipsis menu.
- **Now Playing**: cover at 86% of the width while playing (it sits back to 0.86 scale while paused), title and artist left-aligned with favourite and a horizontal ellipsis on the right, progress scale with times, transport row (64 pt previous/next targets, 84 pt play/pause target with a 46 pt glyph, shuffle and repeat at the ends), and a bottom row of lyrics, AirPlay and queue on 44 pt targets.
- **Tab bar** is the iOS 26 floating glass bar; the mini player docks above it as a glass capsule.
- Paired buttons use `ViewThatFits`: side by side when both labels fit on one line, stacked otherwise (German, Dutch and large text).

## Elevation & Depth

Flat with tonal layering. Ground, surface and sunken tones create every layer on content; Hi-fi adds a 0.5 pt hairline edge instead of shadow. Glass gives the navigation layer its depth.

**Shadow Vocabulary:**
- **Now Playing cover shadow** (black 30%, 20 pt blur, 12 pt downward offset): only under the large Now Playing cover, never under the full-bleed cover, never coloured, no glow or shape behind it.

### Named Rules
**The Glass Is Navigation Rule.** Liquid Glass appears only on the navigation layer: the tab bar, the mini player, toolbars, header buttons (Home's 40 pt round buttons, Library's add button, collection-page header buttons), floating search fields and the Now Playing options controls. Cards, tiles, rows and sheets of content are never glass.

**The One Shadow Rule.** The large Now Playing cover is the only element that casts a real offset shadow. Everything else sits on tone.

## Shapes

Continuous (squircle) corners. Each style caps radii so the requested shape reads differently without changing size:
- **Covers**: Standard scales the requested radius to 62% and clamps it between 4 and 10 pt, with a hairline edge; Hi-fi caps at 3 pt; Crate at 1.5 pt (near square).
- **Now Playing cover**: 14 pt Standard, 4 pt Hi-fi, 2 pt Crate; 0 when shown full screen.
- **Cards and surfaces** (`echoSurface`): requested radius capped at 20 pt Standard, 10 pt Hi-fi, 4 pt Crate.
- **Primary buttons**: 14 / 10 / 4 pt. **Chips**: 18 pt in Standard, 10 / 4 pt in Hi-fi and Crate. **Shortcut tiles**: 10 pt capped by the style.
- **Collection play button**: a circle in Standard and Hi-fi, a 3 pt square in Crate.
- **Progress scale**: capsule in Standard, fine dial ticks (1 pt minor, 1.5 pt major every tenth tick, 4 pt pitch, 2 pt yellow needle) in Hi-fi, a square-ended printed bar in Crate.

## Components

### Primary button (`EchoPrimaryButtonStyle`)
The one action that matters on a screen. Full width, at least 48 pt tall, 18 pt horizontal padding, title and icon. Prominent: signal fill with onSignal label. Secondary (`prominent: false`): surface fill with tint label and, in Hi-fi, the hairline edge. Pressed: 82% opacity and 0.97 scale on the snappy spring (no scale with Reduce Motion). Disabled: 45% opacity.

### Filter chips (Home)
36 pt tall, 16 pt side padding, subheadline semibold. Unselected: surface fill, primary text. Selected: signal fill with onSignal text; the fill slides between chips with a matched-geometry snap (instant with Reduce Motion).

### Shortcut tiles (Home)
56 pt tall flat surface tile: a 56 pt cover square on the left (Favourites shows a heart on the signal fill), title in label weight (Crate heavy condensed). Two columns, one column at accessibility sizes.

### Rows
Library index rows (tinted icon, row title, count, chevron) and song rows (cover or track number, title, artist in secondary, horizontal ellipsis menu). The playing row is marked with the animated `waveform` symbol in the tint.

### Section heading (`EchoSectionHeading`)
Section font, primary colour, optional tertiary chevron when the heading links to a full list.

### Navigation
iOS 26 tab bar (Home, Library, Podcasts, Fetch, Search by default) tinted with the style's tint for the selected tab, and native navigation bars carrying the style's display and inline fonts. Header buttons are 40 pt glass circles with tinted glyphs.

### Mini player
A glass capsule docked above the tab bar; tapping it grows the cover into Now Playing.

### Now Playing
Cover-lit full-screen player: the blurred cover is the background, text and glyphs are white, the cover breathes with play and pause, swipes to the neighbour song, and lyrics and queue open from the bottom row. The title block is capped at the xxLarge type size so the fixed title slot never clips.

### Signature: progress scale (`EchoProgressScale`)
Playback position, episode progress and download progress in one Canvas layer. Its form is the clearest single tell of the style: capsule, radio-dial ticks with a yellow needle, or printed square bar. In Now Playing it swells while scrubbed.

### Style picker (Settings → Appearance)
A segmented System / Light / Dark control above a Style section. Each style row shows a fixed 92 pt swatch (its ground, a cover square, "Aa" in its title type, its progress form), its name and a one-line description, and a selection checkmark.

## Do's and Don'ts

### Do:
- **Do** take every colour, radius and font from `EchoDesign` (`ground`, `surface`, `surfaceSunken`, `surfaceEdge`, `signal(tab)`, `onSignal`, `tint(tab)`, `artworkRadius`, `cornerRadius`, `displayFont`, `sectionFont`, `rowTitleFont`, `tileTitleFont`) so all three styles follow automatically.
- **Do** put content blocks on `echoSurface` (flat fill, style corners, Hi-fi hairline).
- **Do** pass the tab to `signal(_:)` and `tint(_:)` so Crate paints each tab in its own ink.
- **Do** use a heart (`heart` / `heart.fill`) for favourite everywhere.
- **Do** use the horizontal `ellipsis` (or `ellipsis.circle`) for overflow menus.
- **Do** keep layout, navigation and controls identical across Standard, Hi-fi and Crate; a style may only change ground, surface, signal, type, radii and the progress scale form.
- **Do** use the shared springs (snappy 0.24/0.84, fluid 0.36/0.88, bouncy 0.36/0.68, release 0.32/0.62) and fall back to a 0.15 s ease-out or no animation when Reduce Motion is on.
- **Do** write sentence case strings, ship them in all 12 languages, and use `ViewThatFits` when two buttons share a row.
- **Do** switch multi-column grids to one column at accessibility text sizes.

### Don't:
- **Don't** put Liquid Glass on content cards, tiles or rows.
- **Don't** draw gradients, coloured glows or halos around artwork or behind the UI; colour fields may only come from the cover itself.
- **Don't** add offset shadows anywhere except under the large Now Playing cover.
- **Don't** use uppercase tracked kickers or eyebrows above headings.
- **Don't** put metadata (counts, durations, formats, dates) in pill badges; set it as plain secondary text with tabular figures.
- **Don't** use a star for favourite, or a vertical ellipsis for menus.
- **Don't** let sections shrink, fade or stagger in while scrolling; content loads straight in and stays put. The only scroll effect is Crate's record flip on rails (covers tilt up to 28 degrees as they leave), off with Reduce Motion.
- **Don't** add taglines or marketing copy.

## Open items

The build does not yet satisfy these parts of the direction; they are recorded so they are not mistaken for decisions.
- Now Playing has no volume slider; the direction places one under the transport row.
- The search field is not unified: Search, Fetch and Songs each draw their own (custom glass capsules, `.searchable`, and the collection-page field).
- Crate buttons are not square everywhere: the collection play button and primary buttons are, but the Home Now Playing card's white play button, the 40 pt glass header buttons and the Search/Fetch circular action buttons remain round in Crate.
- Home's date line under the greeting is specified but not shown.
- Some English strings are still Title Case ("Good Afternoon", "For You" filter, "Your Top This Week", "Recently Played").
- Offset shadows still appear under the inset collection-page cover and the podcast detail artwork, against the One Shadow Rule.
