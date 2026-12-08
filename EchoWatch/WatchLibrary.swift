import Foundation

// MARK: - The library on the Watch
//
// The iPhone's songs and playlists (the catalog), the songs kept on the Watch
// (downloads), and a small cache of songs played straight from the iPhone.

@MainActor
@Observable
final class WatchLibrary {
    static let shared = WatchLibrary()

    private(set) var catalog: WatchCatalog?
    /// Songs kept on the Watch.
    private(set) var downloads: [UUID: WatchSong] = [:]
    private(set) var downloadBytes: Int64 = 0
    /// Songs asked from the iPhone that have not arrived yet.
    private(set) var pending: Set<UUID> = []
    /// Playlists the iPhone keeps on this Watch.
    var keptPlaylistIDs: Set<UUID> = []
    /// Transfers stopped here that the iPhone may still list for a moment.
    private(set) var stopped: Set<UUID> = []

    @ObservationIgnored private var index: [UUID: WatchSong] = [:]
    @ObservationIgnored private var files: [UUID: URL] = [:]

    // MARK: Folders

    nonisolated static var root: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Echo", isDirectory: true)
    }
    nonisolated static var musicFolder: URL { root.appendingPathComponent("Music", isDirectory: true) }
    nonisolated static var artworkFolder: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    nonisolated static var streamFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("EchoStream", isDirectory: true)
    }
    nonisolated static var catalogURL: URL { root.appendingPathComponent("catalog.json") }
    nonisolated static var downloadsURL: URL { root.appendingPathComponent("downloads.json") }

    /// How many songs played from the iPhone stay in the cache.
    private static let streamCacheSize = 6

    // MARK: Loading

    func load() {
        let manager = FileManager.default
        for folder in [Self.musicFolder, Self.artworkFolder, Self.streamFolder] {
            try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        if let data = try? Data(contentsOf: Self.catalogURL) { catalog = try? JSONDecoder().decode(WatchCatalog.self, from: data) }
        let saved = (try? Data(contentsOf: Self.downloadsURL)).flatMap { try? JSONDecoder().decode([WatchSong].self, from: $0) } ?? []
        files = [:]
        for folder in [Self.streamFolder, Self.musicFolder] {
            for url in (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) { files[id] = url }
            }
        }
        // Only songs whose file is really here.
        downloads = Dictionary(saved.filter { files[$0.id]?.deletingLastPathComponent().lastPathComponent == "Music" }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
        rebuildIndex()
        measure()
    }

    private func rebuildIndex() {
        var index = Dictionary((catalog?.songs ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, song) in downloads where index[id] == nil { index[id] = song }
        self.index = index
    }

    private func measure() {
        downloadBytes = downloads.keys.reduce(Int64(0)) { total, id in
            guard let url = files[id], let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber else { return total }
            return total + size.int64Value
        }
    }

    private func saveDownloads() {
        if let data = try? JSONEncoder().encode(Array(downloads.values)) { try? data.write(to: Self.downloadsURL, options: .atomic) }
    }

    // MARK: Reading

    /// Every song, the iPhone's when known, else the ones on this Watch.
    var songs: [WatchSong] {
        if let catalog { return catalog.songs }
        return downloads.values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var playlists: [WatchPlaylist] { catalog?.playlists ?? [] }

    func song(_ id: UUID) -> WatchSong? { index[id] }

    func songs(in playlist: WatchPlaylist) -> [WatchSong] { playlist.songIDs.compactMap { index[$0] } }

    func isDownloaded(_ id: UUID) -> Bool { downloads[id] != nil }

    /// The audio file on the Watch, downloaded or cached.
    func localURL(for id: UUID) -> URL? {
        guard let url = files[id], FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    func artwork(for id: UUID) -> Data? {
        try? Data(contentsOf: Self.artworkFolder.appendingPathComponent("\(id.uuidString).jpg"))
    }

    // MARK: Files from the iPhone (called on WatchConnectivity's queue)

    /// Moves a received catalog where it is read from.
    nonisolated static func store(catalogFile: URL) -> URL? {
        let target = root.appendingPathComponent("catalog-incoming.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.moveItem(at: catalogFile, to: target)) != nil ? target : nil
    }

    /// Moves a received song into the music folder or the cache, with its cover.
    nonisolated static func store(songFile: URL, info: WatchSongFile, artwork: Data?) -> URL? {
        let manager = FileManager.default
        let folder = info.purpose == .download ? musicFolder : streamFolder
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true)
        try? manager.createDirectory(at: artworkFolder, withIntermediateDirectories: true)
        let ext = songFile.pathExtension.isEmpty ? "m4a" : songFile.pathExtension
        let target = folder.appendingPathComponent("\(info.song.id.uuidString).\(ext)")
        try? manager.removeItem(at: target)
        guard (try? manager.moveItem(at: songFile, to: target)) != nil else { return nil }
        if let artwork { try? artwork.write(to: artworkFolder.appendingPathComponent("\(info.song.id.uuidString).jpg"), options: .atomic) }
        return target
    }

    func loadCatalog(from url: URL) {
        guard let data = try? Data(contentsOf: url), let catalog = try? JSONDecoder().decode(WatchCatalog.self, from: data) else { return }
        try? FileManager.default.removeItem(at: Self.catalogURL)
        try? FileManager.default.moveItem(at: url, to: Self.catalogURL)
        self.catalog = catalog
        rebuildIndex()
        WatchModel.shared.catalogChanged()
    }

    func received(_ info: WatchSongFile, at url: URL) {
        let id = info.song.id
        // A song cached earlier and now downloaded keeps only the downloaded file.
        if let old = files[id], old != url { try? FileManager.default.removeItem(at: old) }
        files[id] = url
        if info.purpose == .download {
            downloads[id] = info.song
            pending.remove(id)
            saveDownloads()
            measure()
        } else {
            trimStreamCache()
        }
        if index[id] == nil { index[id] = info.song }
    }

    // MARK: Downloading and removing

    func download(_ ids: [UUID]) {
        stopped.subtract(ids)
        var ask: [UUID] = []
        for id in ids where downloads[id] == nil {
            // Already played from the iPhone: kept straight away, nothing to send.
            if let cached = files[id], cached.deletingLastPathComponent().lastPathComponent == Self.streamFolder.lastPathComponent,
               let song = index[id] {
                let target = Self.musicFolder.appendingPathComponent(cached.lastPathComponent)
                try? FileManager.default.removeItem(at: target)
                if (try? FileManager.default.moveItem(at: cached, to: target)) != nil {
                    files[id] = target
                    downloads[id] = song
                    continue
                }
            }
            ask.append(id)
        }
        saveDownloads()
        measure()
        guard !ask.isEmpty else { WatchConnection.shared.reportDevice(); return }
        pending.formUnion(ask)
        WatchConnection.shared.queue(.requestSongs(ids: ask, purpose: .download))
    }

    func remove(_ ids: [UUID]) {
        for id in ids {
            if let url = files[id] { try? FileManager.default.removeItem(at: url) }
            try? FileManager.default.removeItem(at: Self.artworkFolder.appendingPathComponent("\(id.uuidString).jpg"))
            files[id] = nil
            downloads[id] = nil
            pending.remove(id)
        }
        saveDownloads()
        measure()
    }

    func removeAll() {
        remove(Array(downloads.keys))
        WatchConnection.shared.reportDevice()
    }

    /// A playlist that stays on the Watch: its songs come over now and as it changes.
    func setKept(_ playlist: WatchPlaylist, _ keep: Bool) {
        if keep {
            keptPlaylistIDs.insert(playlist.id)
            download(playlist.songIDs)
        } else {
            keptPlaylistIDs.remove(playlist.id)
            // Songs also in another kept playlist stay.
            let stillKept = Set(playlists.filter { keptPlaylistIDs.contains($0.id) }.flatMap(\.songIDs))
            remove(playlist.songIDs.filter { !stillKept.contains($0) })
            WatchConnection.shared.reportDevice()
        }
        WatchConnection.shared.queue(.keepPlaylist(id: playlist.id, keep: keep))
    }

    // MARK: Transfers

    /// Stops songs coming to the Watch; nil stops all of them.
    func cancel(_ ids: [UUID]?) {
        let all = ids ?? WatchModel.shared.incomingIDs
        pending.subtract(all)
        stopped.formUnion(all)
        WatchConnection.shared.queue(.cancelTransfers(ids: ids ?? []))
    }

    /// The iPhone stopped sending these.
    func cancelled(_ ids: [UUID]) {
        pending.subtract(ids)
    }

    /// The iPhone's list of songs on their way: stopped ones it no longer lists are done.
    func phoneSending(_ ids: [UUID]) {
        guard !stopped.isEmpty else { return }
        let listed = stopped.intersection(ids)
        if listed != stopped { stopped = listed }
    }

    /// Asks the iPhone for a song to play now.
    func stream(_ id: UUID) {
        guard localURL(for: id) == nil, !pending.contains(id) else { return }
        WatchConnection.shared.send(.requestSongs(ids: [id], purpose: .stream))
    }

    private func trimStreamCache() {
        let manager = FileManager.default
        let current = Set([WatchPlayer.shared.current?.id, WatchPlayer.shared.upcoming?.id].compactMap { $0 })
        let cached = ((try? manager.contentsOfDirectory(at: Self.streamFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [])
            .sorted {
                let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return a > b
            }
        for url in cached.dropFirst(Self.streamCacheSize) {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !current.contains(id) else { continue }
            try? manager.removeItem(at: url)
            files[id] = nil
        }
    }
}
