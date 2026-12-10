import Foundation
import SwiftUI
import UIKit

// Echo Link: Echo on this iPhone and Echo for Windows on the same network.
//
// The PC runs a small server (Settings → Connect phone on the PC). This iPhone
// pairs once with the 6-digit code, then copies music in both directions, sends
// playlists and favorites, controls playback and the queue on the PC, and hands
// playback over. With protocol 2 the PC sees this iPhone too: while Echo runs,
// it reports what plays and its library, and picks up work from the PC with a
// long poll (EchoLinkDevice.swift), so the PC can control it and move music.

struct EchoLinkPCSong: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    var album: String?
    var albumArtist: String?
    var genre: String?
    var year: Int?
    var trackNumber: Int?
    var discNumber: Int?
    var duration: Double
    var hasArtwork: Bool
    var artwork: Int?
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
    var artwork: Int?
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
    var canVolume: Bool?
    var shuffle: Bool?
    var `repeat`: String?
    var favorite: Bool?
    /// The current song and what comes after it.
    var queue: [EchoLinkQueueItem]?
    /// Absolute position of queue[0] in the PC's whole queue.
    var queueStart: Int?
    /// Songs before the current one, oldest first.
    var history: [EchoLinkQueueItem]?
    var queueTotal: Int?
}

struct EchoLinkTransfer: Equatable {
    var titleKey: String
    var done: Int
    var total: Int
    var current: String
    var added = 0
    var skipped = 0
    var failed = 0
    var toPhone: Bool { titleKey == "echolink_receiving" }
}

