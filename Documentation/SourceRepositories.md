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
