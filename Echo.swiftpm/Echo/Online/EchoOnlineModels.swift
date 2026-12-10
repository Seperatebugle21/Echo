import Foundation
import Security

// ============================================================
// MARK: - Echo Online: configuration and models
// ============================================================
//
// Accounts, friends, activity, shared playlists and live rooms on Supabase.
// The database is described in Documentation/EchoOnline.sql; Android and
// Windows use the same tables and functions.

enum EchoOnlineConfig {
    /// The Echo Online project. Can be overridden in Echo Online › Server.
    static let defaultURL = "https://fpscwopknbphsrgcybsy.supabase.co"
    static let defaultKey = "sb_publishable_6JLzAE2muPSh4tudaY8yqQ_m1KrSkUn"

    static let urlKey = "echoOnline.serverURL"
    static let keyKey = "echoOnline.serverKey"

    static var url: String {
        let custom = UserDefaults.standard.string(forKey: urlKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (custom.isEmpty ? defaultURL : custom).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static var key: String {
        let custom = UserDefaults.standard.string(forKey: keyKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return custom.isEmpty ? defaultKey : custom
    }

    static var isConfigured: Bool { URL(string: url)?.host != nil && !key.isEmpty }
}

/// A song as it travels between Echos: title, artist, album, seconds, YouTube id.
struct OnlineTrack: Codable, Hashable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var duration: Double?
    var youtubeID: String?
    /// In a live room: where listeners without the song stream it, and its cover.
    var streamURL: String?
    var coverURL: String?

    enum CodingKeys: String, CodingKey {
        case title = "t", artist = "a", album = "l", duration = "d", youtubeID = "y", streamURL = "u", coverURL = "c"
    }

    init(title: String, artist: String, album: String? = nil, duration: Double? = nil, youtubeID: String? = nil) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.youtubeID = youtubeID
    }

    init(_ song: Song, duration: Double? = nil) {
        self.init(title: song.title, artist: song.artist, album: song.album, duration: duration, youtubeID: song.onlineYouTubeID)
    }

    var key: String { EchoTaste.key(title) + "|" + EchoTaste.key(artist) }

    var artworkURL: URL? {
        if let coverURL, let url = URL(string: coverURL) { return url }
        guard let youtubeID, !youtubeID.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(youtubeID)/hqdefault.jpg")
    }

    var json: [String: Any] {
        var value: [String: Any] = ["t": title, "a": artist]
        if let album { value["l"] = album }
        if let duration, duration.isFinite, duration > 0 { value["d"] = Int(duration.rounded()) }
        if let youtubeID { value["y"] = youtubeID }
        if let streamURL { value["u"] = streamURL }
        if let coverURL { value["c"] = coverURL }
        return value
    }
}

extension Song {
    /// Songs in Echo keep no link to where they came from: friends see the cover of their own copy.
    var onlineYouTubeID: String? { nil }

    var onlineKey: String { EchoTaste.key(title) + "|" + EchoTaste.key(artist) }
}

enum OnlineProvider: String, Sendable {
    case google, apple
}

struct OnlineSession: Codable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userID: UUID
    var email: String
}

struct OnlineProfile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String
    var bio: String
    var avatarColor: Int
    var avatarUrl: String?
    var pinned: [OnlineTrack]
    var shareActivity: Bool?

    var name: String { displayName.isEmpty ? username : displayName }
}

struct OnlineFriend: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String
    var bio: String
    var avatarColor: Int
    var avatarUrl: String?
    var pinned: [OnlineTrack]
    var lastSeen: Date?
    var track: OnlineTrack?
    var playing: Bool
    var activityAt: Date?

    var name: String { displayName.isEmpty ? username : displayName }
    /// Playing something in the last ten minutes.
    var isListening: Bool { playing && (activityAt ?? .distantPast) > Date().addingTimeInterval(-600) }
    var isOnline: Bool { (lastSeen ?? .distantPast) > Date().addingTimeInterval(-180) }
}

struct OnlineFriendRequest: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String
    var avatarColor: Int
    var avatarUrl: String?
    var incoming: Bool
    var name: String { displayName.isEmpty ? username : displayName }
}

struct OnlineUserResult: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String
    var avatarColor: Int
    var avatarUrl: String?
    /// none, sent, received or friend.
    var status: String
    var name: String { displayName.isEmpty ? username : displayName }
}

struct OnlineLeaderboardEntry: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String
    var avatarColor: Int
    var avatarUrl: String?
    var listens: Int
    var seconds: Int
    var topArtist: String?
    var me: Bool
    var name: String { displayName.isEmpty ? username : displayName }
}

struct OnlineStats: Decodable, Sendable {
    struct Artist: Decodable, Hashable, Sendable { var a: String; var n: Int }
    struct SongCount: Decodable, Hashable, Sendable { var t: String; var a: String; var l: String?; var y: String?; var n: Int }
    struct Genre: Decodable, Hashable, Sendable { var g: String; var n: Int }
    struct Day: Decodable, Hashable, Sendable { var d: String; var n: Int }
    struct Recent: Decodable, Hashable, Sendable { var t: String; var a: String; var l: String?; var y: String?; var at: Date? }
    var listens: Int
    var seconds: Int
    var artists: [Artist]
    var songs: [SongCount]
    var genres: [Genre]
    var days: [Day]
    var recent: [Recent]
}

