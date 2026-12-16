import Foundation

/// Local-only selection rules shared by Home's session cache and its tests.
enum HomeMusicSelection {
    static func diverse(_ ranked: [Song], limit: Int) -> [Song] {
        guard limit > 0, !ranked.isEmpty else { return [] }
        // Each artist is normalized once and then compared as a small number. Folding
        // the artist of every remaining song for every pick (a regular expression each
        // time) took seconds on the main thread with a few thousand songs.
        let artists = ArtistIndex(ranked.map(\.artist))
        var remaining = Array(zip(ranked, artists.ids))
        var result: [Song] = []
        var seen = Set<UUID>()
        var counts = [Int](repeating: 0, count: artists.count)
        var lastArtist = -1
        while !remaining.isEmpty && result.count < limit {
            var least = Int.max
            for entry in remaining where counts[entry.1] < least { least = counts[entry.1] }
            let index = remaining.firstIndex { counts[$0.1] == least && $0.1 != lastArtist }
                ?? remaining.firstIndex { counts[$0.1] == least } ?? 0
            let (song, artist) = remaining.remove(at: index)
            guard seen.insert(song.id).inserted else { continue }
            result.append(song)
            counts[artist] += 1
            lastArtist = artist
        }
        return result
    }

    static func rediscover(_ songs: [Song], now: Date = Date(), limit: Int = 24) -> [Song] {
        let cutoff = now.addingTimeInterval(-14 * 24 * 60 * 60)
        let eligible = songs.filter { ($0.lastPlayed ?? .distantPast) < cutoff }
            .sorted {
                if ($0.lastPlayed != nil) != ($1.lastPlayed != nil) { return $0.lastPlayed != nil }
                return ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast)
            }
        return diverse(eligible, limit: limit)
    }

    static func quickPicks(_ ranked: [Song], songs: [Song], now: Date = Date(), limit: Int = 12) -> [Song] {
        let recent = songs.filter { $0.lastPlayed != nil }
            .sorted { ($0.lastPlayed ?? .distantPast) > ($1.lastPlayed ?? .distantPast) }
        let forgotten = rediscover(songs, now: now, limit: 2)
        let candidates = Array(ranked.prefix(max(0, limit - 4))) + Array(recent.prefix(2)) + forgotten + ranked
        return diverse(candidates, limit: limit)
    }

    static func similar(_ songs: [Song], favorites: Set<UUID>, plays: [UUID: Int], limit: Int = 24) -> [Song] {
        // Artist credits are parsed once per distinct credit, and every song is scored
        // once. Scoring inside the sort parsed each song's credits about 25 times.
        var credits = ArtistCreditKeys()
        let seeds = songs.filter { favorites.contains($0.id) || $0.lastPlayed != nil }
        let artists = Set(seeds.flatMap { credits.keys(for: $0) })
        let genres = Set(seeds.compactMap { $0.genre?.lowercased() })
        let scored = songs.map { song -> (Song, Int) in
            let related = credits.keys(for: song).contains { artists.contains($0) }
            return (song, (related ? 10 : 0) + (song.genre.map { genres.contains($0.lowercased()) } == true ? 5 : 0)
                + (favorites.contains(song.id) ? 3 : 0) + min(plays[song.id, default: 0], 5))
        }
        return diverse(scored.sorted { $0.1 > $1.1 }.map(\.0), limit: limit)
    }

    static func resolve(_ ids: [UUID], in songs: [Song]) -> [Song] {
        resolve(ids, in: Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }))
    }

    /// The same, with an index that is already built.
    static func resolve(_ ids: [UUID], in byID: [UUID: Song]) -> [Song] {
        var seen = Set<UUID>()
        return ids.compactMap { byID[$0] }.filter { seen.insert($0.id).inserted }
    }
}

/// Artist names numbered by their normalized key, so selection loops compare
/// integers instead of folding the same names over and over.
struct ArtistIndex {
    let ids: [Int]
    let count: Int

    init(_ names: [String]) {
        var byName: [String: Int] = [:], byKey: [String: Int] = [:]
        ids = names.map { name in
            if let id = byName[name] { return id }
            let key = ArtistCredits.key(name)
            let id = byKey[key] ?? byKey.count
            byKey[key] = id
            byName[name] = id
            return id
        }
        count = byKey.count
    }
}

/// `ArtistCredits.names(for:)` mapped to keys, parsed once per distinct credit.
struct ArtistCreditKeys {
    private var cache: [String: [String]] = [:]

    mutating func keys(for song: Song) -> [String] {
        // Structured credits win over the artist text when present, so both are part of the key.
        let id = song.artistNames.map { "s\u{1E}" + $0.joined(separator: "\u{1F}") + "\u{1E}" + song.artist } ?? "a\u{1E}" + song.artist
        if let cached = cache[id] { return cached }
        let keys = ArtistCredits.names(for: song).map(ArtistCredits.key)
        cache[id] = keys
        return keys
    }
}

struct HomeDailyMix: Codable {
    let day: Date
    let songIDs: [UUID]

    func isCurrent(at now: Date, calendar: Calendar = .current) -> Bool {
        calendar.isDate(day, inSameDayAs: now)
    }
}
