# Source repositories

In **Fetch → Sources** you add a repository by its URL. A repository is one JSON
file that lists sources. Each source says what it can do and how to ask a web
API for it. Echo runs no code from a repository: it fills in a URL, calls it, and
reads the JSON answer with the paths the source gives.

A source can do one or more of these:

| Capability | Used for |
| --- | --- |
| `search` | Its own search screen in Fetch, whose songs you download with one tap. |
| `audio` | Downloads: Fetch tries enabled audio sources, top to bottom, before its usual method. |
| `artwork` | "Highest quality artwork": the largest cover found wins. |
| `lyrics` | Lyrics, after Echo's own providers, or alone with the "Sources" lyrics provider. |

Sources can be switched off and reordered in Fetch → Sources. When no audio
source finds a song, Fetch downloads it as before. Audio from a source goes
through the same format choice as every download: FLAC or ALAC are kept when
the source's file is lossless.

## Format (version 1)

```json
{
  "echoSources": 1,
  "name": "My sources",
  "author": "Me",
  "description": "Optional",
  "homepage": "https://example.com",
  "sources": [
    {
      "id": "example",
      "name": "Example",
      "description": "Shown under the name",
      "capabilities": ["search", "audio"],
      "headers": { "Authorization": "Bearer my-own-key" },
      "search": {
        "url": "https://api.example.com/search?q={query}",
        "items": "data.tracks",
        "fields": {
          "id": "id",
          "title": "name",
          "artist": "artist.name",
          "album": "album.title",
          "artwork": "album.cover",
          "duration": "length",
          "durationUnit": "s",
          "audio": "download_url",
          "format": "flac"
        }
      },
      "resolve": {
        "url": "https://api.example.com/tracks/{id}",
        "fields": { "audio": "files[?quality=lossless].url", "format": "flac" }
      }
    }
  ]
}
```

- **URL placeholders**: `{query}` (what you typed, or "artist title" when Echo
  looks a song up), `{title}`, `{artist}`, `{album}`, `{duration}` (seconds),
  `{isrc}`, and in `resolve` also `{id}`. Values are URL-encoded. Only `http://`
  and `https://` URLs are allowed; plain `http` works on the local network only.
- **`items`**: path to the list of results. Leave it out when the answer is one result.
- **Paths**: `a.b.c`, `list[0]`, `list[-1]` (last), `files[?format=Flac]` (first
  element whose field equals the value, ignoring case) and `$` (the value itself).
- **`fields`**: paths inside one result. Only `title` is required. `audioURL` is a
  template that builds the audio link from `{id}` and `{audio}` when the API only
  gives a file name. `format` is either a path or a literal such as `"flac"`.
  `lyrics` is plain text, `syncedLyrics` is LRC.
- **`resolve`** (optional): a second call for one result, made when the search
  answer has no audio (or lyrics). Its fields fill in what the first call left out.
- **`headers`**: sent with every request of that source, for example your own API key.

When Echo looks a song up, results are matched on title and artist (and on
duration when both sides have one, and album when given) the same way Echo
matches lyrics; a different version such as "Live" or "Remix" never matches.
Lossless results are preferred.

## Example

`Documentation/example-sources.json` uses public APIs:

- **Deezer** (search, artwork): the public catalog, covers up to 1000×1000.
- **LRCLIB** (lyrics): synced and plain lyrics.
- **Jamendo** (search, audio): Creative Commons music, downloadable as FLAC.
  It needs a free client ID from developer.jamendo.com; replace `YOUR_CLIENT_ID`.

Host the file anywhere that serves it over HTTPS (a GitHub raw link or gist works)
and add that URL in Fetch → Sources.

## Extension registries (Mornye / SpotiFLAC)

The same "Add repository" field also takes a registry of extension packages,
such as `https://raw.githubusercontent.com/mornyeapp/Mornye-Extension/main/registry.json`.
Echo recognizes the file by its content (`SourceRegistryReader` asks each adapter
in turn), so existing Echo repositories keep working unchanged. A file no adapter
recognizes is reported with the keys it found. Supporting another format is one
more `SourceRegistryAdapter` in `SourceRegistryReader.adapters`.

