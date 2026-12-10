import Foundation
import Observation

/// A station on Home: a mix made from the library for today. Stations change
/// every day; one added to the library becomes a playlist that stays as it is.
struct EchoStation: Identifiable, Hashable, Sendable, Codable {
    enum Kind: String, Sendable, Codable {
        case artistMix, artistRadio, heavyRotation, genre, favorites, discovery, decade, throwback, chill, energy
    }
    enum CoverStyle: Hashable, Sendable, Codable {
        /// Four covers of songs in the station.
        case grid
        /// A colored card with the station's name.
        case text(palette: Int, symbol: String)
        /// One artist's cover, full size, like an artist photo.
        case artist(songID: UUID)
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let songIDs: [UUID]
    let cover: CoverStyle
    /// Songs whose covers make the grid.
    let coverSongIDs: [UUID]
}

@MainActor @Observable
final class EchoStations {
    static let shared = EchoStations()

    private(set) var stations: [EchoStation] = []
    @ObservationIgnored private var preparedFor: (day: Int, count: Int)?
    @ObservationIgnored private var generation = 0

    /// Today's stations from an earlier launch, so Home shows them at once.
    private struct Saved: Codable, Sendable {
        var day: Int
        var count: Int
        var stations: [EchoStation]
    }

    private static var file: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("EchoStations.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode(Saved.self, from: data),
           saved.day == Self.day(), !saved.stations.isEmpty {
            stations = saved.stations
            preparedFor = (saved.day, saved.count)
        }
    }

    static func day(_ date: Date = Date()) -> Int {
        Int(Calendar.current.startOfDay(for: date).timeIntervalSince1970 / 86400)
    }

    /// Builds today's stations once per day, or again when the library changed a lot.
    func prepare(songs: [Song]) async {
        let day = Self.day()
        // Home asks before its songs are known; keep what is there until they are.
        guard !songs.isEmpty else { return }
        if let preparedFor, preparedFor.day == day, abs(preparedFor.count - songs.count) < 10, !stations.isEmpty { return }
        generation += 1
        let token = generation
        let library = MusicLibraryManager.shared
        let selection = RecommendationManager.shared.selectionSnapshot(songs: songs, favorites: library.favoriteSongIDs, seed: UInt64(day))
        let built = await Task.detached(priority: .utility) {
            EchoStationBuilder(selection: selection, day: day).build()
        }.value
        guard token == generation else { return }
        stations = built
        preparedFor = (day, songs.count)
        let saved = Saved(day: day, count: songs.count, stations: built)
        let file = Self.file
        Task.detached(priority: .background) {
            if let data = try? JSONEncoder().encode(saved) { try? data.write(to: file, options: .atomic) }
        }
    }

    func songs(in station: EchoStation) -> [Song] {
        let library = MusicLibraryManager.shared
        return station.songIDs.compactMap { library.song(withID: $0) }
    }
}

/// Makes the day's stations. Pure, so it runs off the main thread.
struct EchoStationBuilder: Sendable {
    let selection: SmartMusicSelection
    let day: Int

    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private func key(_ text: String) -> String { SmartMusicSelection.artistKey(text) }

    private func interest(_ song: Song) -> Double {
        let data = selection.learning[song.id] ?? .init()
        return Double(data.plays) + Double(data.completions) * 2 + (selection.favorites.contains(song.id) ? 6 : 0)
            + (selection.taste[song.id] ?? 0) * 3 - Double(data.skips)
    }

