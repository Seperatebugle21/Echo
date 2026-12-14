import Foundation
import Observation

@MainActor @Observable
final class HomeSmartSectionsModel {
    static let shared = HomeSmartSectionsModel()
    private(set) var gems: [Song] = []
    /// Library songs the taste model rates highest right now.
    private(set) var recommended: [Song] = []
    /// Songs you liked that haven't played in a while.
    private(set) var rediscover: [Song] = []
    @ObservationIgnored private var tasteGeneration = 0
    private(set) var albums: [AlbumGroup] = []
    private(set) var periods: [HistoricalMusicPeriod] = []
    private(set) var vibes: [MusicVibe: [Song]] = [:]
    private(set) var available: [Song] = []
    private(set) var week = ListeningWeek.calculate(events: [], containing: Date())
    private(set) var previousWeek = ListeningWeek.calculate(events: [], containing: Calendar.current.date(byAdding: .weekOfYear, value: -1, to: Date()) ?? Date())
    private(set) var errorKey: String?
    var selectedPeriod = 1
    @ObservationIgnored private var fingerprint: [String] = []
    /// Song → file name found on disk, so a file is checked once.
    @ObservationIgnored private var presentFiles: [UUID: String] = [:]
    @ObservationIgnored private var albumDay: Date?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var listeningGeneration = 0
    private let seed = UInt64.random(in: 0...UInt64.max)
    @ObservationIgnored private var lastSurprise: UUID?
    private init() {}