**Registry.** An object with an `extensions` array (or `packages`, `plugins` or
`items`, or a bare array). Each entry has `id`, `display_name`/`name`, `version`,
`description`, `download_url` (absolute or relative to the registry), `sha256`,
`tags`, `icon_url` and so on; snake_case and camelCase are both read. The registry
is cached in `repositories.json` and reloaded with Refresh or by pulling down.

**Package.** A `.sflx` file is a ZIP with `manifest.json`, `index.js` (or the
manifest's `main`) and an optional icon. Echo downloads it, refuses it when its
SHA-256 differs from the registry, and reads it without unpacking anything to disk
except the script, the manifest and the icon.

**Running.** `index.js` is JavaScript. Echo runs it in its own JavaScriptCore
context per extension (`ExtensionRuntime`): no native code is ever loaded. The
script gets the API it was written for (`registerExtension`, `http`, `fetch`,
`storage`, `credentials`, `utils`, `matching`, `URL`, `setTimeout`, …) from
`ExtensionPrelude`, and every one of those calls goes through Echo:

- network requests only to the hosts in `permissions.network` (`*`, `host`,
  `*.host`), over https, http only with `permissions.allowHttp`; redirects to
  other hosts are refused;
- `storage` is a JSON file in the extension's own folder; `credentials` and secret
  settings (passwords, tokens, keys) are kept in the Keychain;
- files only inside the extension's own folder, and only for extensions that may
  download;
- a call that runs longer than 90 seconds is abandoned and the context restarted.

**What Echo uses.** From the functions the script registers Echo detects:
search (`customSearch`, `searchTracks`), track info (`getTrack`), albums and
playlists (`getAlbum`, `getPlaylist`), artists (`getArtist`), covers (from results),
lyrics (`fetchLyrics`, for `lyrics_provider` extensions) and audio
(`getDownloadUrl`, `getAudioUrl`, `resolveAudio` or `getStreamUrl`, tried in that order). Installed extensions appear among the sources: their search
opens in Fetch with songs, albums and artists, their covers and lyrics are used
like any other source, and their settings (`string`, `select`, buttons such as
"Test connection") are in Fetch → Sources → the extension.

**Downloading.** Downloading is judged separately from everything else, so an
extension is never marked not compatible only because it cannot download.
Fetch → Sources shows search, metadata, covers, lyrics, streaming and
downloading on separate lines, with the exact reason for each. Echo downloads
through an extension when all of these hold:

1. It registers a function that resolves a track to an audio link. The function is
   called as `fn(trackId, quality, {quality, preparedContext: {}})`. Its answer may be a
   link, or an object with `url` / `download_url` / `stream_url` / `audio_url` /
   `link` (also nested in `data` or `result`, or a list in `urls`). The object may
   also carry `headers`, `format` / `actual_extension` / `container`, `audio_codec`,
   `quality`, `bit_depth` and `sample_rate`. `{success: false, error}` gives the reason.
2. The extension runtime supports permission-checked `file.downloadSegments`
   (`downloadSegments@1`) for ordered, ordinary media segments.
   Each segment and redirect must match the extension's declared network hosts.
   This does not provide DRM decryption. `preparedContext@1` passes the original
   search-result JSON and normalized host track metadata into the resolver and
   download options, so extensions can reuse data already fetched during search.
   `deferredPreview@1` is connected to source-result rows: tapping the preview
   button lazily calls the extension's `resolvePreview` callback, validates the
   returned URL against declared network hosts, and plays it with AVPlayer.
   Playback stops when the user taps stop or leaves the result row.
   Signed sessions and session grants are not implemented because their
   challenge/exchange protocol is not defined by the extension manifest.
   Patterned block transforms in the upstream contract perform block-cipher
   decryption and are intentionally not exposed for protected streams.
3. It does not download through a service that hands out decrypted audio from
   paid streaming services without your own subscription (`api.zarz.moe`,
   `dl.musicdl.me`). Other converters and services are allowed. Extensions
   whose audio comes from the server you enter in their settings (your own
   Jellyfin, for example) download from that server; the Sources screen shows a
   registry tag (`creative-commons`, `free-download`, …) or `"downloadPermitted": true`
   as the reason when one is given.
4. Every link passes Echo's checks before each attempt. It must use https, or
   http only with `allowHttp`. It may not contain a user name or password. It may
   not point at one of the services in rule 3. For your own server it must point
   at the server you entered; otherwise it must point at a host in
   `permissions.network`.

When no function gives a link and the extension registers `download`, Echo
calls `download(trackID, quality, outputPath, null, {quality, preparedContext})`.
The extension writes the file inside its own folder (with `file.download` or
`file.downloadSegments`, so every request is checked against its declared hosts)
and answers `{success: true, file_path}`. Echo moves that file out of the
extension's folder and processes it like any other download.

The link is resolved again for every download attempt and retry, because such
links are often temporary. Headers go only with that link and stay in memory.
The downloaded file is recognized by its contents, not its name:

- An HTML page or JSON error fails with that reason.
- A FLAC served as `.m4a` is saved as FLAC.
- MP3, AAC or Opus is never labelled lossless.
- Ogg Vorbis and WebM fail with a clear message, because iOS cannot decode them.

You pick the quality to ask for per extension. Extension logs never show
passwords, tokens, keys or `Authorization` headers. Downloads that need
authentication show which settings to fill in first.

Echo does not decrypt protected streams and does not download through services
that hand out decrypted subscription audio (`api.zarz.moe`, `dl.musicdl.me`).

**What is not supported, and why.**


- An extension whose manifest requires `signedSession` or `sessionGrant` is
  not given those capabilities. Their protocol is not defined by the manifest,
  and Echo does not implement proxy-based decryption or bypass provider access
  controls. `preparedContext`, `downloadSegments` and `deferredPreview` are
  supported at the versions listed in the runtime feature table. While
  checking such an extension Echo makes a real test search; only when that fails
  is the extension marked not compatible, with the extension's own error.
- `file.downloadSegments` is implemented for non-DRM segment URLs on the
  extension's declared hosts, for extensions that may download (rule 3 above).
- `ffmpeg.convert(input, output, {codec: "copy"})` is a stream copy: joined
  segments (fragmented MP4, MP3) are already a complete file, so it moves the
  file into place inside the extension's folder. Encoding and `ffmpeg.execute`
  are not supported; Fetch converts the file afterwards.
- `file.transformPatternedBlocks` remains unsupported.

In the Mornye registry, Jellyfin downloads from your own server, and JioSaavn
and SoundCloud from the hosts they declare. The others do not download:

| Extensions | Reason |
|---|---|
| Amazon, Deezer, Qobuz, Tidal, Beatport | They need a signed session to a service that hands out decrypted subscription audio. |
| YouTube Music | It declares `api.zarz.moe`. |

For songs from these extensions, Fetch finds the audio the usual way.
Installed extensions are judged again under the current rules each time Echo starts.

Jellyfin works for search, info, albums, artists, covers, lyrics and audio from
your own server. Apple Music, Spotify,
Amazon, Deezer, Qobuz, Tidal, SoundCloud, JioSaavn, YouTube Music, Bugs, Melon
and Genie work for search, info, albums, artists and covers (Apple Music also
lyrics, with a media user token); they call those services' web endpoints, so
they work as long as the services answer them. Beatport is not compatible: even
its search needs the signed session.

Any extension can be installed, also one the check marks not compatible: the
check's reasons are shown next to the Install button, and Echo uses only what
works (downloading still follows the rules above).

Installed extensions are kept when their registry is removed. Updates appear
when a registry lists a newer version; settings and storage are kept across updates.
