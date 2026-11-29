import Foundation
import SwiftUI
import UIKit

// Echo Link: Echo on this iPhone and Echo for Windows on the same network.
//
// The PC runs a small server (Settings → Connect phone on the PC). This iPhone
// pairs once with the 6-digit code, then copies music in both directions, sends
// playlists and favorites, controls playback on the PC, and hands playback over.

struct EchoLinkPCSong: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    var album: String?
    var albumArtist: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var duration: Double
    var hasArtwork: Bool
    var hasLyrics: Bool
    var fileName: String
    var size: Int
    var available: Bool
}

struct EchoLinkPCPlaylist: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let songIds: [String]
}

struct EchoLinkLibrary: Codable {
    var songs: [EchoLinkPCSong]
    var playlists: [EchoLinkPCPlaylist]
    var favorites: [String]
}

struct EchoLinkQueueItem: Codable, Hashable {
    let id: String
    let title: String
    let artist: String
    var album: String?
    var duration: Double?
}

struct EchoLinkPlayer: Codable {
    var playing: Bool
    var hasSong: Bool
    var songId: String?
    var title: String?
    var artist: String?
    var album: String?
    var artwork: Int?
    var position: Double?
    var duration: Double?
    var volume: Double?
    var shuffle: Bool?
    var `repeat`: String?
    var queue: [EchoLinkQueueItem]?
}

struct EchoLinkTransfer: Equatable {
    var titleKey: String
    var done: Int
    var total: Int
    var current: String
    var added = 0
    var skipped = 0
    var failed = 0
}

enum EchoLinkError: LocalizedError {
    case invalidAddress, wrongCode, tooManyAttempts, notPaired, unreachable, server(Int)
    var errorDescription: String? {
        switch self {
        case .invalidAddress: String(localized: "echolink_error_address")
        case .wrongCode: String(localized: "echolink_error_code")
        case .tooManyAttempts: String(localized: "echolink_error_attempts")
        case .notPaired: String(localized: "echolink_error_unpaired")
        case .unreachable: String(localized: "echolink_error_unreachable")
        case .server(let status): String(localized: "echolink_error_server") + " (\(status))"
        }
    }
}

@MainActor
@Observable
final class EchoLink {
    static let shared = EchoLink()

    private static let hostKey = "echoLink.host"
    private static let nameKey = "echoLink.pcName"
    private static let tokenKey = "echoLink.token"

    private(set) var host: String
    private(set) var pcName: String
    private(set) var token: String?
    var library: EchoLinkLibrary?
    var player: EchoLinkPlayer?
    var reachable = false
    var transfer: EchoLinkTransfer?
    var message: String?
    var errorMessage: String?
    /// Opened from a QR code (echo://link?host=…&code=…).
    var showSheet = false
    var pendingHost = ""
    var pendingCode = ""

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var transferTask: Task<Void, Never>?
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60 * 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    var isPaired: Bool { token != nil && !host.isEmpty }

    private init() {
        host = UserDefaults.standard.string(forKey: Self.hostKey) ?? ""
        pcName = UserDefaults.standard.string(forKey: Self.nameKey) ?? ""
        token = KeychainHelper.read(Self.tokenKey)
    }

    // MARK: - Pairing

    /// Handles echo://link?host=192.168.1.20:47800&code=123456 from the PC's QR code.
    func handle(_ url: URL) -> Bool {
        guard url.host?.lowercased() == "link",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        pendingHost = items.first { $0.name == "host" }?.value ?? ""
        pendingCode = items.first { $0.name == "code" }?.value ?? ""
        showSheet = true
        if !pendingHost.isEmpty && pendingCode.count == 6 {
            let host = pendingHost, code = pendingCode
            Task { try? await self.pair(host: host, code: code) }
        }
        return true
    }

    static func normalizedHost(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["http://", "https://"] where value.lowercased().hasPrefix(prefix) {
            value = String(value.dropFirst(prefix.count))
        }
        while value.hasSuffix("/") { value.removeLast() }
        guard !value.isEmpty, !value.contains(" "), !value.contains("/") else { return nil }
        if !value.contains(":") { value += ":47800" }
        return value
    }

