# Echo Share

Playlists, songs, albums and artists go from one Echo to another: iPhone, Android or Windows.

## The link

```
echo://share?d=<base64url(raw DEFLATE(JSON))>
```

- Raw DEFLATE (RFC 1951, no zlib header). On iOS that is `NSData.compressed(using: .zlib)`, in browsers `CompressionStream('deflate-raw')`.
- base64url without padding.
- A QR code holds at most about 1,500 characters. Tracks are dropped from the end until the link fits. `c` still counts every song, and the receiver gets the full list from the sender over Wi-Fi.

## The JSON

| Key | Meaning |
|-----|---------|
| `v` | Version, `1` |
| `k` | `playlist`, `song`, `album` or `artist` |
| `n` | Name |
| `s` | Subtitle (artist of a song or album), optional |
| `c` | Number of songs shared |
| `t` | Tracks: `{ "t": title, "a": artist, "l": album?, "d": seconds? }` |
| `h` | Sender on the local network, optional: `{ "a": [IPv4 addresses], "p": port, "k": token }` |

## Direct transfer

While the share screen is open, the sender serves plain HTTP on the local network:

| Path | Answer |
|------|--------|
| `/<token>/list` | The JSON above, for the songs it has files for. Indexes below refer to this list. |
| `/<token>/song/<index>` | The audio file. The header `X-Echo-Extension` gives its extension (`mp3`, `m4a`, …). |
| `/<token>/cover/<index>` | The cover as JPEG or PNG, or 404. |

The sender also announces itself with Bonjour/DNS-SD as `_echoshare._tcp`, with the service name `Echo <code>` and the TXT keys `code` (6 digits), `a` (comma-separated addresses), `p` (port) and `k` (token). The receiver can then find it by its code alone.

## Receiving

1. Songs already in the library, matched on title and artist, are used as they are.
2. When the sender answers, missing songs come over directly.
3. Anything left is downloaded through Fetch:
   - On iPhone, the user chooses the source first, as with other Fetch downloads.
   - On Android and Windows, yt-dlp downloads it.
4. A shared playlist becomes a new playlist, in the sender's order.

## Where

| Platform | Server | Code lookup | QR |
|----------|--------|-------------|----|
| iOS | `Echo.swiftpm/Echo/Share/` (NWListener, NWBrowser) | Bonjour | DataScanner |
| Android | `Android/.../EchoShare.java` (ServerSocket, NsdManager) | NSD | Google code scanner |
| Shared interface | `Windows/src/lib/share.ts`, `Windows/src/store/share.ts`, `Windows/src/views/Share.tsx` | | |

Windows shares links and QR codes and takes over through Fetch; it does not serve files.
