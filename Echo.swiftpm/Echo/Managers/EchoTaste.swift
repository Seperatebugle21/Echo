import Foundation
import Observation

/// On-device taste model. Every signal decays over time so recommendations
/// follow the listener when their taste changes, instead of being stuck with
/// what they liked months ago. Nothing leaves the device.
@MainActor @Observable
final class EchoTaste {
    static let shared = EchoTaste()
    static let enabledKey = "echoTasteLearningEnabled"

    enum Signal {
        case completed, earlySkip, skip, favorited, unfavorited, playlistAdd, downloaded

        var weight: Double {
            switch self {
            case .completed: 1
            case .earlySkip: -1.5
            case .skip: -0.4
            case .favorited: 3
            case .unfavorited: -2
            case .playlistAdd: 1.5
            case .downloaded: 1
            }
        }
    }

    /// Short memory reacts within days, long memory keeps a stable picture.
    struct Score: Codable, Equatable {
        var short = 0.0
        var long = 0.0
        var updated = Date()

        static let shortHalfLife = 7.0 * 86400
        static let longHalfLife = 30.0 * 86400

        func decayed(to now: Date) -> Score {
            let elapsed = max(0, now.timeIntervalSince(updated))
            return Score(short: short * pow(0.5, elapsed / Self.shortHalfLife),
                         long: long * pow(0.5, elapsed / Self.longHalfLife), updated: now)
        }
        func adding(_ value: Double, at now: Date) -> Score {
            var score = decayed(to: now)
            score.short = min(12, max(-12, score.short + value))
            score.long = min(25, max(-25, score.long + value))
            return score
        }
        func value(at now: Date) -> Double {
            let score = decayed(to: now)
            return score.short * 0.6 + score.long * 0.4
        }
        func longValue(at now: Date) -> Double { decayed(to: now).long }
    }

    private struct Stored: Codable {
        var songs: [UUID: Score] = [:]
        var artists: [String: Score] = [:]
        var genres: [String: Score] = [:]
        var earlySkips: [UUID: [Date]] = [:]
        var resting: [UUID: Date] = [:]
        var hiddenSongs: Set<UUID> = []
        var hiddenTracks: Set<String> = []
    }

    static let restDuration: TimeInterval = 21 * 86400
    static let earlySkipWindow: TimeInterval = 14 * 86400