struct OnlineDiscovery: Decodable, Identifiable, Hashable, Sendable {
    var title: String
    var artist: String
    var album: String?
    var yt: String?
    var friends: [String]
    var plays: Int
    var id: String { track.key }
    var track: OnlineTrack { OnlineTrack(title: title, artist: artist, album: album, youtubeID: yt) }
}

struct OnlineMember: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var username: String
    var displayName: String?
    var avatarColor: Int
    var avatarUrl: String?
    var host: Bool?
    var name: String { (displayName ?? "").isEmpty ? username : displayName! }
}

struct OnlineSharedPlaylist: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var owner: UUID
    var ownerName: String
    var name: String
    var description: String
    var inviteCode: String
    var updatedAt: Date?
    var tracks: Int
    var members: [OnlineMember]
    var coverUrl: String?
}

struct OnlineSharedTrack: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var playlistId: UUID
    var position: Double
    var title: String
    var artist: String
    var album: String?
    var seconds: Int?
    var yt: String?
    var addedBy: UUID?
    var track: OnlineTrack { OnlineTrack(title: title, artist: artist, album: album, duration: seconds.map(Double.init), youtubeID: yt) }
}

struct OnlineLiveRoom: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var code: String
    var host: UUID
    var hostName: String
    var avatarColor: Int
    var avatarUrl: String?
    var track: OnlineTrack?
    var playing: Bool
    var listeners: Int
}

struct OnlineRoomState: Decodable, Sendable {
    struct QueueItem: Decodable, Hashable, Sendable {
        var t: String
        var a: String
        var l: String?
        var d: Double?
        var y: String?
        var by: UUID?
        var track: OnlineTrack { OnlineTrack(title: t, artist: a, album: l, duration: d, youtubeID: y) }
    }
    struct Message: Decodable, Identifiable, Hashable, Sendable {
        let id: Int
        var body: String
        var at: Date?
        var userId: UUID
        var name: String
        var avatarColor: Int
        var avatarUrl: String?
    }
    let id: UUID
    var host: UUID
    var name: String
    var code: String
    var track: OnlineTrack?
    var playing: Bool
    var position: Double
    var queue: [QueueItem]
    var active: Bool
    var updatedAt: Date
    var now: Date
    var members: [OnlineMember]
    var messages: [Message]
    /// Listeners may play, pause, skip and seek.
    var membersControl: Bool?
    /// Requests from listeners (only the host receives them).
    var commands: [Command]?

    struct Command: Decodable, Hashable, Sendable {
        let id: Int
        var action: String
        var value: Double?
    }

    /// Where the host is in the song right now, on the server's clock.
    func livePosition(serverNow: Date) -> Double {
        guard playing else { return position }
        return position + max(0, serverNow.timeIntervalSince(updatedAt))
    }
}

/// Something a friend sent: a song, album, artist or playlist, with its songs.
struct OnlineInboxItem: Decodable, Identifiable, Hashable, Sendable {
    let id: Int
    var sender: UUID
    var senderName: String
    var avatarColor: Int
    var avatarUrl: String?
    var kind: String
    var title: String
    var subtitle: String?
    var tracks: [OnlineTrack]
    var message: String?
    var seen: Bool
    var createdAt: Date?

    var symbol: String {
        switch kind {
        case "playlist": "music.note.list"
        case "album": "square.stack.fill"
        case "artist": "music.mic"
        default: "music.note"
        }
    }
}

enum OnlineError: LocalizedError {
    case notConfigured
    case signedOut
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: EchoLocalization.string("online_error_server")
        case .signedOut: EchoLocalization.string("online_error_signed_out")
        case .server(let message): message
        }
    }
}

// MARK: - Dates and JSON

enum OnlineJSON {
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = parse(value) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Bad date \(value)"))
        }
        return decoder
    }()

    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ value: String) -> Date? {
        // Postgres writes "2026-12-09T10:00:00.123456+00:00": six fraction digits, which the formatter refuses.
        var text = value.replacingOccurrences(of: " ", with: "T")
        if let dot = text.firstIndex(of: "."),
           let end = text[dot...].firstIndex(where: { $0 == "+" || $0 == "-" || $0 == "Z" }) {
            // Exactly three digits: Postgres also writes one or two (".1", ".12").
            let digits = String(text[text.index(after: dot)..<end].prefix(3))
            text.replaceSubrange(text.index(after: dot)..<end, with: digits.padding(toLength: 3, withPad: "0", startingAt: 0))
        }
        // "+00" without minutes.
        if text.contains("T"), let sign = text.index(text.endIndex, offsetBy: -3, limitedBy: text.startIndex),
           "+-".contains(text[sign]), text.suffix(2).allSatisfy(\.isNumber) {
            text += ":00"
        }
        return fractional.date(from: text) ?? plain.date(from: text)
    }

    static func string(_ date: Date) -> String { fractional.string(from: date) }
}

// MARK: - Keychain (the sign-in stays on this device only)

enum OnlineKeychain {
    private static let service = "com.echomusic.online"
    private static let account = "session"

    static func load() -> OnlineSession? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return try? JSONDecoder().decode(OnlineSession.self, from: data)
    }

    static func save(_ session: OnlineSession?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let session, let data = try? JSONEncoder().encode(session) else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}
