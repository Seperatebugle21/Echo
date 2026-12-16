import Foundation
import XCTest

final class HomeMusicSelectionTests: XCTestCase {
    private func song(_ title: String, artist: String = "A", played: Date? = nil) -> Song {
        Song(title: title, artist: artist, fileName: title + ".mp3", lastPlayed: played)
    }

    func testDiversificationKeepsDistinctSongsAndBalancesArtists() {
        let a = (1...10).map { song("A\($0)") }
        let b = (1...4).map { song("B\($0)", artist: "B") }
        let c = (1...4).map { song("C\($0)", artist: "C") }
        let result = HomeMusicSelection.diverse(a + [a[0]] + b + c, limit: 12)
        XCTAssertEqual(result.count, 12)
        XCTAssertEqual(Set(result.map(\.id)).count, 12)
        XCTAssertEqual(Dictionary(grouping: result, by: \.artist).mapValues(\.count), ["A": 4, "B": 4, "C": 4])
        for pair in zip(result, result.dropFirst()) { XCTAssertNotEqual(pair.0.artist, pair.1.artist) }
        XCTAssertTrue(HomeMusicSelection.diverse(a, limit: 0).isEmpty)
    }

    func testRediscoveryExcludesRecentPlaybackAndHasAnUnheardFallback() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = song("Recent", played: now.addingTimeInterval(-3600))
        let old = song("Old", played: now.addingTimeInterval(-60 * 24 * 3600))
        let unheard = song("Unheard")
        XCTAssertEqual(Set(HomeMusicSelection.rediscover([recent, old, unheard], now: now).map(\.id)), [old.id, unheard.id])
        XCTAssertEqual(HomeMusicSelection.rediscover([unheard, old], now: now).first?.id, old.id)
        XCTAssertTrue(HomeMusicSelection.rediscover([recent], now: now).isEmpty)
    }

    func testQuickPicksIncludeLearnedRecentAndForgottenTracks() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let learned = (1...8).map { song("Learned \($0)") }
        let recent = song("Recent", played: now.addingTimeInterval(-3600))
        let forgotten = song("Forgotten", played: now.addingTimeInterval(-60 * 24 * 3600))
        let extras = (1...8).map { song("Extra \($0)") }
        let available = learned + [recent, forgotten] + extras
        let result = HomeMusicSelection.quickPicks(learned + extras + [recent, forgotten], songs: available, now: now)
        XCTAssertEqual(result.count, 12)
        XCTAssertTrue(result.contains { $0.id == recent.id })
        XCTAssertTrue(result.contains { $0.id == forgotten.id })
        XCTAssertTrue(result.contains { $0.id == learned[0].id })
        XCTAssertEqual(Set(result.map(\.id)).count, result.count)
    }

    func testRelatedSelectionUsesStructuredArtistCreditsAndGenre() {
        let favorite = song("Favorite", artist: "Seed")
        var related = song("Related", artist: "Other")
        related.artistNames = ["Other", "Seed"]
        let unrelated = song("Unrelated", artist: "Unknown")
        let result = HomeMusicSelection.similar([unrelated, related, favorite], favorites: [favorite.id], plays: [:])
        XCTAssertEqual(result.first?.id, favorite.id)
        XCTAssertLessThan(result.firstIndex { $0.id == related.id }!, result.firstIndex { $0.id == unrelated.id }!)
    }

    func testResolvingCachedIDsKeepsOrderAndReflectsEditsAndDeletion() {
        let a = song("A"), b = song("B"), removed = song("Removed")
        var edited = a; edited.title = "Edited"
        let result = HomeMusicSelection.resolve([b.id, removed.id, a.id, b.id], in: [edited, b])
        XCTAssertEqual(result.map(\.id), [b.id, a.id])
        XCTAssertEqual(result.last?.title, "Edited")
    }

    func testDailyMixSurvivesRelaunchUntilLocalCalendarDayChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Brussels")!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 10, day: 10, hour: 8))!
        let mix = HomeDailyMix(day: morning, songIDs: [UUID(), UUID()])
        let restored = try JSONDecoder().decode(HomeDailyMix.self, from: JSONEncoder().encode(mix))
        XCTAssertEqual(restored.songIDs, mix.songIDs)
        XCTAssertTrue(restored.isCurrent(at: morning.addingTimeInterval(12 * 3600), calendar: calendar))
        XCTAssertFalse(restored.isCurrent(at: morning.addingTimeInterval(24 * 3600), calendar: calendar))
    }

    // MARK: - Same results as the original (slow) selection rules

    /// The selection as it was written before artist keys were cached.
    private func referenceDiverse(_ ranked: [Song], limit: Int) -> [Song] {
        guard limit > 0 else { return [] }
        var remaining = ranked, result: [Song] = [], seen = Set<UUID>(), counts: [String: Int] = [:]
        while !remaining.isEmpty && result.count < limit {
            let least = remaining.map { counts[ArtistCredits.key($0.artist), default: 0] }.min() ?? 0
            let index = remaining.firstIndex {
                counts[ArtistCredits.key($0.artist), default: 0] == least
                    && (result.last.map { ArtistCredits.key($0.artist) } != ArtistCredits.key($0.artist))
            } ?? remaining.firstIndex { counts[ArtistCredits.key($0.artist), default: 0] == least } ?? 0
            let song = remaining.remove(at: index)
            guard seen.insert(song.id).inserted else { continue }
            result.append(song)
            counts[ArtistCredits.key(song.artist), default: 0] += 1
        }
        return result
    }

    private func referenceSimilar(_ songs: [Song], favorites: Set<UUID>, plays: [UUID: Int], limit: Int = 24) -> [Song] {
        let seeds = songs.filter { favorites.contains($0.id) || $0.lastPlayed != nil }
        let artists = Set(seeds.flatMap { ArtistCredits.names(for: $0).map(ArtistCredits.key) })
        let genres = Set(seeds.compactMap { $0.genre?.lowercased() })
        func score(_ song: Song) -> Int {
            let related = ArtistCredits.names(for: song).contains { artists.contains(ArtistCredits.key($0)) }
            return (related ? 10 : 0) + (song.genre.map { genres.contains($0.lowercased()) } == true ? 5 : 0)
                + (favorites.contains(song.id) ? 3 : 0) + min(plays[song.id, default: 0], 5)
        }
        return referenceDiverse(songs.sorted { score($0) > score($1) }, limit: limit)
    }

    private func varied(_ count: Int) -> [Song] {
        // Names that fold together ("ÉMILE" and "émile", extra spaces) and shared credits.
        let artists = ["Émile", "ÉMILE", "émile ", "Ana  Lee", "Ana Lee", "Duo & Friend", "Solo feat. Duo",
                       "AC/DC", "Tyler, The Creator", "Band"]
        let genres = ["Pop", "pop", "Rock", nil]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        return (0..<count).map { index in
            var item = song("Song \(index)", artist: artists[index % artists.count],
                            played: index % 3 == 0 ? now.addingTimeInterval(-Double(index) * 86_400) : nil)
            item.genre = genres[index % genres.count]
            if index % 7 == 0 { item.artistNames = ["Band", "Guest \(index % 3)"] }
            return item
        }
    }

    func testDiverseMatchesOriginalRules() {
        let songs = varied(60)
        let ranked = songs + Array(songs.prefix(10)) // duplicates, as quick picks pass them
        for limit in [0, 1, 5, 12, 24, 80] {
            XCTAssertEqual(HomeMusicSelection.diverse(ranked, limit: limit).map(\.id),
                           referenceDiverse(ranked, limit: limit).map(\.id), "limit \(limit)")
        }
        XCTAssertTrue(HomeMusicSelection.diverse([], limit: 5).isEmpty)
    }

    func testSimilarMatchesOriginalRules() {
        let songs = varied(50)
        let favorites = Set(songs.enumerated().filter { $0.offset % 5 == 1 }.map(\.element.id))
        let plays = Dictionary(uniqueKeysWithValues: songs.enumerated().map { ($0.element.id, $0.offset % 9) })
        XCTAssertEqual(HomeMusicSelection.similar(songs, favorites: favorites, plays: plays).map(\.id),
                       referenceSimilar(songs, favorites: favorites, plays: plays).map(\.id))
    }

    func testResolveWithIndexMatchesResolveWithSongs() {
        let songs = varied(10)
        let ids = [songs[3].id, UUID(), songs[1].id, songs[3].id]
        let index = Dictionary(uniqueKeysWithValues: songs.map { ($0.id, $0) })
        XCTAssertEqual(HomeMusicSelection.resolve(ids, in: index).map(\.id), HomeMusicSelection.resolve(ids, in: songs).map(\.id))
    }
}