    private var stored = Stored()
    private(set) var revision = 0
    var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Self.enabledKey); bump() }
    }
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("EchoTaste.json")
    }

    private init() {
        enabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = decoded
        }
    }

    // MARK: Keys

    nonisolated static func key(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    nonisolated static func trackKey(title: String, artist: String) -> String {
        key(artist) + "\u{1F}" + key(title)
    }

    // MARK: Recording

    func record(_ signal: Signal, song: Song, at now: Date = Date()) {
        guard enabled, song.podcastEpisodeID == nil else { return }
        let weight = signal.weight
        stored.songs[song.id] = (stored.songs[song.id] ?? Score(updated: now)).adding(weight, at: now)
        let artist = Self.key(song.artist)
        if !artist.isEmpty {
            stored.artists[artist] = (stored.artists[artist] ?? Score(updated: now)).adding(weight * 0.5, at: now)
        }
        if let genre = song.genre.map(Self.key), !genre.isEmpty {
            stored.genres[genre] = (stored.genres[genre] ?? Score(updated: now)).adding(weight * 0.3, at: now)
        }
        if signal == .earlySkip {
            var skips = (stored.earlySkips[song.id] ?? []).filter { now.timeIntervalSince($0) < Self.earlySkipWindow }
            skips.append(now)
            if skips.count >= 2 {
                stored.resting[song.id] = now.addingTimeInterval(Self.restDuration)
                skips.removeAll()
            }
            stored.earlySkips[song.id] = skips.isEmpty ? nil : skips
        } else if signal == .completed || signal == .favorited {
            stored.earlySkips[song.id] = nil
            if signal == .favorited { stored.resting[song.id] = nil }
        }
        bump()
        if signal == .earlySkip { AudioPlayerManager.shared.tasteDidSkip(song) }
    }

    /// Positive signal for a song that was downloaded from a suggestion.
    func recordDownloaded(title: String, artist: String, genre: String? = nil, at now: Date = Date()) {
        guard enabled else { return }
        let artistKey = Self.key(artist)
        guard !artistKey.isEmpty else { return }
        stored.artists[artistKey] = (stored.artists[artistKey] ?? Score(updated: now)).adding(Signal.downloaded.weight * 0.5, at: now)
        if let genre = genre.map(Self.key), !genre.isEmpty {
            stored.genres[genre] = (stored.genres[genre] ?? Score(updated: now)).adding(Signal.downloaded.weight * 0.3, at: now)
        }
        bump()
    }

    // MARK: Hiding

    func hide(_ song: Song) {
        stored.hiddenSongs.insert(song.id)
        stored.hiddenTracks.insert(Self.trackKey(title: song.title, artist: song.artist))
        if enabled {
            let now = Date()
            stored.songs[song.id] = (stored.songs[song.id] ?? Score(updated: now)).adding(-3, at: now)
        }
        bump()
        AudioPlayerManager.shared.tasteDidHide(song)
    }
    func hide(title: String, artist: String) {
        stored.hiddenTracks.insert(Self.trackKey(title: title, artist: artist))
        if enabled {
            let now = Date(), artistKey = Self.key(artist)
            if !artistKey.isEmpty {
                stored.artists[artistKey] = (stored.artists[artistKey] ?? Score(updated: now)).adding(-0.5, at: now)
            }
        }
        bump()
    }
    func isHidden(title: String, artist: String) -> Bool {
        stored.hiddenTracks.contains(Self.trackKey(title: title, artist: artist))
    }
    var hiddenCount: Int { stored.hiddenTracks.count }
    func unhideAll() {
        stored.hiddenSongs.removeAll()
        stored.hiddenTracks.removeAll()
        bump()
    }

    // MARK: Reading

    /// Songs that should not be recommended right now: hidden or resting after repeated early skips.
    func blocked(at now: Date = Date()) -> Set<UUID> {
        var result = stored.hiddenSongs
        for (id, until) in stored.resting where until > now { result.insert(id) }
        return result
    }
    func isBlocked(_ id: UUID, at now: Date = Date()) -> Bool {
        stored.hiddenSongs.contains(id) || (stored.resting[id].map { $0 > now } ?? false)
    }
    func songScore(_ id: UUID, at now: Date = Date()) -> Double { stored.songs[id]?.value(at: now) ?? 0 }
    func artistScore(_ artist: String, at now: Date = Date()) -> Double { stored.artists[Self.key(artist)]?.value(at: now) ?? 0 }
    func genreScore(_ genre: String?, at now: Date = Date()) -> Double {
        guard let genre, !genre.isEmpty else { return 0 }
        return stored.genres[Self.key(genre)]?.value(at: now) ?? 0
    }
    func score(for song: Song, at now: Date = Date()) -> Double {
        guard enabled else { return 0 }
        return songScore(song.id, at: now) + artistScore(song.artist, at: now) * 0.5 + genreScore(song.genre, at: now) * 0.3
    }
    /// Score for a track that is not in the library yet.
    func score(title: String, artist: String, genre: String? = nil, at now: Date = Date()) -> Double {
        guard enabled else { return 0 }
        return artistScore(artist, at: now) + genreScore(genre, at: now) * 0.5
    }
    func longTermScore(_ id: UUID, at now: Date = Date()) -> Double { stored.songs[id]?.longValue(at: now) ?? 0 }

    /// Taste per library song, ready to hand to background ranking.
    func snapshot(for songs: [Song], at now: Date = Date()) -> [UUID: Double] {
        guard enabled else { return [:] }
        var artistCache: [String: Double] = [:], genreCache: [String: Double] = [:], result: [UUID: Double] = [:]
        // Names repeat across songs: fold each distinct one once.
        var folded: [String: String] = [:]
        func key(_ value: String) -> String {
            if let known = folded[value] { return known }
            let result = Self.key(value)
            folded[value] = result
            return result
        }
        for song in songs {
            let artistKey = key(song.artist)
            let artist = artistCache[artistKey] ?? {
                let value = stored.artists[artistKey]?.value(at: now) ?? 0
                artistCache[artistKey] = value
                return value
            }()
            var genre = 0.0
            if let genreName = song.genre.map(key), !genreName.isEmpty {
                genre = genreCache[genreName] ?? {
                    let value = stored.genres[genreName]?.value(at: now) ?? 0
                    genreCache[genreName] = value
                    return value
                }()
            }
            let value = (stored.songs[song.id]?.value(at: now) ?? 0) + artist * 0.5 + genre * 0.3
            if abs(value) > 0.001 { result[song.id] = value }
        }
        return result
    }

    var hasSignals: Bool { !stored.songs.isEmpty || !stored.artists.isEmpty }

    func reset() {
        let hiddenSongs = stored.hiddenSongs, hiddenTracks = stored.hiddenTracks
        stored = Stored()
        stored.hiddenSongs = hiddenSongs
        stored.hiddenTracks = hiddenTracks
        bump()
    }

    // MARK: Persistence

    private func bump() {
        revision &+= 1
        scheduleSave()
    }
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }
    func saveNow() {
        let now = Date()
        stored.songs = stored.songs.filter { abs($0.value.decayed(to: now).long) > 0.02 || abs($0.value.decayed(to: now).short) > 0.02 }
        stored.artists = stored.artists.filter { abs($0.value.decayed(to: now).long) > 0.02 }
        stored.genres = stored.genres.filter { abs($0.value.decayed(to: now).long) > 0.02 }
        stored.resting = stored.resting.filter { $0.value > now }
        stored.earlySkips = stored.earlySkips.compactMapValues { dates in
            let recent = dates.filter { now.timeIntervalSince($0) < Self.earlySkipWindow }
            return recent.isEmpty ? nil : recent
        }
        let snapshot = stored, url = Self.fileURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}

