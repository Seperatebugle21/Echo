import Foundation

// MARK: - Echo on Apple Watch: what iPhone and Watch say to each other
//
// Compiled into both apps. Everything travels over WatchConnectivity as a
// dictionary with a `kind` and a JSON `payload`:
//
// iPhone → Watch
//   state     what the iPhone plays (live messages, and the application context
//             so the Watch knows it when it opens), with a small cover
//   catalog   songs and playlists (a JSON file)
//   song      an audio file, to keep (download) or to play now (stream)
//   remove    songs to delete from the Watch (user info, always delivered)
//   cancelled songs that will not come after all (user info)
//
// Watch → iPhone
//   command   control the iPhone's player, ask for songs, keep playlists
//   device    what is on the Watch (application context)

enum WatchLink {
    static let kindKey = "kind"
    static let payloadKey = "payload"
    static let artworkKey = "artwork"
    static let artworkIDKey = "artworkID"

    /// The Favorites list, sent to the Watch as a playlist.
    static let favoritesID = UUID(uuidString: "00000000-0000-0000-0000-0000000000FA")!

    enum Kind: String {
        case state, catalog, song, remove, cancelled, command, device
    }

    static func encode<T: Encodable>(_ value: T) -> Data {
        (try? JSONEncoder().encode(value)) ?? Data()
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Any?) -> T? {
        guard let data = data as? Data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func message(_ kind: Kind, _ payload: some Encodable) -> [String: Any] {
        [kindKey: kind.rawValue, payloadKey: encode(payload)]
    }

    static func kindOf(_ dictionary: [String: Any]) -> Kind? {
        (dictionary[kindKey] as? String).flatMap(Kind.init(rawValue:))
    }
}

struct WatchSong: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var title: String
    var artist: String
    var album: String?
}

struct WatchPlaylist: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    var name: String
    var songIDs: [UUID]
}

/// The iPhone's library as the Watch shows it.
struct WatchCatalog: Codable, Sendable {
    var revision: String
    var songs: [WatchSong]
    var playlists: [WatchPlaylist]
}

/// What the iPhone plays right now.
struct WatchPhoneState: Codable, Equatable, Sendable {
    var songID: UUID?
    var title: String
    var artist: String
    var isPlaying: Bool
    var elapsed: Double
    var duration: Double
    var shuffle: Bool
    var repeatMode: WatchRepeat
    /// Whether the song that plays is a favorite.
    var isFavorite: Bool
    /// Songs on their way to the Watch to keep, in order.
    var sendingIDs: [UUID]
    var sentAt: Date
    var accentHex: String
    var catalogRevision: String
    var keptPlaylistIDs: [UUID]

    /// The position at `date`, following playback between updates.
    func elapsed(at date: Date) -> Double {
        guard isPlaying else { return elapsed }
        let value = elapsed + max(0, date.timeIntervalSince(sentAt))
        return duration > 0 ? min(duration, value) : value
    }
}

enum WatchRepeat: String, Codable, Sendable {
    case off, all, one

    var next: WatchRepeat {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

enum WatchFilePurpose: String, Codable, Sendable {
    /// Kept on the Watch, to listen without the iPhone.
    case download
    /// Played now; kept a short while in a small cache.
    case stream
}

/// The metadata that travels with an audio file.
struct WatchSongFile: Codable, Sendable {
    var song: WatchSong
    var purpose: WatchFilePurpose
}

enum WatchCommand: Codable, Sendable {
    case togglePlayPause
    case next
    case previous
    case seek(Double)
    /// Plays these songs on the iPhone, starting at `start`.
    case play(songIDs: [UUID], start: Int, shuffle: Bool)
    case requestState
    case requestSongs(ids: [UUID], purpose: WatchFilePurpose)
    case keepPlaylist(id: UUID, keep: Bool)
    case setShuffle(Bool)
    case setRepeat(WatchRepeat)
    case setFavorite(id: UUID, favorite: Bool)
    /// Stops sending these songs to the Watch; none means all of them.
    case cancelTransfers(ids: [UUID])
}

/// What is on the Watch, for Settings → Apple Watch on the iPhone.
struct WatchDeviceState: Codable, Sendable {
    var downloadedIDs: [UUID]
    var bytes: Int64
}