    func pair(host input: String, code: String) async throws {
        errorMessage = nil
        guard let host = Self.normalizedHost(input), let url = URL(string: "http://\(host)/api/pair") else {
            errorMessage = EchoLinkError.invalidAddress.localizedDescription
            throw EchoLinkError.invalidAddress
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let digits = code.filter(\.isNumber)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": digits, "device": UIDevice.current.name])
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 403 { throw EchoLinkError.wrongCode }
            if status == 429 { throw EchoLinkError.tooManyAttempts }
            guard status == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let token = json["token"] as? String else { throw EchoLinkError.server(status) }
            self.host = host
            self.token = token
            self.pcName = json["name"] as? String ?? host
            UserDefaults.standard.set(host, forKey: Self.hostKey)
            UserDefaults.standard.set(pcName, forKey: Self.nameKey)
            KeychainHelper.save(token, for: Self.tokenKey)
            pendingCode = ""
            reachable = true
            await refreshLibrary()
            await refreshPlayer()
        } catch let error as EchoLinkError {
            errorMessage = error.localizedDescription
            throw error
        } catch {
            errorMessage = EchoLinkError.unreachable.localizedDescription
            throw EchoLinkError.unreachable
        }
    }

    func forget() {
        stopPolling()
        transferTask?.cancel()
        token = nil
        library = nil
        player = nil
        reachable = false
        KeychainHelper.delete(Self.tokenKey)
    }

    // MARK: - Requests

    private func url(_ path: String, query: [URLQueryItem] = []) -> URL? {
        var components = URLComponents(string: "http://\(host)\(path)")
        if !query.isEmpty { components?.queryItems = query }
        return components?.url
    }

    private func authorized(_ path: String, method: String = "GET", query: [URLQueryItem] = [], json: Any? = nil) throws -> URLRequest {
        guard let token, let url = url(path, query: query) else { throw EchoLinkError.notPaired }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return request
    }