extension EchoTaste {
    /// Orders library songs for autoplay: songs close to what is playing and to
    /// the listener's recent taste come first, with enough randomness that
    /// autoplay doesn't repeat the same picks every time.
    nonisolated static func autoplayOrder(_ candidates: [Song], anchor: Song?, taste: [UUID: Double], blocked: Set<UUID>, recent: Set<UUID> = []) -> [Song] {
        // Runs on the main thread whenever a song starts: each distinct artist, genre and
        // album name is folded once, not three times for every song in the library.
        var folded: [String: String] = [:]
        func key(_ value: String) -> String {
            if let known = folded[value] { return known }
            let result = EchoTaste.key(value)
            folded[value] = result
            return result
        }
        let anchorArtist = anchor.map { key($0.artist) }
        let anchorGenre = anchor?.genre.map(key).flatMap { $0.isEmpty ? nil : $0 }
        let anchorAlbum = anchor?.album.map(key).flatMap { $0.isEmpty ? nil : $0 }
        let anchorYear = anchor?.releaseYear.flatMap { $0 > 0 ? $0 : nil }
        var scored: [(Song, Double)] = []
        for song in candidates where song.podcastEpisodeID == nil && !blocked.contains(song.id) {
            var score = min(6, max(-6, taste[song.id] ?? 0))
            if let anchorGenre, let genre = song.genre.map(key), genre == anchorGenre { score += 1.6 }
            if let anchorArtist, key(song.artist) == anchorArtist { score += 1.1 }
            if let anchorAlbum, let album = song.album.map(key), album == anchorAlbum { score += 0.4 }
            if let anchorYear, let year = song.releaseYear, year > 0, abs(year - anchorYear) <= 4 { score += 0.5 }
            if recent.contains(song.id) { score -= 3 }
            // Gumbel noise turns the scores into a weighted random draw:
            // good matches come more often, but never the same list twice.
            let uniform = Double.random(in: 0.0001..<1)
            score += -log(-log(uniform)) * 1.5
            scored.append((song, score))
        }
        scored.sort { $0.1 > $1.1 }
        return SmartMusicSelection.diverse(scored.map(\.0), limit: scored.count)
    }
}
