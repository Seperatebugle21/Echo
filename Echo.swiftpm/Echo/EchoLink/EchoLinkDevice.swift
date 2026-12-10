import Foundation
import UIKit

// Echo Link, this iPhone's own side (protocol 2).
//
// While Echo runs (also in the background while it plays), this iPhone tells the PC
// what it plays and which songs and playlists it has, and does what the PC asks:
// control its player and queue, send songs and playlists to the PC, fetch them from
// it, or continue what plays on the PC. Requests always go from the iPhone to the
// PC (a long poll on /api/device/inbox), so nothing has to reach the iPhone.

extension EchoLink {

    // MARK: - Channel

    /// Starts reporting and listening, if paired; called at launch, after pairing and when Echo becomes active.
    func startDeviceChannel() {
        guard isPaired else { return }
        if channelTask == nil {
            channelTask = Task { [weak self] in await self?.inboxLoop() }
        }
        if reportTask == nil {
            reportTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, self.isPaired else { return }
                    await self.reportState()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    func stopDeviceChannel() {
        channelTask?.cancel()
        channelTask = nil
        reportTask?.cancel()
        reportTask = nil
        lastReport = ""
        reportedSongID = nil
    }

    /// Back in the foreground: listen again at once instead of after a back-off.
    func deviceChannelBecameActive() {
        guard isPaired else { return }
        channelTask?.cancel()
        channelTask = nil
        reportTask?.cancel()
        reportTask = nil
        lastReport = ""
        startDeviceChannel()
    }

    /// The next report goes out right away.
    func reportSoon() {
        guard isPaired else { return }
        lastReport = ""
        Task { await self.reportState(force: true) }
    }

    private func inboxLoop() async {
        var failures = 0
        while !Task.isCancelled && isPaired {
            do {
                var request = try authorized("/api/device/inbox", query: [URLQueryItem(name: "wait", value: "20")])
                request.timeoutInterval = 40
                let data = try await send(request)
                failures = 0
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                for job in json?["jobs"] as? [[String: Any]] ?? [] {
                    await handleJob(job)
                }
            } catch EchoLinkError.server(let status) where status == 404 {
                // An older Echo for Windows without protocol 2.
                channelTask = nil
                return
            } catch EchoLinkError.notPaired {
                return
            } catch {
                if Task.isCancelled { return }
                failures += 1
                try? await Task.sleep(for: .seconds(min(30, 1.5 * Double(failures))))
            }
        }
    }

    // MARK: - What this iPhone plays

    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private static func integer(_ value: Any?) -> Int? { number(value).flatMap { $0.isFinite ? Int($0) : nil } }
    /// JSONSerialization stops the app on NaN or infinity.
    private static func seconds(_ value: Double) -> Double { value.isFinite ? (max(0, value) * 10).rounded() / 10 : 0 }

    private func queueItem(_ song: Song) -> [String: Any] {
        var item: [String: Any] = ["id": song.id.uuidString, "title": song.title, "artist": song.artist]
        if let album = song.album { item["album"] = album }
        return item
    }

    /// The player as the PC shows it (LinkPlayer in Windows/shared/link.ts).
    func phoneSnapshot() -> [String: Any] {
        let audio = AudioPlayerManager.shared
        guard let current = audio.currentSong else { return ["playing": false, "hasSong": false] }
        let queue = audio.queue
        let index = audio.currentIndex
        let aligned = queue.indices.contains(index) && queue[index].id == current.id
        let upcoming = aligned ? Array(queue[index...].prefix(200)) : [current]
        let history = aligned ? Array(queue[max(0, index - 30)..<index]) : []
        var snapshot: [String: Any] = [
            "playing": audio.isPlaying,
            "hasSong": true,
            "songId": current.id.uuidString,
            "title": current.title,
            "artist": current.artist,
            "position": Self.seconds(audio.currentTime),
            "duration": Self.seconds(audio.duration),
            "canVolume": false,
            "shuffle": audio.shuffleEnabled,
            "repeat": audio.repeatMode == .one ? "one" : audio.repeatMode == .all ? "all" : "off",
            "favorite": MusicLibraryManager.shared.isFavorite(current),
            "queue": upcoming.map(queueItem),
            "queueStart": aligned ? index : 0,
            "history": history.map(queueItem),
            "queueTotal": queue.count,
            "index": 0,
        ]
        if let album = current.album { snapshot["album"] = album }
        return snapshot
    }

    /// A small cover of the current song, made once per song.
    private func currentCover() -> String? {
        guard let song = AudioPlayerManager.shared.currentSong else { return nil }
        let key = "\(song.id.uuidString)-\(song.artworkRevision)"
        if coverCache.key == key { return coverCache.data }
        var result: String?
        if let data = song.imageData ?? song.coverData,
           let image = UIImage(data: data),
           image.size.width > 0, image.size.height > 0,
           let thumbnail = image.preparingThumbnail(of: CGSize(width: 160, height: 160 * image.size.height / image.size.width)),
           let jpeg = thumbnail.jpegData(compressionQuality: 0.72) {
            result = "data:image/jpeg;base64," + jpeg.base64EncodedString()
        }
        coverCache = (key, result)
        return result
    }

    private var libraryRevision: String {
        let library = MusicLibraryManager.shared
        var hash: UInt64 = 5381
        for playlist in library.playlists where playlist.smartDefinition == nil {
            for byte in "\(playlist.id.uuidString):\(playlist.songIDs.count):\(playlist.name);".utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        }
        return "\(library.songRevision).\(library.favoriteRevision).\(library.songs.count).\(hash)"
    }

    private var transferReport: Any {
        guard let transfer else { return NSNull() }
        return [
            "direction": transfer.toPhone ? "toPhone" : "toPC",
            "done": transfer.done, "total": transfer.total, "current": transfer.current,
            "added": transfer.added, "skipped": transfer.skipped, "failed": transfer.failed,
        ] as [String: Any]
    }

    func reportState(force: Bool = false) async {
        guard isPaired else { return }
        var player = phoneSnapshot()
        var keyed = player
        keyed["position"] = nil
        keyed["transfer"] = transferReport
        let key = (try? JSONSerialization.data(withJSONObject: keyed, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        guard force || key != lastReport || Date().timeIntervalSince(lastReportDate) > 5 else { return }
        lastReport = key
        lastReportDate = Date()
        let songID = player["songId"] as? String
        if force || songID != reportedSongID, let cover = currentCover() { player["artworkData"] = cover }
        let body: [String: Any] = ["platform": "ios", "player": player, "transfer": transferReport, "libraryRevision": libraryRevision]
        do {
            let data = try await send(try authorized("/api/device/state", method: "POST", json: body))
            reportedSongID = songID
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], json["needLibrary"] as? Bool == true {
                await sendLibrary()
            }
        } catch EchoLinkError.server(let status) where status == 404 {
            reportTask?.cancel()
            reportTask = nil
        } catch {
            lastReport = ""
        }
    }

    private func sendLibrary() async {
        let library = MusicLibraryManager.shared
        let songs: [[String: Any]] = localSongs.map { song in
            var item: [String: Any] = ["id": song.id.uuidString, "title": song.title, "artist": song.artist]
            if let album = song.album { item["album"] = album }
            return item
        }
        let playlists: [[String: Any]] = library.playlists.filter { $0.smartDefinition == nil }.map {
            ["id": $0.id.uuidString, "name": $0.displayName(), "songIds": $0.songIDs.map(\.uuidString)]
        }
        let favorites = library.favoriteSongs.map(\.id.uuidString)
        let body: [String: Any] = ["revision": libraryRevision, "songs": songs, "playlists": playlists, "favorites": favorites]
        guard var request = try? authorized("/api/device/library", method: "POST", json: body) else { return }
        request.timeoutInterval = 60
        _ = try? await send(request)
    }

    // MARK: - What the PC asks

    private func handleJob(_ job: [String: Any]) async {
        switch job["type"] as? String {
        case "player":
            applyCommand(job)
            Task {
                try? await Task.sleep(for: .milliseconds(300))
                await self.reportState(force: true)
            }
        case "receive":
            let ids = job["songIds"] as? [String] ?? []
            let favorites = Set(job["favorites"] as? [String] ?? [])
            let playlist = job["playlist"] as? [String: Any]
            Task { await self.receiveJob(ids: ids, favorites: favorites, playlist: playlist) }
        case "send":
            let ids = job["songIds"] as? [String] ?? []
            let playlist = job["playlist"] as? [String: Any]
            Task { await self.sendJob(ids: ids, playlist: playlist) }
        case "handoff":
            let songs = (job["songs"] as? [[String: Any]] ?? []).map { ($0["title"] as? String ?? "", $0["artist"] as? String ?? "") }
            let position = Self.number(job["position"]) ?? 0
            if playHere(songs, position: position.isFinite ? position : 0, playing: job["playing"] as? Bool ?? true) {
                message = String(localized: "echolink_continued_phone")
            } else {
                errorMessage = String(localized: "echolink_handoff_missing")
            }
            reportSoon()
        case "cancel":
            cancelTransfer()
        default:
            break
        }
    }

    private func receiveJob(ids: [String], favorites: Set<String>, playlist: [String: Any]?) async {
        if let playlist, let name = playlist["name"] as? String {
            await receivePlaylist(EchoLinkPCPlaylist(id: "", name: name, songIds: playlist["songIds"] as? [String] ?? ids))
            return
        }
        guard let remote = await refreshLibrary() else { return }
        let byID = Dictionary(remote.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        _ = await downloadAndWait(ids.compactMap { byID[$0] }.filter(\.available), favorites: favorites)
    }

    private func sendJob(ids: [String], playlist: [String: Any]?) async {
        let library = MusicLibraryManager.shared
        let byID = Dictionary(library.songs.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        if let playlist, let name = playlist["name"] as? String {
            let songs = (playlist["songIds"] as? [String] ?? ids).compactMap { byID[$0] }
            await sendPlaylist(name: name, songs: songs)
        } else {
            if self.library == nil { await refreshLibrary() }
            await uploadAndWait(ids.compactMap { byID[$0] })
        }
    }

    /// A player command from the PC (LinkPlayerCommand in Windows/shared/link.ts).
    private func applyCommand(_ command: [String: Any]) {
        let audio = AudioPlayerManager.shared
        let library = MusicLibraryManager.shared
        func songs(_ key: String) -> [Song] {
            let ids = (command[key] as? [String] ?? []).compactMap(UUID.init(uuidString:))
            let byID = Dictionary(library.songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return ids.compactMap { byID[$0] }
        }
        /// The queue may have moved since the PC looked: find the song it meant.
        func queueIndex(_ index: Int?, _ songID: String?) -> Int? {
            let queue = audio.queue
            if let index, queue.indices.contains(index), songID == nil || queue[index].id.uuidString == songID { return index }
            guard let songID else { return nil }
            let target = index ?? audio.currentIndex
            return queue.indices.filter { queue[$0].id.uuidString == songID }.min { abs($0 - target) < abs($1 - target) }
        }
        func play(_ list: [Song], at index: Int, shuffle: Bool = false, position: Double? = nil) {
            guard !list.isEmpty else { return }
            let start = min(max(0, index), list.count - 1)
            guard let url = library.getURL(for: list[start]) else { return }
            audio.play(song: list[start], url: url, queue: list, queuePosition: start)
            if shuffle { audio.setShuffle(true) }
            if let position, position > 1 {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    audio.seek(to: position)
                }
            }
        }

        switch command["action"] as? String {
        case "toggle": audio.togglePlayPause()
        case "play": audio.setPlaybackDesired(true)
        case "pause": audio.setPlaybackDesired(false)
        case "next": audio.next()
        case "previous": audio.previous()
        case "seek": if let value = Self.number(command["value"]), value.isFinite { audio.seek(to: value) }
        case "shuffle": audio.toggleShuffle()
        case "repeat": audio.toggleRepeat()
        case "jump":
            if let index = queueIndex(Self.integer(command["index"]), command["songId"] as? String),
               let url = library.getURL(for: audio.queue[index]) {
                audio.play(song: audio.queue[index], url: url, queue: audio.queue, queuePosition: index)
            }
        case "removeFromQueue":
            if let index = queueIndex(Self.integer(command["index"]), command["songId"] as? String), index != audio.currentIndex {
                let current = audio.currentIndex
                audio.removeFromQueue(at: IndexSet(integer: index))
                if index < current { audio.currentIndex = current - 1 }
            }
        case "moveInQueue":
            if let from = queueIndex(Self.integer(command["from"]), command["songId"] as? String), from > audio.currentIndex,
               let to = Self.integer(command["to"]) {
                let target = max(audio.currentIndex + 1, min(audio.queue.count - 1, to))
                if target != from { audio.moveQueue(from: IndexSet(integer: from), to: target > from ? target + 1 : target) }
            }
        case "clearUpNext":
            let start = audio.currentIndex + 1
            if audio.queue.count > start { audio.removeFromQueue(at: IndexSet(integersIn: start..<audio.queue.count)) }
        case "playNext":
            let list = songs("ids")
            if audio.currentSong == nil { play(list, at: 0) } else { for song in list.reversed() { audio.playNext(song) } }
            if !list.isEmpty { message = String(format: String(localized: "win_link_queued_next"), list.count == 1 ? list[0].title : "\(list.count)") }
        case "addToQueue":
            let list = songs("ids")
            if audio.currentSong == nil { play(list, at: 0) } else { for song in list { audio.addToQueue(song) } }
            if !list.isEmpty { message = String(format: String(localized: "win_link_queued_last"), list.count == 1 ? list[0].title : "\(list.count)") }
        case "playSongs":
            let shuffle = command["shuffle"] as? Bool ?? false
            let list = songs("ids")
            play(list, at: shuffle ? Int.random(in: 0..<max(1, list.count)) : (Self.integer(command["index"]) ?? 0), shuffle: shuffle, position: Self.number(command["position"]))
            if command["play"] as? Bool == false { audio.setPlaybackDesired(false) }
        case "playPlaylist":
            if let id = (command["id"] as? String).flatMap(UUID.init(uuidString:)),
               let playlist = library.playlists.first(where: { $0.id == id }) {
                let list = library.songs(in: playlist).filter { $0.podcastEpisodeID == nil }
                let shuffle = command["shuffle"] as? Bool ?? false
                play(list, at: shuffle ? Int.random(in: 0..<max(1, list.count)) : 0, shuffle: shuffle)
            }
        case "favorite":
            let id = (command["id"] as? String).flatMap(UUID.init(uuidString:)) ?? audio.currentSong?.id
            if let song = library.songs.first(where: { $0.id == id }) {
                let on = command["on"] as? Bool ?? true
                if library.isFavorite(song) != on { library.toggleFavorite(song) }
            }
        default:
            break
        }
    }
}