    func build() -> [EchoStation] {
        var random = Generator(state: UInt64(bitPattern: Int64(day)) &* 31 &+ 7)
        let songs = selection.songs.filter { $0.podcastEpisodeID == nil && !selection.blocked.contains($0.id) }
        guard songs.count >= 8 else { return [] }
        let byArtist = Dictionary(grouping: songs) { key($0.artist) }
        let artistNames = Dictionary(songs.map { (key($0.artist), $0.artist) }, uniquingKeysWith: { first, _ in first })
        let artistScore = byArtist.mapValues { $0.reduce(0) { $0 + max(0, interest($1)) } }
        let topArtists = artistScore.filter { $0.value > 0 && (byArtist[$0.key]?.count ?? 0) >= 2 }
            .sorted { $0.value > $1.value }.map(\.key)

        var candidates: [EchoStation] = []

        func mix(_ pool: [Song], limit: Int = 30) -> [Song] {
            let unique = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }).values
            let ranked = unique.map { ($0, interest($0) * 0.4 + Double.random(in: 0..<6, using: &random)) }
                .sorted { $0.1 > $1.1 }.map(\.0)
            return SmartMusicSelection.diverse(Array(ranked), limit: limit).shuffled(using: &random)
        }
        func similar(to seed: [Song], excludingArtists: Set<String> = []) -> [Song] {
            let genres = Set(seed.compactMap { $0.genre.map(key) }.filter { !$0.isEmpty })
            guard !genres.isEmpty else { return [] }
            return songs.filter { song in
                guard let genre = song.genre.map(key) else { return false }
                return genres.contains(genre) && !excludingArtists.contains(key(song.artist))
            }
        }
        func add(_ kind: EchoStation.Kind, id: String, title: String, subtitle: String, songs list: [Song], cover: EchoStation.CoverStyle) {
            guard list.count >= 6 else { return }
            let covers = coverSongs(list)
            candidates.append(EchoStation(id: "\(day)|\(id)", kind: kind, title: title, subtitle: subtitle,
                                          songIDs: list.map(\.id), cover: cover, coverSongIDs: covers.map(\.id)))
        }
        func palette() -> Int { Int.random(in: 0..<EchoStationPalette.count, using: &random) }

        // Mixes of two or three artists you play a lot.
        let mixArtists = Array(topArtists.prefix(8)).shuffled(using: &random)
        for index in stride(from: 0, to: min(mixArtists.count - 1, 6), by: 3) {
            let group = Array(mixArtists[index..<min(index + 3, mixArtists.count)])
            guard group.count >= 2 else { continue }
            let names = group.compactMap { artistNames[$0] }
            let pool = group.flatMap { byArtist[$0] ?? [] }
            add(.artistMix, id: "mix-" + group.joined(separator: "+"),
                title: String(format: EchoLocalization.string("station_mix_title"), names.joined(separator: ", ")),
                subtitle: EchoLocalization.string("station_mix_subtitle"),
                songs: mix(pool + similar(to: pool).prefix(10)), cover: .grid)
        }

        // One artist with music that sounds like them.
        if let artist = topArtists.prefix(5).randomElement(using: &random), let own = byArtist[artist], let name = artistNames[artist] {
            let pool = Array(own.shuffled(using: &random).prefix(14)) + similar(to: own, excludingArtists: [artist])
            let face = own.first { SongArtworkStore.shared.hasArtwork(for: $0.id) } ?? own[0]
            add(.artistRadio, id: "radio-" + artist,
                title: String(format: EchoLocalization.string("station_radio_title"), name),
                subtitle: EchoLocalization.string("station_radio_subtitle"),
                songs: mix(pool), cover: .artist(songID: face.id))
        }

        // What you can't stop playing.
        let heavy = songs.filter { (selection.learning[$0.id]?.completions ?? 0) >= 2 || (selection.taste[$0.id] ?? 0) > 1 }
        add(.heavyRotation, id: "heavy", title: EchoLocalization.string("station_heavy_title"),
            subtitle: EchoLocalization.string("station_heavy_subtitle"), songs: mix(heavy, limit: 25),
            cover: .text(palette: palette(), symbol: "flame.fill"))

        // Favorites with a few close relatives.
        let favorites = songs.filter { selection.favorites.contains($0.id) }
        add(.favorites, id: "favorites", title: EchoLocalization.string("station_favorites_title"),
            subtitle: EchoLocalization.string("station_favorites_subtitle"),
            songs: mix(favorites + similar(to: favorites).prefix(10)), cover: .grid)

