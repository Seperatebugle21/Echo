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
(`getDownloadUrl`). Installed extensions appear among the sources: their search
opens in Fetch with songs, albums and artists, their covers and lyrics are used
like any other source, and their settings (`string`, `select`, buttons such as
"Test connection") are in Fetch → Sources → the extension.

**What is not supported, and why.**

- Downloads come only from extensions whose registry entry is tagged
  `self-hosted` (your own server, such as Jellyfin). Download functions of
  extensions for streaming services stay off; Echo shows this on the extension.
- An extension whose manifest lists `requiredRuntimeFeatures` Echo does not
  provide (`signedSession`, `sessionGrant`, `preparedContext`, `downloadSegments`,
  `patternedFileTransform`, `deferredPreview`) is used for what works without
  them. Those are native functions of the app the extension was written for
  (mostly for downloading through its proxy); Echo does not imitate them. While
  checking such an extension Echo makes a real test search; only when that fails
  is the extension marked not compatible, with the extension's own error.
- `file.downloadSegments`, `file.transformPatternedBlocks` and `ffmpeg` answer
  that they are unsupported.

In the Mornye registry this means: Jellyfin works for search, info, albums,
artists, covers, lyrics and audio from your own server. Apple Music, Spotify,
Amazon, Deezer, Qobuz, Tidal, SoundCloud, JioSaavn, YouTube Music, Bugs, Melon
and Genie work for search, info, albums, artists and covers (Apple Music also
lyrics, with a media user token); they call those services' web endpoints, so
they work as long as the services answer them. Beatport is not compatible: even
its search needs the signed session.

Installed extensions are kept when their registry is removed. Updates appear
when a registry lists a newer version; settings and storage are kept across updates.
