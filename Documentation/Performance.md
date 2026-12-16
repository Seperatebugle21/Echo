# Echo performance notes

What was measured, what changed, and how to profile Echo on a device.

## Measuring on a device

Echo marks its heavy work as signpost intervals (`EchoPerformance`, category
*Points of Interest*). In Instruments, add the **Points of Interest** track next to
Time Profiler, Hangs or Animation Hitches to see them:

| Interval | Where |
| --- | --- |
| Library load | Reading and decoding `EchoSongs.json` at launch |
| Album index | Grouping the library into albums |
| Search index | Building the song search words |
| Home prepare | Home's lists, quick picks and mixes |
| Widget snapshot | The main-thread part of a widget refresh |
| Songs list arrange | Filtering and sorting the Songs list (background) |
| Artwork decode | Each cover decode (background) |

Signposts cost next to nothing while Instruments is not recording. Debug builds
also log the duration of each interval and artwork cache statistics (hits, misses,
decodes, skipped decodes) to the `Performance` log category.

## Synthetic large-library benchmark

The pure Swift parts (library model, Home selection, album grouping, persistence)
were compiled from the repository's own sources on Linux (Swift 6.1, release build,
best of three runs) with generated libraries of 500 to 5,000 songs: about 700
artists with *feat.*, *&*, accents and extra spaces, albums, genres, and lyrics
on 30 % of the songs (9 MB of JSON at 5,000 songs). The old and the new code
produced identical results for every deterministic function.

Absolute numbers are from a shared Linux container and are not iPhone numbers.
The ratios are what matter. Times in milliseconds:

| Work | 500 | 1,000 | 3,000 | 5,000 |
| --- | --- | --- | --- | --- |
| Home quick picks (`quickPicks`) | 50 → 5 | 101 → 8 | 492 → 16 | 537 → 33 |
| Home "similar" mix (`similar`) | 524 → 11 | 1,344 → 17 | 4,330 → 25 | 5,687 → 44 |
| Daily mix selection (`diverse`, 24) | 135 → 2 | 192 → 3 | 665 → 4 | 959 → 6 |
| Siri mix selection (`diverse`, 50) | 219 → 2 | 395 → 3 | 1,157 → 5 | 2,191 → 6 |
| Rediscover mix | 82 → 3 | 199 → 4 | 831 → 8 | 857 → 16 |
| Recommendation ranking (whole library) | 10 → 2 | 13 → 4 | 59 → 9 | 67 → 22 |
| Album grouping | 34 → 17 | 69 → 35 | 310 → 97 | 333 → 174 |
| Autoplay order on each song start | 9 → 5 | 12 → 5 | 59 → 14 | 80 → 13 |
| Documents sync check (all files present) | 0.2 → 0.0 | 0.8 → 0.1 | 7.2 → 0.2 | 20 → 0.4 |
| Launch: load and decode the library | 6 | 13 | 43 | 83 (not changed) |

Home's quick picks and mixes, the widget refresh and Siri's mixes all ran these
selections on the main thread, so before this change a library of a few thousand
songs could freeze Home for seconds the first time it opened.

## Not measured here

Frame rates, hitches, memory footprint and the artwork pipeline under scrolling
need Instruments on a physical iPhone (ideally a ProMotion model) with a large
library. Worth checking there:

- Time Profiler / Hangs while opening Home for the first time with 3,000+ songs.
- Animation Hitches while scrolling Songs, Home rails and a long playlist.
- Allocations while scrolling covers: decoded song covers are capped at 48 MB.
- Launch: decoding `EchoSongs.json` still happens on the main thread.