        // Genres you lean towards.
        let genreScore = Dictionary(grouping: songs.filter { !($0.genre ?? "").isEmpty }) { key($0.genre ?? "") }
            .filter { $0.value.count >= 8 }
            .mapValues { list in list.reduce(0) { $0 + max(0, interest($1)) } + Double(list.count) * 0.2 }
        for genre in genreScore.sorted(by: { $0.value > $1.value }).prefix(3).map(\.key).shuffled(using: &random).prefix(2) {
            guard let list = Dictionary(grouping: songs, by: { key($0.genre ?? "") })[genre],
                  let name = list.first?.genre else { continue }
            add(.genre, id: "genre-" + genre, title: String(format: EchoLocalization.string("station_genre_title"), name),
                subtitle: EchoLocalization.string("station_genre_subtitle"), songs: mix(list),
                cover: .text(palette: palette(), symbol: "waveform"))
        }

        // Songs that fit your taste but hardly ever play.
        let rare = songs.filter { (selection.learning[$0.id]?.plays ?? 0) <= 1 }
            .sorted { (selection.taste[$0.id] ?? 0) + Double.random(in: 0..<1, using: &random) > (selection.taste[$1.id] ?? 0) + Double.random(in: 0..<1, using: &random) }
        add(.discovery, id: "discovery", title: EchoLocalization.string("station_discovery_title"),
            subtitle: EchoLocalization.string("station_discovery_subtitle"), songs: mix(Array(rare.prefix(80)), limit: 25),
            cover: .text(palette: palette(), symbol: "sparkles"))

        // A decade the library is strong in.
        let decades = Dictionary(grouping: songs.filter { ($0.releaseYear ?? 0) > 1900 }) { ($0.releaseYear ?? 0) / 10 * 10 }
            .filter { $0.value.count >= 10 }
        if let decade = decades.keys.sorted().randomElement(using: &random), let list = decades[decade] {
            add(.decade, id: "decade-\(decade)", title: String(format: EchoLocalization.string("station_decade_title"), decade),
                subtitle: EchoLocalization.string("station_decade_subtitle"), songs: mix(list),
                cover: .text(palette: palette(), symbol: "calendar"))
        }

        // Liked once, not heard in a while.
        let throwback = selection.rediscover(limit: 60)
        add(.throwback, id: "throwback", title: EchoLocalization.string("station_throwback_title"),
            subtitle: EchoLocalization.string("station_throwback_subtitle"), songs: mix(throwback, limit: 25), cover: .grid)

        // A mood for today.
        let mood: (MusicVibe, EchoStation.Kind, String) = Bool.random(using: &random)
            ? (.chill, .chill, "leaf.fill") : (.energy, .energy, "bolt.fill")
        add(mood.1, id: mood.1.rawValue, title: EchoLocalization.string("station_\(mood.1.rawValue)_title"),
            subtitle: EchoLocalization.string("station_\(mood.1.rawValue)_subtitle"),
            songs: mix(selection.vibe(mood.0, limit: 40), limit: 25), cover: .text(palette: palette(), symbol: mood.2))

        // Today's selection: always the mixes first, the rest varies by day.
        let mixes = candidates.filter { $0.kind == .artistMix || $0.kind == .artistRadio }
        let others = candidates.filter { $0.kind != .artistMix && $0.kind != .artistRadio }.shuffled(using: &random)
        var result: [EchoStation] = []
        var mixIndex = 0, otherIndex = 0
        while result.count < 8 && (mixIndex < mixes.count || otherIndex < others.count) {
            if mixIndex < mixes.count { result.append(mixes[mixIndex]); mixIndex += 1 }
            if otherIndex < others.count, result.count < 8 { result.append(others[otherIndex]); otherIndex += 1 }
        }
        return result
    }

    /// Four songs from different albums with a cover.
    private func coverSongs(_ list: [Song]) -> [Song] {
        var seen = Set<String>(), picked: [Song] = []
        for song in list where SongArtworkStore.shared.hasArtwork(for: song.id) {
            if seen.insert(key((song.album ?? song.title) + "|" + song.artist)).inserted { picked.append(song) }
            if picked.count == 4 { break }
        }
        return picked
    }
}

enum EchoStationPalette {
    static let count = 8
}