    @discardableResult
    private func send(_ request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            reachable = false
            throw EchoLinkError.unreachable
        }
        reachable = true
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { forget(); throw EchoLinkError.notPaired }
        guard (200..<300).contains(status) else { throw EchoLinkError.server(status) }
        return data
    }

    func refreshLibrary() async {
        do {
            let data = try await send(try authorized("/api/library"))
            library = try JSONDecoder().decode(EchoLinkLibrary.self, from: data)
        } catch { errorMessage = error.localizedDescription }
    }

    func refreshPlayer() async {
        do {
            let data = try await send(try authorized("/api/player"))
            player = try JSONDecoder().decode(EchoLinkPlayer.self, from: data)
        } catch { /* shown through `reachable` */ }
    }

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isPaired else { return }
                await self.refreshPlayer()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Remote control

    func command(_ action: String, value: Double? = nil) {
        var body: [String: Any] = ["action": action]
        if let value { body["value"] = value }
        Task {
            _ = try? await send(try authorized("/api/player", method: "POST", json: body))
            try? await Task.sleep(for: .milliseconds(250))
            await refreshPlayer()
        }
    }

    func play(onPC songs: [EchoLinkPCSong], startingAt index: Int) {
        let body: [String: Any] = ["action": "playSongs", "ids": songs.map(\.id), "index": index]
        Task { _ = try? await send(try authorized("/api/player", method: "POST", json: body)); await refreshPlayer() }
    }

    func artworkURL(songID: String) -> URL? {
        guard let token else { return nil }
        return url("/api/songs/\(songID)/artwork", query: [URLQueryItem(name: "size", value: "small"), URLQueryItem(name: "token", value: token)])
    }

    // MARK: - Matching

    static func key(_ title: String, _ artist: String) -> String {
        func clean(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                .replacingOccurrences(of: "\\(.*?\\)|\\[.*?\\]", with: " ", options: .regularExpression)
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
        }
        return clean(title) + "|" + clean(artist)
    }

    private var localSongs: [Song] { MusicLibraryManager.shared.songs.filter { $0.podcastEpisodeID == nil } }

    func localSong(for song: EchoLinkPCSong) -> Song? {
        let wanted = Self.key(song.title, song.artist)
        return localSongs.first { Self.key($0.title, $0.artist) == wanted }
    }

    var missingOnPhone: [EchoLinkPCSong] {
        guard let library else { return [] }
        let local = Set(localSongs.map { Self.key($0.title, $0.artist) })
        return library.songs.filter { $0.available && !local.contains(Self.key($0.title, $0.artist)) }
    }

    var missingOnPC: [Song] {
        guard let library else { return [] }
        let remote = Set(library.songs.map { Self.key($0.title, $0.artist) })
        return localSongs.filter { !remote.contains(Self.key($0.title, $0.artist)) }
    }

    // MARK: - Transfers

    var isTransferring: Bool { transfer != nil }

    func cancelTransfer() {
        transferTask?.cancel()
        transferTask = nil
        transfer = nil
    }

    /// Copies songs from the PC into this iPhone's library, with cover and lyrics.
    func download(_ songs: [EchoLinkPCSong]) {
        guard !songs.isEmpty, transfer == nil else { return }
        transfer = EchoLinkTransfer(titleKey: "echolink_receiving", done: 0, total: songs.count, current: "")
        let favorites = Set(library?.favorites ?? [])
        transferTask = Task {
            for song in songs {
                if Task.isCancelled { break }
                transfer?.current = song.title
                if localSong(for: song) != nil {
                    transfer?.skipped += 1
                } else if await receive(song, favorite: favorites.contains(song.id)) {
                    transfer?.added += 1
                } else {
                    transfer?.failed += 1
                }
                transfer?.done += 1
            }
            finishTransfer()
        }
    }

    private func receive(_ remote: EchoLinkPCSong, favorite: Bool) async -> Bool {
        do {
            let request = try authorized("/api/songs/\(remote.id)/file")
            let (temporary, response) = try await session.download(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let ext = (remote.fileName as NSString).pathExtension.isEmpty ? "mp3" : (remote.fileName as NSString).pathExtension
            let base = (remote.fileName as NSString).deletingPathExtension
            var fileName = "\(base).\(ext)"
            var counter = 2
            while FileManager.default.fileExists(atPath: documents.appendingPathComponent(fileName).path)
                    || MusicLibraryManager.shared.songs.contains(where: { $0.fileName == fileName }) {
                fileName = "\(base) (\(counter)).\(ext)"
                counter += 1
            }
            try FileManager.default.moveItem(at: temporary, to: documents.appendingPathComponent(fileName))

            var cover: Data?
            if remote.hasArtwork, let artwork = try? await send(try authorized("/api/songs/\(remote.id)/artwork")) { cover = artwork }
            var song = Song(title: remote.title, artist: remote.artist, fileName: fileName, album: remote.album, coverData: cover)
            song.genre = remote.genre
            song.releaseYear = remote.year
            song.tagsInspected = true
            if remote.hasLyrics,
               let data = try? await send(try authorized("/api/songs/\(remote.id)/lyrics")),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                song.lyrics = json["lyrics"] as? String
                song.syncedLyrics = json["syncedLyrics"] as? String
                song.lyricsSource = json["source"] as? String
            }
            let library = MusicLibraryManager.shared
            library.songs.append(song)
            if favorite && !library.isFavorite(song) { library.toggleFavorite(song) }
            return true
        } catch {
            return false
        }
    }

    /// Sends songs from this iPhone to Echo on the PC.
    func upload(_ songs: [Song]) {
        guard !songs.isEmpty, transfer == nil else { return }
        transfer = EchoLinkTransfer(titleKey: "echolink_sending", done: 0, total: songs.count, current: "")
        let library = MusicLibraryManager.shared
        transferTask = Task {
            for song in songs {
                if Task.isCancelled { break }
                transfer?.current = song.title
                guard let file = library.getURL(for: song), FileManager.default.fileExists(atPath: file.path) else {
                    transfer?.failed += 1; transfer?.done += 1; continue
                }
                var meta: [String: Any] = ["fileName": song.fileName, "title": song.title, "artist": song.artist, "favorite": library.isFavorite(song)]
                if let album = song.album { meta["album"] = album }
                if let genre = song.genre { meta["genre"] = genre }
                if let year = song.releaseYear { meta["year"] = year }
                if let lyrics = song.lyrics { meta["lyrics"] = lyrics }
                if let synced = song.syncedLyrics { meta["syncedLyrics"] = synced }
                if let source = song.lyricsSource { meta["lyricsSource"] = source }
                do {
                    let metaJSON = String(data: try JSONSerialization.data(withJSONObject: meta), encoding: .utf8) ?? "{}"
                    var request = try authorized("/api/upload", method: "POST", query: [URLQueryItem(name: "meta", value: metaJSON)])
                    request.timeoutInterval = 600
                    let (data, response) = try await session.upload(for: request, fromFile: file)
                    guard (response as? HTTPURLResponse)?.statusCode == 200,
                          let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let id = json["id"] as? String else { transfer?.failed += 1; transfer?.done += 1; continue }
                    if json["duplicate"] as? Bool == true {
                        transfer?.skipped += 1
                    } else {
                        transfer?.added += 1
                        if let cover = song.coverData {
                            var artwork = try authorized("/api/songs/\(id)/artwork", method: "POST")
                            artwork.httpBody = cover
                            _ = try? await send(artwork)
                        }
                    }
                } catch {
                    transfer?.failed += 1
                }
                transfer?.done += 1
            }
            finishTransfer()
            await refreshLibrary()
        }
    }

    private func finishTransfer() {
        if let result = transfer {
            message = String(format: String(localized: "echolink_transfer_result"), result.added, result.skipped, result.failed)
        }
        transfer = nil
        transferTask = nil
    }

    // MARK: - Playlists and favorites

    /// Sends every regular playlist and the favorites to the PC (songs matched by title and artist).
    func sendPlaylistsAndFavorites() async {
        let library = MusicLibraryManager.shared
        var sent = 0
        for playlist in library.playlists where playlist.smartDefinition == nil {
            let songs = library.songs(in: playlist).map { ["title": $0.title, "artist": $0.artist] }
            guard !songs.isEmpty else { continue }
            let body: [String: Any] = ["name": playlist.displayName(), "songs": songs, "replace": true]
            if (try? await send(try authorized("/api/playlists", method: "POST", json: body))) != nil { sent += 1 }
        }
        let favorites = library.favoriteSongs.map { ["title": $0.title, "artist": $0.artist] }
        if !favorites.isEmpty { _ = try? await send(try authorized("/api/favorites", method: "POST", json: ["songs": favorites, "on": true])) }
        message = String(format: String(localized: "echolink_lists_sent"), sent, favorites.count)
    }

    /// Creates or updates the PC's playlists here and marks the PC's favorites.
    func receivePlaylistsAndFavorites() async {
        await refreshLibrary()
        guard let remote = library else { return }
        let library = MusicLibraryManager.shared
        let byID = Dictionary(uniqueKeysWithValues: remote.songs.map { ($0.id, $0) })
        var received = 0
        for list in remote.playlists {
            let songs = list.songIds.compactMap { byID[$0] }.compactMap { localSong(for: $0) }
            guard !songs.isEmpty else { continue }
            let existing = library.playlists.first(where: { $0.smartDefinition == nil && $0.name.caseInsensitiveCompare(list.name) == .orderedSame })
            let playlist = existing ?? library.createPlaylist(name: list.name)
            for song in songs { library.addSong(song, to: playlist) }
            received += 1
        }
        var favorites = 0
        for id in remote.favorites {
            guard let pcSong = byID[id], let song = localSong(for: pcSong), !library.isFavorite(song) else { continue }
            library.toggleFavorite(song)
            favorites += 1
        }
        message = String(format: String(localized: "echolink_lists_received"), received, favorites)
    }

    // MARK: - Continue listening

    /// What plays on this iPhone continues on the PC, at the same position.
    func continueOnPC() async {
        let player = AudioPlayerManager.shared
        guard let current = player.currentSong else { return }
        let queue = player.queue.isEmpty ? [current] : player.queue
        let index = queue.firstIndex { $0.id == current.id } ?? 0
        let window = Array(queue[index...].prefix(100))
        let body: [String: Any] = [
            "action": "handoff",
            "songs": window.map { ["title": $0.title, "artist": $0.artist] },
            "index": 0,
            "position": player.currentTime,
            "playing": true,
        ]
        do {
            try await send(try authorized("/api/player", method: "POST", json: body))
            if player.isPlaying { player.togglePlayPause() }
            message = String(localized: "echolink_continued_pc")
            await refreshPlayer()
        } catch {
            errorMessage = String(localized: "echolink_handoff_missing")
        }
    }

    /// What plays on the PC continues on this iPhone, with the songs this iPhone has.
    func continueOnPhone() async {
        await refreshPlayer()
        guard let player = self.player, let queue = player.queue, !queue.isEmpty else { return }
        let library = MusicLibraryManager.shared
        let songs = queue.compactMap { item -> Song? in
            let wanted = Self.key(item.title, item.artist)
            return localSongs.first { Self.key($0.title, $0.artist) == wanted }
        }
        guard let first = songs.first, let url = library.getURL(for: first) else {
            errorMessage = String(localized: "echolink_handoff_missing")
            return
        }
        let samePosition = Self.key(first.title, first.artist) == Self.key(queue[0].title, queue[0].artist)
        AudioPlayerManager.shared.play(song: first, url: url, queue: songs, queuePosition: 0)
        if samePosition, let position = player.position, position > 1 {
            try? await Task.sleep(for: .milliseconds(400))
            AudioPlayerManager.shared.seek(to: position)
        }
        if player.playing { command("pause") }
        message = String(localized: "echolink_continued_phone")
    }
}
