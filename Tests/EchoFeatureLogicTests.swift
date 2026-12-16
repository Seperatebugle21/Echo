import Foundation
import XCTest

final class EchoFeatureLogicTests: XCTestCase {
    func testNowPlayingArtistNavigationUsesCurrentLibraryAndStructuredCredits() {
        let playing = Song(title: "Track", artist: "An Unknown & Band, Guest", fileName: "track.m4a",
            artistNames: ["An Unknown & Band", "Guest", "GUEST"])
        let other = Song(title: "Other Track", artist: "Guest", fileName: "other.m4a")
        let guest = ArtistGroup(name: "Guest", songs: [playing, other])
        let groups = ArtistCredits.navigationGroups(for: playing, indexedGroups: [guest.id: guest])
        XCTAssertEqual(groups.map(\.name), ["An Unknown & Band", "Guest"])
        XCTAssertEqual(groups[0].songs.map(\.id), [playing.id])
        XCTAssertEqual(groups[1].songs.map(\.id), [playing.id, other.id])
        XCTAssertEqual(groups.map(\.id), groups.map { ArtistCredits.key($0.name) })
    }

    func testNowPlayingArtistNavigationResolvesSoloAndAllCollaborators() {
        let solo = Song(title: "Solo", artist: "AC/DC", fileName: "solo.m4a")
        XCTAssertEqual(ArtistCredits.navigationGroups(for: solo, indexedGroups: [:]).map(\.name), ["AC/DC"])
        let collaboration = Song(title: "Together", artist: "Alpha feat. Beta & Gamma", fileName: "together.m4a")
        let beta = ArtistGroup(name: "BETA", songs: [collaboration])
        let groups = ArtistCredits.navigationGroups(for: collaboration, indexedGroups: [beta.id: beta])
        XCTAssertEqual(groups.map(\.name), ["Alpha", "BETA", "Gamma"])
        XCTAssertEqual(Set(groups.map(\.id)).count, 3)
    }

    func testNowPlayingArtistNavigationIgnoresPodcastsAndEmptyCredits() {
        var episode = Song(title: "Episode", artist: "Publisher", fileName: "episode.m4a")
        episode.podcastEpisodeID = "episode"
        XCTAssertTrue(ArtistCredits.navigationGroups(for: episode, indexedGroups: [:]).isEmpty)
        let unknown = Song(title: "Track", artist: " , & ; ", fileName: "unknown.m4a")
        XCTAssertTrue(ArtistCredits.navigationGroups(for: unknown, indexedGroups: [:]).isEmpty)
    }

    func testAlbumCompletionReusesSongsAndPreservesOriginalMetadata() throws {
        var original = Song(title: "Track", artist: "Singer & Guest", fileName: "track.m4a", album: "Single",
            coverData: Data([1, 2]), lyrics: "Lyrics", artistNames: ["Singer", "Guest"])
        original.genre = "Pop"
        original.lastPlayed = Date(timeIntervalSince1970: 123)
        var songs = [original]
        let target = LibraryAlbumDestination(name: "Album", artist: "Singer")
        XCTAssertEqual(LibraryAlbums.add([original.id, original.id], to: target, songs: &songs), 1)
        XCTAssertEqual(songs.count, 1)
        var expected = original
        expected.additionalAlbums = [target]
        XCTAssertEqual(songs[0], expected)
        let reloaded = try JSONDecoder().decode([Song].self, from: JSONEncoder().encode(songs))
        XCTAssertEqual(reloaded, songs)
        let groups = LibraryAlbums.groups(from: reloaded)
        XCTAssertEqual(groups.first { $0.name == "Album" && $0.artist == "Singer" }?.songs.map(\.id), [original.id])
        XCTAssertEqual(groups.first { $0.name == "Single" }?.songs.map(\.id), [original.id])
    }