/// Carries a transfer's result out of the transfer queue.
@MainActor final class EchoLinkResultBox {
    var songs: [String: Song] = [:]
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
    /// When `player` arrived, to move the position along while it plays.
    var playerDate = Date()
    var reachable = false
    var transfer: EchoLinkTransfer?
    var message: String?
    var errorMessage: String?
    /// Opened from a QR code (echo://link?host=…&code=…).
    var showSheet = false
    var pendingHost = ""
    var pendingCode = ""

    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pollers = 0
    @ObservationIgnored private var transferChain: Task<Void, Never>?
    @ObservationIgnored private var cancelRequested = false
    @ObservationIgnored let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60 * 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()
    // The phone's own side (EchoLinkDevice.swift).
    @ObservationIgnored var channelTask: Task<Void, Never>?
    @ObservationIgnored var reportTask: Task<Void, Never>?
    @ObservationIgnored var lastReport = ""
    @ObservationIgnored var lastReportDate = Date.distantPast
    @ObservationIgnored var reportedSongID: String?
    @ObservationIgnored var coverCache: (key: String, data: String?) = ("", nil)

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
            startDeviceChannel()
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
        pollTask?.cancel()
        pollTask = nil
        pollers = 0
        stopDeviceChannel()
        cancelTransfer()
        token = nil
        library = nil
        player = nil
        reachable = false
        KeychainHelper.delete(Self.tokenKey)
    }

    // MARK: - Requests

    func url(_ path: String, query: [URLQueryItem] = []) -> URL? {
        var components = URLComponents(string: "http://\(host)\(path)")
        if !query.isEmpty { components?.queryItems = query }
        return components?.url
    }

    func authorized(_ path: String, method: String = "GET", query: [URLQueryItem] = [], json: Any? = nil) throws -> URLRequest {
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
    func send(_ request: URLRequest) async throws -> Data {
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) } catch {
            if (error as? URLError)?.code != .cancelled { reachable = false }
            throw EchoLinkError.unreachable
        }
        reachable = true
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { forget(); throw EchoLinkError.notPaired }
        guard (200..<300).contains(status) else { throw EchoLinkError.server(status) }
        return data
    }

    @discardableResult
    func refreshLibrary() async -> EchoLinkLibrary? {
        do {
            let data = try await send(try authorized("/api/library"))
            library = try JSONDecoder().decode(EchoLinkLibrary.self, from: data)
            return library
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    func refreshPlayer() async {
        do {
            let data = try await send(try authorized("/api/player"))
            player = try JSONDecoder().decode(EchoLinkPlayer.self, from: data)
            playerDate = Date()
        } catch { /* shown through `reachable` */ }
    }

    /// Follows the PC's player while a screen shows it; balanced by `stopPolling`.
    func startPolling() {
        pollers += 1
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
        pollers = max(0, pollers - 1)
        guard pollers == 0 else { return }
        pollTask?.cancel()
        pollTask = nil
    }

    // MARK: - Remote control

    /// A player command for the PC (see Windows/shared/link.ts, LinkPlayerCommand).
    func command(_ action: String, value: Double? = nil, extra: [String: Any] = [:]) {
        var body: [String: Any] = extra
        body["action"] = action
        if let value { body["value"] = value }
        // Shown at once; the PC's answer follows.
        if var p = player {
            switch action {
            case "toggle": p.playing.toggle()
            case "seek": p.position = value; playerDate = Date()
            case "volume": p.volume = value
            case "favorite": p.favorite = extra["on"] as? Bool
            default: break
            }
            player = p
        }
        Task {
            _ = try? await send(try authorized("/api/player", method: "POST", json: body))
            try? await Task.sleep(for: .milliseconds(250))
            await refreshPlayer()
        }
    }

    func play(onPC songs: [EchoLinkPCSong], startingAt index: Int) {
        command("playSongs", extra: ["ids": songs.map(\.id), "index": index])
    }

    func playNext(onPC songs: [EchoLinkPCSong]) {
        command("playNext", extra: ["ids": songs.map(\.id)])
        message = String(format: String(localized: "win_link_queued_next"), songs.count == 1 ? songs[0].title : "\(songs.count)")
    }

    func addToQueue(onPC songs: [EchoLinkPCSong]) {
        command("addToQueue", extra: ["ids": songs.map(\.id)])
        message = String(format: String(localized: "win_link_queued_last"), songs.count == 1 ? songs[0].title : "\(songs.count)")
    }

    func playPlaylist(onPC playlist: EchoLinkPCPlaylist, shuffle: Bool = false) {
        command("playPlaylist", extra: ["id": playlist.id, "shuffle": shuffle])
    }

    /// Queue commands use the PC's absolute queue positions; the song id lets the PC find it if the queue moved.
    func queueCommand(_ action: String, index: Int, songID: String, to: Int? = nil) {
        var extra: [String: Any] = ["songId": songID]
        if let to { extra["from"] = index; extra["to"] = to } else { extra["index"] = index }
        command(action, extra: extra)
    }

    func artworkURL(songID: String, revision: Int? = nil, large: Bool = false) -> URL? {
        guard let token else { return nil }
        return url("/api/songs/\(songID)/artwork", query: [
            URLQueryItem(name: "size", value: large ? "large" : "small"),
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "r", value: String(revision ?? 1)),
        ])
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

    var localSongs: [Song] { MusicLibraryManager.shared.songs.filter { $0.podcastEpisodeID == nil } }

    func localSong(for song: EchoLinkPCSong) -> Song? { localSong(title: song.title, artist: song.artist) }

    func localSong(title: String, artist: String) -> Song? {
        let wanted = Self.key(title, artist)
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

    func isOnPC(_ song: Song) -> Bool {
        guard let library else { return false }
        let wanted = Self.key(song.title, song.artist)
        return library.songs.contains { Self.key($0.title, $0.artist) == wanted }
    }

    // MARK: - Transfers (one at a time, in order)

    var isTransferring: Bool { transfer != nil }

    func cancelTransfer() {
        if transfer != nil { cancelRequested = true }
    }

    @discardableResult
    private func enqueueTransfer(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = transferChain
        let task = Task { @MainActor in
            await previous?.value
            await work()
        }
        transferChain = task
        return task
    }

    /// Copies songs from the PC into this iPhone's library, with cover and lyrics.
    func download(_ songs: [EchoLinkPCSong]) {
        guard !songs.isEmpty else { return }
        let favorites = Set(library?.favorites ?? [])
        enqueueTransfer { _ = await self.performDownload(songs, favorites: favorites) }
    }

    /// Downloads and waits; the songs on this iPhone by PC id, including the ones it already had.
    func downloadAndWait(_ songs: [EchoLinkPCSong], favorites: Set<String>? = nil) async -> [String: Song] {
        let box = EchoLinkResultBox()
        let favorites = favorites ?? Set(library?.favorites ?? [])
        await enqueueTransfer { box.songs = await self.performDownload(songs, favorites: favorites) }.value
        return box.songs
    }

    private func performDownload(_ songs: [EchoLinkPCSong], favorites: Set<String>) async -> [String: Song] {
        var result: [String: Song] = [:]
        guard !songs.isEmpty else { return result }
        cancelRequested = false
        transfer = EchoLinkTransfer(titleKey: "echolink_receiving", done: 0, total: songs.count, current: "")
        reportSoon()
        for song in songs {
            if cancelRequested { break }
            transfer?.current = song.title
            if let existing = localSong(for: song) {
                result[song.id] = existing
                transfer?.skipped += 1
            } else if let added = await receive(song, favorite: favorites.contains(song.id)) {
                result[song.id] = added
                transfer?.added += 1
            } else {
                transfer?.failed += 1
            }
            transfer?.done += 1
            reportSoon()
        }
        finishTransfer()
        return result
    }

    private func receive(_ remote: EchoLinkPCSong, favorite: Bool) async -> Song? {
        do {
            var request = try authorized("/api/songs/\(remote.id)/file")
            request.timeoutInterval = 600
            let (temporary, response) = try await session.download(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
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
            return song
        } catch {
            return nil
        }
    }

    /// Sends songs from this iPhone to Echo on the PC.
    func upload(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        enqueueTransfer { _ = await self.performUpload(songs) }
    }

    func uploadAndWait(_ songs: [Song]) async {
        await enqueueTransfer { _ = await self.performUpload(songs) }.value
    }

    private func performUpload(_ songs: [Song]) async -> Int {
        guard !songs.isEmpty else { return 0 }
        cancelRequested = false
        transfer = EchoLinkTransfer(titleKey: "echolink_sending", done: 0, total: songs.count, current: "")
        reportSoon()
        let library = MusicLibraryManager.shared
        var reached = 0
        for song in songs {
            if cancelRequested { break }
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
                reached += 1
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
            reportSoon()
        }
        finishTransfer()
        await refreshLibrary()
        return reached
    }

    private func finishTransfer() {
        if let result = transfer {
            message = String(format: String(localized: "echolink_transfer_result"), result.added, result.skipped, result.failed)
        }
        transfer = nil
        cancelRequested = false
        reportSoon()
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
        let byID = Dictionary(remote.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var received = 0
        for list in remote.playlists {
            let songs = list.songIds.compactMap { byID[$0] }.compactMap { localSong(for: $0) }
            guard !songs.isEmpty else { continue }
            applyPlaylist(name: list.name, songs: songs, replace: false)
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

    /// One playlist from this iPhone to the PC: its missing songs first, then the list itself.
    func sendPlaylist(_ playlist: Playlist) async {
        let songs = MusicLibraryManager.shared.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
        await sendPlaylist(name: playlist.displayName(), songs: songs)
    }

    func sendPlaylist(name: String, songs: [Song]) async {
        guard !songs.isEmpty else { return }
        if library == nil { await refreshLibrary() }
        let missing = songs.filter { !isOnPC($0) }
        if !missing.isEmpty { await uploadAndWait(missing) }
        let body: [String: Any] = ["name": name, "songs": songs.map { ["title": $0.title, "artist": $0.artist] }, "replace": true]
        do {
            let data = try await send(try authorized("/api/playlists", method: "POST", json: body))
            let matched = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["matched"] as? Int ?? songs.count
            message = String(format: String(localized: "win_link_playlist_sent"), name, matched)
        } catch { errorMessage = error.localizedDescription }
        await refreshLibrary()
    }

    /// One PC playlist on this iPhone: the songs it lacks are downloaded first.
    func receivePlaylist(_ list: EchoLinkPCPlaylist) async {
        guard let remote = await refreshLibrary() else { return }
        let byID = Dictionary(remote.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pcSongs = list.songIds.compactMap { byID[$0] }
        let found = await downloadAndWait(pcSongs.filter { $0.available })
        let songs = pcSongs.compactMap { found[$0.id] ?? localSong(for: $0) }
        guard !songs.isEmpty else { return }
        applyPlaylist(name: list.name, songs: songs, replace: true)
        message = String(format: String(localized: "win_link_playlist"), list.name)
    }

    private func applyPlaylist(name: String, songs: [Song], replace: Bool) {
        let library = MusicLibraryManager.shared
        let existing = library.playlists.first(where: { $0.smartDefinition == nil && $0.name.caseInsensitiveCompare(name) == .orderedSame })
        let playlist = existing ?? library.createPlaylist(name: name)
        if replace, let index = library.playlists.firstIndex(where: { $0.id == playlist.id }) {
            var seen = Set<UUID>()
            library.playlists[index].songIDs = songs.map(\.id).filter { seen.insert($0).inserted }
        } else {
            for song in songs { library.addSong(song, to: playlist) }
        }
    }

    // MARK: - Continue listening

    /// What plays on this iPhone continues on the PC, at the same position.
    func continueOnPC() async {
        let player = AudioPlayerManager.shared
        guard let current = player.currentSong else { return }
        let queue = player.queue.isEmpty ? [current] : player.queue
        let index = queue.firstIndex { $0.id == current.id } ?? 0
        let window = Array(queue[index...].prefix(100)).filter { $0.podcastEpisodeID == nil }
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
        let elapsed = player.playing ? Date().timeIntervalSince(playerDate) : 0
        if playHere(queue.map { ($0.title, $0.artist) }, position: (player.position ?? 0) + elapsed, playing: true) {
            if player.playing { command("pause") }
            message = String(localized: "echolink_continued_phone")
        } else {
            errorMessage = String(localized: "echolink_handoff_missing")
        }
    }

    /// Plays the songs this iPhone has from a list of title and artist; the position only if the first one is there.
    @discardableResult
    func playHere(_ items: [(String, String)], position: Double, playing: Bool) -> Bool {
        let songs = items.compactMap { localSong(title: $0.0, artist: $0.1) }
        guard let first = songs.first, let url = MusicLibraryManager.shared.getURL(for: first), let wanted = items.first else { return false }
        let samePosition = Self.key(first.title, first.artist) == Self.key(wanted.0, wanted.1)
        let audio = AudioPlayerManager.shared
        audio.play(song: first, url: url, queue: songs, queuePosition: 0)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            if samePosition && position > 1 { audio.seek(to: position) }
            if !playing { audio.setPlaybackDesired(false) }
        }
        return true
    }
}