    func prepare(library: MusicLibraryManager) async {
        generation += 1; let token = generation
        // Downloads and imports change the library in quick succession: wait for a pause.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, token == generation else { return }
        let songs = library.songs, favorites = library.favoriteSongIDs
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let known = presentFiles
        let checked = await Task.detached(priority: .utility) {
            // Only files not seen before touch the disk; a big library otherwise checked
            // thousands of files each time.
            var present = known
            let local = songs.filter { song in
                guard song.podcastEpisodeID == nil else { return false }
                if present[song.id] == song.fileName { return true }
                guard FileManager.default.fileExists(atPath: documents.appendingPathComponent(song.fileName).path) else { return false }
                present[song.id] = song.fileName
                return true
            }
            // One short, stable signature instead of a line per song (it is also saved).
            var hash = StableHash()
            for song in local {
                for field in [song.id.uuidString, song.title, song.artist, song.album ?? "", song.genre ?? "", String(song.releaseYear ?? 0), song.fileName] {
                    hash.add(field)
                }
            }
            for id in favorites.map(\.uuidString).sorted() { hash.add(id) }
            return (local, [hash.hex], present)
        }.value
        guard !Task.isCancelled, token == generation else { return }
        presentFiles = checked.2
        let selection = RecommendationManager.shared.selectionSnapshot(songs: checked.0, favorites: favorites, seed: seed)
        let result = (checked.0, checked.1, selection)
        available = result.0
        // Stations are built here, not by their section: an empty section never appeared,
        // so it never asked for today's stations.
        Task { await EchoStations.shared.prepare(songs: result.0) }
        await applyTaste(result.2)
        guard !Task.isCancelled, token == generation else { return }
        let changed = fingerprint != result.1
        if !changed {
            let indexed = Dictionary(uniqueKeysWithValues: result.0.map { ($0.id, $0) })
            gems = gems.compactMap { indexed[$0.id] }
            vibes = vibes.mapValues { $0.compactMap { indexed[$0.id] } }
        }
        let day = Calendar.current.startOfDay(for: Date())
        let refreshAlbums = changed || albumDay != day
        guard changed || refreshAlbums else { return }
        let ranked = await Task.detached(priority: .utility) {
            (result.2.ranked(limit: 10, discover: true), Dictionary(uniqueKeysWithValues: MusicVibe.allCases.map { ($0, result.2.vibe($0)) }), result.2.albums())
        }.value
        guard !Task.isCancelled, token == generation else { return }
        // Commit the cache signature with its completed recommendations. A concurrent
        // library/favorite preparation must not mistake unfinished work for a ready cache.
        fingerprint = result.1
        if changed { gems = ranked.0; vibes = ranked.1 }
        if refreshAlbums {
            albums = ranked.2; albumDay = day
            // Stable IDs persist the daily ordering, while metadata is resolved from today's library.
            let defaults = UserDefaults.standard
            if defaults.stringArray(forKey: "EchoRevisitAlbumLibraryV1") == fingerprint,
               defaults.object(forKey: "EchoRevisitAlbumDayV1") as? Date == day,
               let ids = defaults.stringArray(forKey: "EchoRevisitAlbumIDsV1") {
                let indexed = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
                albums = ids.compactMap { indexed[$0] }
            }
            defaults.set(day, forKey: "EchoRevisitAlbumDayV1"); defaults.set(albums.map(\.id), forKey: "EchoRevisitAlbumIDsV1")
            defaults.set(fingerprint, forKey: "EchoRevisitAlbumLibraryV1")
        }
    }
    /// Recomputes the taste rows from the current library without waiting for a library change.
    func updateTaste(library: MusicLibraryManager) async {
        guard !available.isEmpty else { return }
        // Listening data comes from the recommendation engine; the songs on this device
        // are already known, so the library is not filtered again after every song.
        let songs = available
        await applyTaste(RecommendationManager.shared.selectionSnapshot(songs: songs, favorites: library.favoriteSongIDs, seed: seed))
    }
    private func applyTaste(_ selection: SmartMusicSelection) async {
        tasteGeneration += 1; let token = tasteGeneration
        let rows = await Task.detached(priority: .utility) {
            (selection.forYou(limit: 16), selection.rediscover(limit: 16))
        }.value
        guard token == tasteGeneration else { return }
        if recommended.map(\.id) != rows.0.map(\.id) { recommended = rows.0 }
        if rediscover.map(\.id) != rows.1.map(\.id) { rediscover = rows.1 }
    }
    func updateListening() async {
        listeningGeneration += 1; let token = listeningGeneration
        let engine = RecommendationManager.shared, events = engine.listeningEvents
        let now = Date(), previous = Calendar.current.date(byAdding: .weekOfYear, value: -1, to: now) ?? now
        let daily = engine.dailyCounts, ids = Set(available.map(\.id))
        let result = await Task.detached(priority: .utility) {
            (ListeningWeek.calculate(events: events, containing: now), ListeningWeek.calculate(events: events, containing: previous),
             HistoricalMusicPeriod.available(daily: daily, songIDs: ids, now: now))
        }.value
        guard !Task.isCancelled, token == listeningGeneration else { return }
        week = result.0; previousWeek = result.1; self.periods = result.2
        if !periods.contains(where: { $0.id == selectedPeriod }) { selectedPeriod = periods.first?.id ?? 1 }
    }
    func play(_ song: Song, queue: [Song]) -> Bool {
        let library = MusicLibraryManager.shared
        guard let current = library.song(withID: song.id), let url = library.getURL(for: current), FileManager.default.fileExists(atPath: url.path) else {
            errorKey = "smart_file_unavailable"; return false
        }
        let valid = queue.compactMap { library.song(withID: $0.id) }.filter {
            library.getURL(for: $0).map { FileManager.default.fileExists(atPath: $0.path) } == true
        }
        let player = AudioPlayerManager.shared
        player.lastPlaybackDirection = .fade; player.play(song: current, url: url, queue: valid.isEmpty ? [current] : valid)
        player.allSongs = available
        errorKey = player.playbackErrorKey; return errorKey == nil
    }
    func surprise(smart: Bool) async -> Song? {
        let player = AudioPlayerManager.shared, library = MusicLibraryManager.shared
        let recent = Array(RecommendationManager.shared.learningData.sorted { ($0.value.lastStartedAt ?? .distantPast) > ($1.value.lastStartedAt ?? .distantPast) }.prefix(10)).map(\.key)
        let excluded = Set(recent + [player.currentSong?.id, lastSurprise].compactMap { $0 })
        var pool = available.filter { !excluded.contains($0.id) }
        if pool.isEmpty { pool = available.filter { $0.id != player.currentSong?.id && $0.id != lastSurprise } }
        if pool.isEmpty { pool = available.filter { $0.id != player.currentSong?.id } }
        if pool.isEmpty { pool = available }
        let snapshot = RecommendationManager.shared.selectionSnapshot(songs: pool, favorites: library.favoriteSongIDs, seed: UInt64.random(in: 0...UInt64.max))
        let song = await Task.detached(priority: .utility) { smart ? snapshot.ranked(limit: min(5, pool.count), discover: true).randomElement() : pool.randomElement() }.value
        guard let song, play(song, queue: [song]) else { return nil }
        lastSurprise = song.id; return song
    }
    func dismissError() { errorKey = nil }
    func reportPlaybackError(_ key: String) { errorKey = key }
}

/// FNV-1a over strings: the same value on every launch, unlike Swift's Hasher.
struct StableHash: Sendable {
    private var value: UInt64 = 0xcbf29ce484222325

    mutating func add(_ text: String) {
        for byte in text.utf8 { value = (value ^ UInt64(byte)) &* 0x100000001b3 }
        value = (value ^ 0x1F) &* 0x100000001b3
    }

    var hex: String { String(value, radix: 16) }
}