    func testAlbumCompletionIsIdempotentAndRejectsDuplicateRecordings() {
        let first = Song(title: "  A   Song ", artist: "Beyoncé", fileName: "first.m4a", album: "Single")
        let duplicate = Song(title: "a song", artist: "Beyonce", fileName: "duplicate.m4a", album: "Other")
        var songs = [first, duplicate]
        let target = LibraryAlbumDestination(name: "Café", artist: "Artist")
        XCTAssertEqual(LibraryAlbums.add([first.id, duplicate.id], to: target, songs: &songs), 1)
        let snapshot = songs
        XCTAssertEqual(LibraryAlbums.add([first.id, duplicate.id], to: target, songs: &songs), 0)
        XCTAssertEqual(LibraryAlbums.add([first.id], to: LibraryAlbumDestination(name: " cafe ", artist: " ARTIST "), songs: &songs), 0)
        XCTAssertEqual(songs, snapshot)
        XCTAssertEqual(LibraryAlbums.groups(from: songs).first { $0.name == "Café" }?.songs.map(\.id), [first.id])
    }

    func testOriginalAlbumAndDuplicateMembershipProduceOneRow() {
        let target = LibraryAlbumDestination(name: "Album", artist: "Artist")
        var original = Song(title: "Track", artist: "Artist", fileName: "track.m4a", album: "Album")
        original.additionalAlbums = [target, target]
        let duplicate = Song(title: "track", artist: "ARTIST", fileName: "copy.m4a", album: "album")
        let groups = LibraryAlbums.groups(from: [original, original, duplicate])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].songs.map(\.id), [original.id])
        var songs = [original]
        XCTAssertEqual(LibraryAlbums.add([original.id], to: target, songs: &songs), 0)
    }

    func testAlbumMembershipIgnoresPodcastsAndMissingIDsAndSupportsLegacySongs() throws {
        let original = Song(title: "Track", artist: "Artist", fileName: "track.m4a", album: "Album")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(original)) as? [String: Any])
        object.removeValue(forKey: "additionalAlbums")
        let legacy = try JSONDecoder().decode(Song.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.additionalAlbums)
        var episode = original
        episode.podcastEpisodeID = "episode"
        var songs = [episode]
        XCTAssertEqual(LibraryAlbums.add([episode.id, UUID()], to: LibraryAlbumDestination(name: "Album", artist: "Artist"), songs: &songs), 0)
        XCTAssertTrue(LibraryAlbums.groups(from: songs).isEmpty)
        XCTAssertEqual(LibraryAlbumDestination.unique([LibraryAlbumDestination(name: " ", artist: "Artist")]), [])
    }

    func testCoverAndAutomaticNameStorageMigration() throws {
        let json = "{\"id\":\"\(UUID().uuidString)\",\"name\":\"Meest beluisterd\",\"songIDs\":[]}"
        let legacy = try JSONDecoder().decode(Playlist.self, from: Data(json.utf8))
        XCTAssertNil(legacy.builtinCoverID); XCTAssertNil(legacy.automaticNameKey)
        XCTAssertEqual(legacy.displayName(language: "de"), "Meest beluisterd")
        var custom = legacy; custom.name = "  My name 🎶  "; custom.builtinCoverID = "illustration-04"
        let decoded = try JSONDecoder().decode(Playlist.self, from: JSONEncoder().encode(custom))
        XCTAssertEqual(decoded.name, custom.name); XCTAssertEqual(decoded.builtinCoverID, "illustration-04")
        XCTAssertEqual(decoded.displayName(language: "fr"), custom.name)
    }
    func testAutomaticNamesUseSelectedBundleLanguage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        defer { try? FileManager.default.removeItem(at: folder) }
        let translations = ["en": "Most played", "nl": "Meest beluisterd", "fr": "Les plus écoutés", "de": "Meistgespielt"]
        for (language, name) in translations {
            let path = folder.appendingPathComponent(language + ".lproj")
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            try "\"smart_preset_mostPlayed\" = \"\(name)\";".write(to: path.appendingPathComponent("Localizable.strings"), atomically: true, encoding: .utf8)
        }
        guard let bundle = Bundle(path: folder.path) else { preconditionFailure("Test bundle missing") }
        for (language, name) in translations {
            XCTAssertEqual(EchoLocalization.string("smart_preset_mostPlayed", language: language, bundle: bundle), name)
        }
    }
    func testSquareCropClampsPanAndPreservesCoverage() {
        for size in [CGSize(width: 800, height: 1200), CGSize(width: 1600, height: 900), CGSize(width: 1024, height: 1024)] {
            for zoom: CGFloat in [1, 2, 4] {
                let geometry = PlaylistCoverGeometry(imageSize: size, side: 300, zoom: zoom)
                for offset in [CGSize.zero, CGSize(width: -10000, height: 10000), CGSize(width: 10000, height: -10000)] {
                    let rect = geometry.drawingRect(offset: offset)
                    XCTAssertLessThanOrEqual(rect.minX, 0); XCTAssertLessThanOrEqual(rect.minY, 0)
                    XCTAssertGreaterThanOrEqual(rect.maxX, 300); XCTAssertGreaterThanOrEqual(rect.maxY, 300)
                }
            }
        }
    }
    private func song(_ title: String, year: Int? = nil, genre: String? = nil) -> Song {
        var value = Song(title: title, artist: "Artist", fileName: title + ".wav", dateAdded: Date(timeIntervalSince1970: 100))
        value.releaseYear = year; value.genre = genre; return value
    }
    private func evaluate(_ definition: SmartPlaylistDefinition, _ songs: [Song]) -> [Song] {
        SmartPlaylistEvaluator.songs(definition, from: songs, favorites: [], listening: SmartListeningSnapshot(), now: Date(timeIntervalSince1970: 1_000_000))
    }
    func testDecadeBoundariesAndMissingYear() {
        let tracks = [song("Before", year: 1979), song("Start", year: 1980), song("End", year: 1989), song("After", year: 1990), song("Unknown")]
        XCTAssertEqual(Set(evaluate(SmartPreset.eighties.definition, tracks).map(\.title)), ["Start", "End"])
    }
    func testMissingGenreOnlyMatchesMissingRule() {
        let tracks = [song("Rock", genre: "Rock"), song("None")]
        var definition = SmartPlaylistDefinition(rules: [SmartRule(field: .genre, comparison: .contains, text: "rock")])
        XCTAssertEqual(evaluate(definition, tracks).map(\.title), ["Rock"])
        definition.rules[0].comparison = .missing
        XCTAssertEqual(evaluate(definition, tracks).map(\.title), ["None"])
    }
    func testAnyAllLimitAndStableOrder() {
        let a = song("A", year: 1985, genre: "Rock"), b = song("B", year: 1995, genre: "Rock")
        var definition = SmartPreset.eighties.definition
        definition.rules.append(SmartRule(field: .genre, comparison: .equals, text: "Rock"))
        XCTAssertEqual(evaluate(definition, [b, a]).map(\.title), ["A"])
        definition.matchAll = false; definition.sort = .title; definition.limit = 1
        XCTAssertEqual(evaluate(definition, [b, a]).map(\.title), ["A"])
        definition.limit = nil; XCTAssertEqual(evaluate(definition, [b, a]).map(\.title), ["A", "B"])
    }
    func testLegacySongAndPlaylistDecode() throws {
        let old = song("Old"), restored = try JSONDecoder().decode(Song.self, from: JSONEncoder().encode(old))
        XCTAssertNil(restored.genre); XCTAssertNil(restored.releaseYear)
        let json = "{\"id\":\"\(UUID().uuidString)\",\"name\":\"Legacy\",\"songIDs\":[]}"
        XCTAssertNil(try JSONDecoder().decode(Playlist.self, from: Data(json.utf8)).smartDefinition)
        let smart = Playlist(id: UUID(), name: "80s", songIDs: [], smartDefinition: SmartPreset.eighties.definition)
        XCTAssertEqual(try JSONDecoder().decode(Playlist.self, from: JSONEncoder().encode(smart)).smartDefinition, smart.smartDefinition)
    }
    func testDailyWindowUsesCalendarDaysAndDoesNotInventHistory() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_759_406_400), id = UUID()
        let today = SmartListeningSnapshot.dayKey(now, calendar: calendar)
        let outside = SmartListeningSnapshot.dayKey(calendar.date(byAdding: .day, value: -7, to: now)!, calendar: calendar)
        let snapshot = SmartListeningSnapshot(total: [id: 99], daily: [id: [today: 3, outside: 7]])
        XCTAssertEqual(snapshot.count(id, days: nil, now: now, calendar: calendar), 99)
        XCTAssertEqual(snapshot.count(id, days: 7, now: now, calendar: calendar), 3)
        XCTAssertEqual(snapshot.count(id, days: 30, now: now, calendar: calendar), 10)
        XCTAssertEqual(SmartListeningSnapshot(total: [id: 99]).count(id, days: 30, now: now), 0)
    }
    func testCrossfadeBoundsAndEqualPowerHeadroom() {
        XCTAssertEqual(AudioTransitionPlan.make(mode: .crossfade, seconds: 12, outgoingDuration: 4, incomingDuration: 10).overlap, 2)
        for i in 0...100 {
            let a = AudioTransitionPlan.outgoingGain(Double(i) / 100), b = AudioTransitionPlan.incomingGain(Double(i) / 100)
            XCTAssertEqual(a * a + b * b, 0.5, accuracy: 0.00001); XCTAssertLessThanOrEqual(a + b, 1.00001)
        }
        XCTAssertEqual(AudioTransitionPlan.make(mode: .gapless, seconds: 5, outgoingDuration: 100, incomingDuration: 100).overlap, 0)
    }
    func testMetadataBatchPreservesEditsAndIgnoresRemovedSongs() {
        var edited = song("Edited", year: 1987, genre: "My genre")
        edited.tagsInspected = nil
        let empty = song("Empty"), removed = song("Removed"), replaced = song("Replaced")
        let updates = [edited, empty, removed, replaced].map {
            SongMetadataUpdate(id: $0.id, fileName: $0.fileName, genre: "Rock", year: 2001, readable: true)
        }
        var current = [edited, empty, replaced]
        current[2].fileName = "new-file.wav"
        XCTAssertTrue(SongMetadataUpdates.apply(updates, to: &current).changed)
        XCTAssertEqual(current[0].genre, "My genre"); XCTAssertEqual(current[0].releaseYear, 1987)
        XCTAssertEqual(current[1].genre, "Rock"); XCTAssertEqual(current[1].releaseYear, 2001)
        XCTAssertNil(current[2].genre); XCTAssertNil(current[2].tagsInspected)
        XCTAssertEqual(current.count, 3)
        XCTAssertFalse(SongMetadataUpdates.apply(updates, to: &current).changed)
    }
    func testPrecomputedCountsMatchWindowsAndSort() {
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_759_406_400)
        let a = song("A"), b = song("B"), c = song("C")
        let today = SmartListeningSnapshot.dayKey(now, calendar: calendar)
        let older = SmartListeningSnapshot.dayKey(calendar.date(byAdding: .day, value: -10, to: now)!, calendar: calendar)
        let future = SmartListeningSnapshot.dayKey(calendar.date(byAdding: .day, value: 1, to: now)!, calendar: calendar)
        let snapshot = SmartListeningSnapshot(total: [a.id: 99, b.id: 20], daily: [a.id: [today: 2, older: 8, future: 100], b.id: [today: 4]])
        for days: Int? in [nil, 0, 7, 30, 90] {
            let counts = snapshot.counts(days: days, now: now, calendar: calendar)
            for track in [a, b, c] {
                XCTAssertEqual(counts[track.id] ?? 0, snapshot.count(track.id, days: days, now: now, calendar: calendar))
            }
        }
        let localToday = SmartListeningSnapshot.dayKey(now)
        let localSnapshot = SmartListeningSnapshot(total: [a.id: 99, b.id: 20], daily: [a.id: [localToday: 2], b.id: [localToday: 4]])
        let definition = SmartPlaylistDefinition(rules: [SmartRule(periodDays: 7)], sort: .mostPlayed, periodDays: 7)
        XCTAssertEqual(SmartPlaylistEvaluator.songs(definition, from: [a, c, b], favorites: [], listening: localSnapshot, now: now).map(\.title), ["B", "A"])
    }
    func testBackgroundStorageKeepsLatestSnapshotAndDeletion() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        let persistence = SongLibraryPersistence(url: url)
        let snapshotWritten = expectation(description: "Latest song snapshot written")
        var updated = song("Updated")
        updated.genre = "Rock"; updated.releaseYear = 1990
        for index in 0..<100 { persistence.submit([song("Old \(index)")]) }
        persistence.submit([updated], immediately: true) {
            XCTAssertFalse(Thread.isMainThread)
            snapshotWritten.fulfill()
        }
        // XCTest's wait services the run loop; a semaphore blocks the test
        // thread while the simulator is completing background file work.
        wait(for: [snapshotWritten], timeout: 30)
        XCTAssertEqual(try JSONDecoder().decode([Song].self, from: Data(contentsOf: url)), [updated])
        let deletionWritten = expectation(description: "Empty song snapshot written")
        persistence.submit([], immediately: true) { deletionWritten.fulfill() }
        wait(for: [deletionWritten], timeout: 30)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertEqual(try JSONDecoder().decode([Song].self, from: Data(contentsOf: url)), [])
    }
    func testArtworkIsStoredOutsideLibraryJSONAndLoadedOnDemand() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = SongArtworkStore.shared
        let originalDirectory = store.artworkDirectory
        store.useDirectory(folder.appendingPathComponent("Artwork", isDirectory: true))
        defer { store.useDirectory(originalDirectory); try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("EchoSongs.json")
        let cover = Data(repeating: 7, count: 4096), image = Data([1, 2, 3])

        // A library saved by an older version keeps artwork inside the JSON.
        let legacyID = UUID(), plainID = UUID()
        let legacy: [[String: Any]] = [
            ["id": legacyID.uuidString, "title": "Art", "artist": "Artist", "fileName": "Art.wav",
             "dateAdded": 100, "coverData": cover.base64EncodedString(), "imageData": image.base64EncodedString()],
            ["id": plainID.uuidString, "title": "Plain", "artist": "Artist", "fileName": "Plain.wav", "dateAdded": 100]
        ]
        try JSONSerialization.data(withJSONObject: legacy).write(to: url)

        let persistence = SongLibraryPersistence(url: url)
        let loaded = try XCTUnwrap(persistence.load())
        XCTAssertEqual(loaded.map(\.id), [legacyID, plainID])
        XCTAssertEqual(loaded[0].coverData, cover); XCTAssertEqual(loaded[0].imageData, image)
        XCTAssertNil(loaded[1].coverData)
        try saveAndWait(persistence, loaded)

        // The JSON no longer carries artwork; the store's files do.
        let json = try Data(contentsOf: url)
        XCTAssertLessThan(json.count, 1024)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("coverData"))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: store.artworkDirectory.path)),
                       [legacyID.uuidString + "-cover", legacyID.uuidString + "-image"])

        // A fresh load (as after relaunch, with an empty cache) reads artwork from disk.
        store.useDirectory(store.artworkDirectory)
        let reloaded = try XCTUnwrap(SongLibraryPersistence(url: url).load())
        XCTAssertEqual(reloaded, loaded)
        XCTAssertEqual(reloaded[0].coverData, cover)

        // Removing a cover changes the song and removes its file; deleting a song removes the rest.
        var noCover = reloaded[0]
        let before = noCover
        noCover.coverData = nil
        XCTAssertNotEqual(noCover, before)
        XCTAssertNil(noCover.coverData)
        try saveAndWait(persistence, [noCover])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.artworkDirectory.path), [legacyID.uuidString + "-image"])
        try saveAndWait(persistence, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.artworkDirectory.path), [])
    }
    func testAssigningTheSameArtworkDoesNotChangeTheSong() {
        var value = song("Same")
        value.coverData = Data([9, 9])
        let assigned = value
        value.coverData = Data([9, 9])
        XCTAssertEqual(value, assigned)
        value.coverData = Data([8])
        XCTAssertNotEqual(value, assigned)
    }
    func testLoadReturnsNilWithoutSavedLibrary() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        XCTAssertNil(try SongLibraryPersistence(url: url).load())
    }
    private func saveAndWait(_ persistence: SongLibraryPersistence, _ songs: [Song]) throws {
        let written = expectation(description: "Library written")
        persistence.submit(songs, immediately: true) { written.fulfill() }
        wait(for: [written], timeout: 30)
    }
    func testMixMatchesCompatibleTempoAndFallsBackForOthers() {
        let outro = BeatAnalysis(bpm: 120, confidence: 0.9, firstBeat: 0.2), intro = BeatAnalysis(bpm: 116, confidence: 0.9, firstBeat: 0.1)
        let matched = AudioTransitionPlan.make(mode: .mix, seconds: 5, outgoingDuration: 120, incomingDuration: 120, outro: outro, intro: intro)
        XCTAssertTrue(matched.beatMatched); XCTAssertEqual(matched.overlap, 4)
        XCTAssertEqual(matched.incomingRate, 120 / 116.0, accuracy: 0.001); XCTAssertTrue((0.92...1.08).contains(matched.incomingRate))
        XCTAssertTrue((0...0.5).contains(matched.outgoingTrim))
        let incompatible = AudioTransitionPlan.make(mode: .mix, seconds: 5, outgoingDuration: 120, incomingDuration: 120, outro: outro, intro: BeatAnalysis(bpm: 150, confidence: 0.9))
        XCTAssertFalse(incompatible.beatMatched); XCTAssertEqual(incompatible.incomingRate, 1)
        XCTAssertFalse(AudioTransitionPlan.make(mode: .mix, seconds: 5, outgoingDuration: 100, incomingDuration: 100).beatMatched)
    }
    func testBeatDetectorFindsOffsetBeatPhase() {
        var samples = [Float](repeating: 0, count: 12000)
        for beat in 0..<24 {
            let start = 170 + beat * 500
            for frame in 0..<10 { samples[start + frame] = 1 }
        }
        let result = BeatDetector.analyze(samples, sampleRate: 1000)
        XCTAssertEqual(result.bpm, 120, accuracy: 1)
        XCTAssertEqual(result.firstBeat, 0.17, accuracy: 0.01)
        XCTAssertGreaterThan(result.confidence, 0.35)
    }
    func testBeatDetectorRecognizesSyntheticRhythmAndSilence() {
        let rate = 11025.0
        var samples = [Float](repeating: 0, count: Int(rate * 12))
        for beat in 0..<24 {
            let start = Int(Double(beat) * rate / 2)
            for frame in 0..<300 { samples[start + frame] = Float(exp(-Double(frame) / 45) * cos(Double(frame) * 0.06)) }
        }
        let result = BeatDetector.analyze(samples, sampleRate: rate)
        XCTAssertEqual(result.bpm, 120, accuracy: 3); XCTAssertGreaterThan(result.confidence, 0.35)
        XCTAssertEqual(BeatDetector.analyze([Float](repeating: 0, count: 50000), sampleRate: rate).confidence, 0)
    }

    func testWhitespaceCollapsingMatchesRegularExpression() {
        let samples = ["", " ", "a", "a b", "a  b", " a ", "a\tb", "a\nb", "a\u{00A0}b", "a \u{3000} b",
                       "Ünïcode  name", "a\u{2003}\u{2003}b", "\u{0085}", "AC/DC", "a\u{200B}b"]
        for sample in samples {
            XCTAssertEqual(sample.collapsingWhitespaceRuns(),
                           sample.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression), sample.debugDescription)
        }
    }

    func testAlbumGroupKeepsItsIdentityWhenSongsAreRefreshed() {
        let song = Song(title: "One", artist: "Ana  Lee", fileName: "one.mp3", album: "Café")
        let group = AlbumGroup(name: "Café", artist: "Ana  Lee", songs: [song])
        XCTAssertEqual(group.id, LibraryAlbumDestination(name: "Café", artist: "Ana  Lee").identity)
        var played = song
        played.lastPlayed = Date()
        let refreshed = group.replacingSongs([played])
        XCTAssertEqual(refreshed.id, group.id)
        XCTAssertEqual(refreshed.songs.first?.lastPlayed, played.lastPlayed)
        XCTAssertEqual(LibraryAlbums.groups(from: [song]).first?.id, group.id)
    }
}

