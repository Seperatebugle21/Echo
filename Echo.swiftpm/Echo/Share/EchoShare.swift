import Foundation

// ============================================================
// MARK: - Echo Share
// ============================================================
//
// Playlists, songs, albums and artists shared from one Echo to another,
// on iPhone or Android. The format is described in Documentation/EchoShare.md.
//
//   echo://share?d=<base64url(raw DEFLATE(JSON))>
//
// The JSON holds the songs' titles and artists, so the other Echo can always
// download them through Fetch. While the share screen is open, the sending
// phone also serves the song files on the local network: on the same Wi-Fi
// the songs come over directly, which is much faster.

struct EchoShareTrack: Codable, Hashable, Sendable {
    var title: String
    var artist: String
    var album: String?
    /// Seconds.
    var duration: Double?

    enum CodingKeys: String, CodingKey {
        case title = "t", artist = "a", album = "l", duration = "d"
    }
}

struct EchoSharePayload: Codable, Identifiable, Sendable {
    enum Kind: String, Codable, Sendable {
        case playlist, song, album, artist
    }

    /// Where the sending phone serves the files while its share screen is open.
    struct Host: Codable, Hashable, Sendable {
        var addresses: [String]
        var port: Int
        var token: String

        enum CodingKeys: String, CodingKey {
            case addresses = "a", port = "p", token = "k"
        }

        func url(_ address: String, _ path: String) -> URL? {
            let host = address.contains(":") ? "[\(address)]" : address
            return URL(string: "http://\(host):\(port)/\(token)/\(path)")
        }
    }

    var version = 1
    var kind: Kind
    var name: String
    var subtitle: String?
    /// All songs shared; `tracks` can hold fewer when the QR code has no room.
    var total: Int
    var tracks: [EchoShareTrack]
    var host: Host?

    var id: String { "\(kind.rawValue)|\(name)|\(host?.token ?? "")|\(total)" }
    var isComplete: Bool { tracks.count >= total }

    enum CodingKeys: String, CodingKey {
        case version = "v", kind = "k", name = "n", subtitle = "s", total = "c", tracks = "t", host = "h"
    }
}

enum EchoShareLink {
    static let scheme = "echo"
    static let host = "share"
    /// Longer links still work as links, but make QR codes too dense to scan well.
    static let qrLimit = 1_500

    static func encode(_ payload: EchoSharePayload) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let json = try? encoder.encode(payload),
              let compressed = try? (json as NSData).compressed(using: .zlib) as Data else { return nil }
        return compressed.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func url(for payload: EchoSharePayload) -> URL? {
        guard let data = encode(payload) else { return nil }
        return URL(string: "\(scheme)://\(host)?d=\(data)")
    }

    /// The payload trimmed until its link fits in a QR code. The receiver gets
    /// the rest from the sending phone, on the same Wi-Fi.
    static func qrURL(for payload: EchoSharePayload) -> URL? {
        var trimmed = payload
        guard var url = url(for: trimmed) else { return nil }
        while url.absoluteString.count > qrLimit, !trimmed.tracks.isEmpty {
            let keep = max(0, min(trimmed.tracks.count - 1, trimmed.tracks.count * qrLimit / url.absoluteString.count))
            trimmed.tracks = Array(trimmed.tracks.prefix(keep))
            guard let shorter = self.url(for: trimmed) else { return nil }
            url = shorter
        }
        return url
    }

    static func decode(_ url: URL) -> EchoSharePayload? {
        guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == host,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "d" })?.value else { return nil }
        return decode(data: value)
    }

    static func decode(data value: String) -> EchoSharePayload? {
        var base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let compressed = Data(base64Encoded: base64),
              let json = try? (compressed as NSData).decompressed(using: .zlib) as Data,
              let payload = try? JSONDecoder().decode(EchoSharePayload.self, from: json),
              payload.version <= 1 else { return nil }
        return payload
    }

    /// A link somewhere in pasted text.
    static func decode(text: String) -> EchoSharePayload? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: trimmed), let payload = decode(url) { return payload }
        guard let range = trimmed.range(of: "echo://share?d=", options: .caseInsensitive) else { return nil }
        let rest = trimmed[range.upperBound...].prefix { !$0.isWhitespace }
        return decode(data: String(rest))
    }
}

/// What is shared, and the songs it holds.
enum EchoShareSubject: Identifiable {
    case playlist(Playlist)
    case song(Song)
    case album(name: String, artist: String)
    case artist(name: String)

    var id: String {
        switch self {
        case .playlist(let playlist): "p:" + playlist.id.uuidString
        case .song(let song): "s:" + song.id.uuidString
        case .album(let name, let artist): "l:" + name + "|" + artist
        case .artist(let name): "a:" + name
        }
    }

    var kind: EchoSharePayload.Kind {
        switch self {
        case .playlist: .playlist
        case .song: .song
        case .album: .album
        case .artist: .artist
        }
    }

    @MainActor var name: String {
        switch self {
        case .playlist(let playlist): playlist.displayName()
        case .song(let song): song.title
        case .album(let name, _): name
        case .artist(let name): name
        }
    }

    var subtitle: String? {
        switch self {
        case .playlist: nil
        case .song(let song): song.artist
        case .album(_, let artist): artist
        case .artist: nil
        }
    }

    @MainActor var songs: [Song] {
        let library = MusicLibraryManager.shared
        let local = library.songs.filter { $0.podcastEpisodeID == nil }
        switch self {
        case .playlist(let playlist):
            return library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
        case .song(let song):
            return [library.song(withID: song.id) ?? song]
        case .album(let name, let artist):
            let group = LibraryAlbums.groups(from: local).first {
                $0.name.caseInsensitiveCompare(name) == .orderedSame
                    && (artist.isEmpty || $0.artist.caseInsensitiveCompare(artist) == .orderedSame)
            }
            return group?.songs ?? local.filter { ($0.album ?? "").caseInsensitiveCompare(name) == .orderedSame }
        case .artist(let name):
            let key = EchoTaste.key(name)
            return local
                .filter { EchoTaste.key($0.artist) == key || ($0.artistNames ?? []).contains { EchoTaste.key($0) == key } }
                .sorted { ($0.album ?? "", $0.title) < ($1.album ?? "", $1.title) }
        }
    }

    /// The first song with a cover stands in for the collection.
    @MainActor var artworkSong: Song? { songs.first }

    @MainActor func payload(songs: [Song], host: EchoSharePayload.Host? = nil) -> EchoSharePayload {
        EchoSharePayload(
            kind: kind,
            name: name,
            subtitle: subtitle,
            total: songs.count,
            tracks: songs.map { EchoShareTrack(title: $0.title, artist: $0.artist, album: $0.album, duration: nil) },
            host: host
        )
    }

    /// A plain list for messages and notes.
    @MainActor func text(songs: [Song], link: URL?) -> String {
        var lines = [subtitle.map { "\(name) · \($0)" } ?? name]
        if kind != .song {
            lines.append("")
            lines += songs.prefix(200).enumerated().map { "\($0.offset + 1). \($0.element.title) – \($0.element.artist)" }
            if songs.count > 200 { lines.append("…") }
        }
        if let link {
            lines.append("")
            lines.append(EchoLocalization.string("share_open_in_echo"))
            lines.append(link.absoluteString)
        }
        return lines.joined(separator: "\n")
    }
}
