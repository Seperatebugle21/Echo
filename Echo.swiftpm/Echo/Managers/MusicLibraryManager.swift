import Foundation
import SwiftUI
import UIKit
import AVFoundation

@Observable
class MusicLibraryManager {
    
    static let shared = MusicLibraryManager()
    
    // MARK: - Song Editing
    
    var editingSong: Song?
    @ObservationIgnored var isEnrichingTags = false
    var showEditSheet = false
    var songToAddToPlaylist: Song?
    
    // MARK: - Duplicate Handling Properties
    var showDuplicateAlert = false
    var duplicateSongName = ""
    var pendingDuplicateURL: URL?
    var applyToAllDuplicates = false
    var lastDuplicateChoice: DuplicateChoice?
    
    enum DuplicateChoice {
        case skip
        case replace
    }
    
    var favoriteSongIDs: [UUID] = [] {
        didSet {
            favoriteRevision &+= 1
            EchoWidgetSnapshotPublisher.requestUpdate()
        }
    }
    
    // MARK: - Songs
    
    var songs: [Song] = [] {
        didSet {
            songRevision &+= 1
            // Play dates do not change who the artists are.
            if !playDateOnlyChange { contentRevision &+= 1; scheduleArtistUpdate() }
            if !isRestoringLibrary { saveSongs() }
        }
    }

    @ObservationIgnored private var isRestoringLibrary = true
    @ObservationIgnored private var playDateOnlyChange = false
    private(set) var songRevision: UInt64 = 0
    /// Changes with the songs themselves (added, removed, edited), not with a new
    /// play date. Views that group, sort or index the whole library follow this one,
    /// so a song change does not redo that work for every song.
    private(set) var contentRevision: UInt64 = 0
    private(set) var favoriteRevision: UInt64 = 0
    @ObservationIgnored private lazy var songPersistence = SongLibraryPersistence(url: songsFileURL)
    @ObservationIgnored private var backgroundSaveTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var indexedRevision: UInt64?
    @ObservationIgnored private var matchRevision: UInt64?
    @ObservationIgnored private var songMatchIndex = LibrarySongMatchIndex()
    @ObservationIgnored private var indexedSongs: [UUID: Song] = [:]
    @ObservationIgnored private var smartResults: [UUID: SmartResult] = [:]
    private struct SmartResult {
        var definition: SmartPlaylistDefinition
        var overrides: [UUID: SmartSongOverride]
        var songRevision: UInt64
        var favoriteRevision: UInt64
        var listeningRevision: Int
        var now: Date
        var songs: [Song]
    }

    func song(withID id: UUID) -> Song? { songsByID[id] }

    private var songsByID: [UUID: Song] {
        let revision = songRevision
        if indexedRevision != revision {
            indexedSongs = Dictionary(songs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            indexedRevision = revision
        }
        return indexedSongs
    }

    /// Albums grouped once per library change. Opening an album from the player or
    /// from favorites used to regroup the whole library for one lookup.
    @ObservationIgnored private var albumIndexRevision: UInt64?
    @ObservationIgnored private var albumIndexContentRevision: UInt64?
    @ObservationIgnored private var albumIndexGroups: [AlbumGroup] = []
    @ObservationIgnored private var albumIndexByID: [String: AlbumGroup] = [:]
    /// Favorite albums are matched by their own identity; built on first use per index.
    @ObservationIgnored private var albumIndexByFavoriteID: [String: AlbumGroup]?

    var albumGroups: [AlbumGroup] {
        refreshAlbumIndex()
        return albumIndexGroups
    }

    func albumGroup(id: String) -> AlbumGroup? {
        refreshAlbumIndex()
        return albumIndexByID[id]
    }

    /// The library's album for a favorite album, without comparing it with every album.
    func albumGroup(favorite album: FavoriteAlbum) -> AlbumGroup? {
        refreshAlbumIndex()
        if albumIndexByFavoriteID == nil {
            // First match wins, like `FavoriteAlbum.localAlbum(in:)`.
            albumIndexByFavoriteID = Dictionary(albumIndexGroups.map { (FavoriteAlbum.identity(title: $0.name, artist: $0.artist), $0) },
                                                uniquingKeysWith: { first, _ in first })
        }
        return albumIndexByFavoriteID?[album.id]
    }

    private func refreshAlbumIndex() {
        let revision = songRevision
        guard albumIndexRevision != revision else { return }
        if albumIndexContentRevision == contentRevision {
            // Only play dates, lyrics or inspected flags changed: the albums stay the
            // same, so their songs are refreshed instead of grouping the library again
            // after every song that plays.
            let index = songsByID
            albumIndexGroups = albumIndexGroups.map { $0.replacingSongs($0.songs.compactMap { index[$0.id] }) }
        } else {
            albumIndexGroups = EchoPerformance.measure("Album index") { LibraryAlbums.groups(from: songs) }
            albumIndexContentRevision = contentRevision
        }
        albumIndexByID = Dictionary(albumIndexGroups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        albumIndexByFavoriteID = nil
        albumIndexRevision = revision
    }

    private(set) var artistGroups: [ArtistGroup] = []
    private(set) var isLoadingArtists = false
    private(set) var artistGroupsByID: [String: ArtistGroup] = [:]
    @ObservationIgnored private var artistUpdateGeneration = 0
    @ObservationIgnored private var pendingArtistUpdate: DispatchWorkItem?
    @ObservationIgnored private let artistQueue = DispatchQueue(
        label: "com.echomusic.artist-index", qos: .userInitiated
    )

    private func scheduleArtistUpdate() {
        artistUpdateGeneration += 1
        let generation = artistUpdateGeneration
        pendingArtistUpdate?.cancel()
        if !isLoadingArtists { isLoadingArtists = true }

        // Coalesce synchronous edits/imports before capturing the library snapshot.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.artistUpdateGeneration == generation else { return }
            let snapshot = self.songs
            let unknownName = String(localized: "libraryview_unknown_artist")
            let work = DispatchWorkItem { [weak self] in
                let groups = ArtistCredits.groups(for: snapshot, unknownName: unknownName)
                let byID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.artistUpdateGeneration == generation else { return }
                    self.artistGroups = groups
                    self.artistGroupsByID = byID
                    self.isLoadingArtists = false
                    self.pendingArtistUpdate = nil
                }
            }
            self.pendingArtistUpdate = work
            self.artistQueue.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
    }
    
    // MARK: - Playlists
    
    var playlists: [Playlist] = [] {
        didSet {
            savePlaylists()
        }
    }
    
    private let saveKey = "EchoSongs"
    private let playlistSaveKey = "EchoPlaylists"
    private let favoriteSaveKey = "EchoFavorites"
    
    
    init() {
        loadSongs()
        loadPlaylists()
        loadFavorites()
        removeMissingSongReferences()
        isRestoringLibrary = false
        syncDocumentsFolder()
        // Measure loudness of the library in the background, after launch work settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.measureLoudness() }
    }

    /// Queues every library track for loudness measuring (skips measured ones).
    func measureLoudness() {
        let urls = songs.filter { $0.podcastEpisodeID == nil }.compactMap { getURL(for: $0) }
        LoudnessNormalizer.shared.measure(urls, urgent: false)
    }
    
    func removeAllLyrics() {
        
        // One library change for all songs, not four per song.
        var updated = songs
        for index in updated.indices {
            updated[index].lyrics = nil
            updated[index].syncedLyrics = nil
            updated[index].lyricsSource = nil
            updated[index].lyricsSourceURL = nil
        }
        publishKeepingContent(updated)
        
        print("Alle opgeslagen lyrics verwijderd")
    }
    
    
    func updateLyrics(
        for song: Song,
        lyrics: String?,
        syncedLyrics: String?,
        source: LyricsProvider? = nil,
        sourceURL: URL? = nil
    ) {
        
        guard let index = songs.firstIndex(
            where: {
                $0.id == song.id
            }
        ) else {
            print("Song niet gevonden voor lyrics:", song.title)
            return
        }
        
        // One library change (saved right away), not four: every change makes the
        // library's views look at all songs again.
        var updated = songs[index]
        updated.lyrics = lyrics
        updated.syncedLyrics = syncedLyrics
        updated.lyricsSource = source?.rawValue
        updated.lyricsSourceURL = sourceURL
        playDateOnlyChange = true
        songs[index] = updated
        playDateOnlyChange = false
    }
    
    
    
    // MARK: - Song Editing
    
    @discardableResult
    func addSongs(_ songIDs: [UUID], toAlbum album: LibraryAlbumDestination) -> Int {
        var updated = songs
        let added = LibraryAlbums.add(songIDs, to: album, songs: &updated)
        if added > 0 { songs = updated }
        return added
    }

    func updateSong(
        _ song: Song,
        title: String,
        artist: String,
        genre: String? = nil,
        releaseYear: Int? = nil
    ) {
        
        if let index = songs.firstIndex(where: {
            $0.id == song.id
        }) {
            
            songs[index].title = title
            songs[index].artist = artist
            songs[index].artistNames = nil
            songs[index].genre = genre
            songs[index].releaseYear = releaseYear
        }
    }
    
    
    // MARK: - Import & Sync
    
    func syncDocumentsFolder() {
        let fileManager = FileManager.default
        guard let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        
        do {
            let fileURLs = try fileManager.contentsOfDirectory(
                at: documentsURL, 
                includingPropertiesForKeys: nil, 
                options: .skipsHiddenFiles
            )
            
            let audioExtensions: Set<String> = ["mp3", "m4a", "wav", "flac"]
            // Runs on every return to Echo: one set lookup per file instead of comparing
            // every file with every song.
            let known = Set(songs.map(\.fileName))

            // New songs join the library in one change at the end, so Home, the library
            // views, the artist index and the save run once and not once per file.
            beginImportBatch()
            defer { commitImportBatch(ending: true) }

            for url in fileURLs {
                let extensionName = url.pathExtension.lowercased()
                let fileName = url.lastPathComponent
                
                guard audioExtensions.contains(extensionName) else { continue }
                
                if !known.contains(fileName) {
                    importSong(from: url)
                    
                    // Als er een dubbel nummer is gevonden en de gebruiker moet nog kiezen,
                    // onderbreken we de synchronisatie tijdelijk tot de gebruiker kiest.
                    if showDuplicateAlert {
                        break
                    }
                }
            }
        } catch {
            print("Fout bij synchroniseren van de map:", error)
        }
    }
    
    /// Songs imported by `syncDocumentsFolder` that are not in `songs` yet.
    @ObservationIgnored private var importBatch: [Song]?

    private func beginImportBatch() {
        if importBatch == nil { importBatch = [] }
    }

    /// Adds the batched songs to the library in one change.
    private func commitImportBatch(ending: Bool = false) {
        guard let batch = importBatch else { return }
        importBatch = ending ? nil : []
        guard !batch.isEmpty else { return }
        songs.append(contentsOf: batch)
        Task { @MainActor in await self.enrichMissingTags() }
    }

    private func addImportedSong(_ song: Song) {
        if importBatch != nil {
            importBatch?.append(song)
        } else {
            songs.append(song)
            Task { @MainActor in await self.enrichMissingTags() }
        }
    }

    func importSong(from url: URL) {
        let accessGranted = url.startAccessingSecurityScopedResource()
        
        defer {
            if accessGranted {
                url.stopAccessingSecurityScopedResource()
            }
        }
        
        let fileName = url.lastPathComponent
        let isInternalFile = url.deletingLastPathComponent().path == FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        
        // Controleer of het nummer al bestaat in de bibliotheek
        if songs.contains(where: { $0.fileName == fileName }) || importBatch?.contains(where: { $0.fileName == fileName }) == true {
            // Duplicates are resolved against the library itself, as before batching.
            commitImportBatch()
            
            // Als "Pas toe op alle" eerder gekozen is, voer die keuze direct uit
            if applyToAllDuplicates, let choice = lastDuplicateChoice {
                resolveDuplicate(choice: choice, incomingURL: url, fileName: fileName, isInternal: isInternalFile)
                return
            }
            
            // Anders tonen we de alert en bewaren we de data
            duplicateSongName = fileName
            pendingDuplicateURL = url
            showDuplicateAlert = true
            print("Nummer bestaat al. Wachten op gebruikerskeuze.")
            return
        }
        
        let destination = FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
        
        do {
            if !FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.copyItem(
                    at: url,
                    to: destination
                )
            }
            
            let asset = AVAsset(url: destination)
            
            var title = url.deletingPathExtension().lastPathComponent
            var artist = "Onbekende artiest"
            var album: String?
            var coverData: Data?
            
            for item in asset.commonMetadata {
                guard let key = item.commonKey else { continue }
                
                switch key {
                case .commonKeyTitle:
                    if let value = item.stringValue { title = value }
                case .commonKeyArtist:
                    if let value = item.stringValue { artist = value }
                case .commonKeyAlbumName:
                    if let value = item.stringValue { album = value }
                case .commonKeyArtwork:
                    if let data = item.dataValue { coverData = data }
                default:
                    break
                }
            }
            
            // Dubbele titel/artiest check
            let isSameRecording: (Song) -> Bool = {
                $0.title.caseInsensitiveCompare(title) == .orderedSame &&
                $0.artist.caseInsensitiveCompare(artist) == .orderedSame
            }
            if songs.contains(where: isSameRecording) || importBatch?.contains(where: isSameRecording) == true {
                commitImportBatch()
                if applyToAllDuplicates, let choice = lastDuplicateChoice {
                    resolveDuplicate(choice: choice, incomingURL: destination, fileName: fileName, isInternal: true)
                    return
                }
                
                duplicateSongName = title
                pendingDuplicateURL = destination
                showDuplicateAlert = true
                print("Dit nummer staat al in de bibliotheek.")
                return
            }
            
            let song = Song(
                title: title,
                artist: artist,
                fileName: fileName,
                album: album,
                coverData: coverData
            )
            
            addImportedSong(song)
            print("Opgeslagen:", song.title)
            
        } catch {
            print("Import fout:", error.localizedDescription)
        }
    }
    
    // MARK: - Dubbelen Afhandelen
    
    func resolveDuplicate(choice: DuplicateChoice, applyToAll: Bool = false) {
        guard let url = pendingDuplicateURL else { return }
        
        let fileName = url.lastPathComponent
        let isInternal = url.deletingLastPathComponent().path == FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
        
        if applyToAll {
            self.applyToAllDuplicates = true
            self.lastDuplicateChoice = choice
        }
        
        resolveDuplicate(choice: choice, incomingURL: url, fileName: fileName, isInternal: isInternal)
        
        self.pendingDuplicateURL = nil
        self.showDuplicateAlert = false
        
        // Synchronisatie hervatten voor eventuele overige bestanden
        syncDocumentsFolder()
    }
    
    private func resolveDuplicate(choice: DuplicateChoice, incomingURL: URL, fileName: String, isInternal: Bool) {
        let fileManager = FileManager.default
        let destination = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(fileName)
        
        switch choice {
        case .skip:
            // Bij overslaan verwijderen we het nieuwe/geïmporteerde bestand als het al in Documents staat
            if isInternal || incomingURL != destination {
                try? fileManager.removeItem(at: incomingURL)
            }
            print("Dubbel nummer overgeslagen en opgeruimd:", fileName)
            
        case .replace:
            // Verwijder het oude nummer uit de `songs` lijst
            if let existingSong = songs.first(where: { $0.fileName == fileName || $0.title.caseInsensitiveCompare(duplicateSongName) == .orderedSame }) {
                deleteSong(existingSong)
            }
            
            // Vervang het bestand indien nodig en importeer het opnieuw
            do {
                if incomingURL != destination {
                    if fileManager.fileExists(atPath: destination.path) {
                        try fileManager.removeItem(at: destination)
                    }
                    try fileManager.copyItem(at: incomingURL, to: destination)
                }
                
                // Her-importeer als nieuw nummer
                let asset = AVAsset(url: destination)
                var title = destination.deletingPathExtension().lastPathComponent
                var artist = "Onbekende artiest"
                var album: String?
                var coverData: Data?
                
                for item in asset.commonMetadata {
                    guard let key = item.commonKey else { continue }
                    switch key {
                    case .commonKeyTitle: if let value = item.stringValue { title = value }
                    case .commonKeyArtist: if let value = item.stringValue { artist = value }
                    case .commonKeyAlbumName: if let value = item.stringValue { album = value }
                    case .commonKeyArtwork: if let data = item.dataValue { coverData = data }
                    default: break
                    }
                }
                
                let newSong = Song(title: title, artist: artist, fileName: fileName, album: album, coverData: coverData)
                songs.append(newSong)
                Task { @MainActor in await self.enrichMissingTags() }
                print("Nummer succesvol vervangen:", title)
                
            } catch {
                print("Fout bij vervangen van nummer:", error.localizedDescription)
            }
        }
    }
    
    
    // MARK: - Delete
    
    func deleteSong(_ song: Song) {
        playlists = playlists.map { playlist in
            var updatedPlaylist = playlist
            updatedPlaylist.songIDs.removeAll { $0 == song.id }
            updatedPlaylist.smartOverrides?.removeValue(forKey: song.id)
            return updatedPlaylist
        }

        favoriteSongIDs.removeAll { $0 == song.id }
        saveFavorites()

        songs.removeAll {
            $0.id == song.id
        }
        
        if let url = getURL(for: song) {
            try? FileManager.default.removeItem(at: url)
        }
    }
    
    
    func deleteAllSongs() {
        
        // Verwijder alle bestanden uit de opslag
        for song in songs {
            
            if let url = getURL(for: song) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        
        
        playlists = playlists.map { playlist in
            var updatedPlaylist = playlist
            updatedPlaylist.songIDs.removeAll()
            return updatedPlaylist
        }

        favoriteSongIDs.removeAll()
        saveFavorites()

        // Verwijder ook de bibliotheek
        songs.removeAll()
    }
    
    
    
    func isFavorite(_ song: Song) -> Bool {
        favoriteSongIDs.contains(song.id)
    }
    
    func toggleFavorite(_ song: Song) {
        
        if favoriteSongIDs.contains(song.id) {
            
            favoriteSongIDs.removeAll {
                $0 == song.id
            }
            Task { @MainActor in EchoTaste.shared.record(.unfavorited, song: song) }
            
        } else {
            
            favoriteSongIDs.append(song.id)
            Task { @MainActor in EchoTaste.shared.record(.favorited, song: song) }
        }
        
        saveFavorites()
    }
    
    var favoriteSongs: [Song] {
        let index = songsByID
        return favoriteSongIDs.compactMap { id in
            index[id]
        }
    }
    
    
    // MARK: - Save Favorites
    
    private func saveFavorites() {
        
        if let data = try? JSONEncoder().encode(favoriteSongIDs) {
            
            UserDefaults.standard.set(
                data,
                forKey: favoriteSaveKey
            )
        }
    }
    
    
    private func loadFavorites() {
        
        guard let data = UserDefaults.standard.data(
            forKey: favoriteSaveKey
        ) else {
            return
        }
        
        
        if let saved = try? JSONDecoder().decode(
            [UUID].self,
            from: data
        ) {
            
            favoriteSongIDs = saved
        }
    }
    
    
    // MARK: - Playlist
    
    @discardableResult
    func createPlaylist(
        name: String,
        imageData: Data? = nil
    ) -> Playlist {

        let playlist =
            Playlist(
                id: UUID(),
                name: name,
                songIDs: [],
                imageData: imageData
            )
        
        playlists.append(
            playlist
        )

        return playlist
    }
    
    
    func clearCache() {
        
        let fileManager = FileManager.default
        
        if let cacheURL = fileManager.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first {
            
            try? fileManager.removeItem(
                at: cacheURL
            )
        }
        
        
        print("Cache gewist")
    }
    
    /// The most recently played song (or, if none was played yet, the newest one).
    var lastPlayedSong: Song? {
        if let pending = pendingPlayDates.max(by: { $0.value < $1.value }),
           let song = song(withID: pending.key), song.podcastEpisodeID == nil { return song }
        let music = songs.filter { $0.podcastEpisodeID == nil }
        return music.filter { $0.lastPlayed != nil }
            .max { ($0.lastPlayed ?? .distantPast) < ($1.lastPlayed ?? .distantPast) }
            ?? music.max { $0.dateAdded < $1.dateAdded }
    }

    /// Play dates wait a few seconds and are applied together, so starting a song
    /// does not redraw every library view and rewrite the library at the same moment
    /// the new song is being loaded.
    @ObservationIgnored private var pendingPlayDates: [UUID: Date] = [:]
    @ObservationIgnored private var playDateFlush: DispatchWorkItem?

    func markAsPlayed(_ song: Song) {
        pendingPlayDates[song.id] = Date()
        playDateFlush?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyPendingPlayDates() }
        playDateFlush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    /// Writes waiting play dates into the library in one change.
    func applyPendingPlayDates() {
        playDateFlush?.cancel(); playDateFlush = nil
        guard !pendingPlayDates.isEmpty else { return }
        let dates = pendingPlayDates
        pendingPlayDates = [:]
        var updated = songs
        var changed = false
        for index in updated.indices {
            if let date = dates[updated[index].id] { updated[index].lastPlayed = date; changed = true }
        }
        guard changed else { return }
        publishKeepingContent(updated)
    }

    /// Publishes songs whose titles, artists, albums, genres and files stay the same
    /// (play dates, lyrics, inspected flags): saved, but nothing is regrouped or re-sorted.
    func publishKeepingContent(_ updated: [Song]) {
        playDateOnlyChange = true
        songs = updated
        playDateOnlyChange = false
    }

    /// Folded search words per song, rebuilt once per library change.
    @ObservationIgnored private var searchIndexRevision: UInt64?
    @ObservationIgnored private var searchIndex: [UUID: [String]] = [:]

    var songSearchIndex: [UUID: [String]] {
        let revision = contentRevision
        if searchIndexRevision != revision {
            let interval = EchoPerformance.begin("Search index")
            defer { EchoPerformance.end(interval) }
            var index: [UUID: [String]] = [:]
            index.reserveCapacity(songs.count)
            for song in songs {
                index[song.id] = FuzzySearch.normalizedWords([song.title, song.artist, song.album])
            }
            searchIndex = index
            searchIndexRevision = revision
        }
        return searchIndex
    }
    
    
    
    func addSong(
        _ song: Song,
        to playlist: Playlist
    ) {
        
        guard let index = playlists.firstIndex(where: {
            $0.id == playlist.id
        }) else { return }
        
        if playlists[index].smartDefinition != nil {
            var overrides = playlists[index].smartOverrides ?? [:]
            var override = overrides[song.id] ?? SmartSongOverride()
            guard override.include(at: Date()) else { return }
            overrides[song.id] = override
            playlists[index].smartOverrides = overrides
            return
        }
        if !playlists[index].songIDs.contains(song.id) {
            playlists[index].songIDs.append(song.id)
            Task { @MainActor in EchoTaste.shared.record(.playlistAdd, song: song) }
        }
    }

    @MainActor func songs(in snapshot: Playlist) -> [Song] {
        let playlist = playlists.first { $0.id == snapshot.id } ?? snapshot
        if let definition = playlist.smartDefinition {
            let recommendations = RecommendationManager.shared
            let now = SmartPlaylistClock.shared.now
            let overrides = playlist.smartOverrides ?? [:]
            let revision = songRevision, favorites = favoriteRevision, listening = recommendations.revision
            if let cached = smartResults[playlist.id], cached.definition == definition,
               cached.overrides == overrides,
               cached.songRevision == revision, cached.favoriteRevision == favorites,
               cached.listeningRevision == listening, cached.now == now {
                return cached.songs
            }
            let result = SmartPlaylistEvaluator.songs(definition, from: songs, favorites: Set(favoriteSongIDs), listening: recommendations.smartSnapshot, now: now, overrides: overrides)
            smartResults[playlist.id] = SmartResult(definition: definition, overrides: overrides, songRevision: revision,
                favoriteRevision: favorites, listeningRevision: listening, now: now, songs: result)
            return result
        }
        let index = songsByID
        return playlist.songIDs.compactMap { index[$0] }
    }

    @MainActor func songCount(in playlist: Playlist) -> Int {
        if playlist.smartDefinition != nil { return songs(in: playlist).count }
        let index = songsByID
        return playlist.songIDs.reduce(0) { $0 + (index[$1] == nil ? 0 : 1) }
    }

    func removeSong(_ song: Song, from playlist: Playlist, now: Date = Date()) {
        guard let index = playlists.firstIndex(where: { $0.id == playlist.id }) else { return }
        if playlists[index].smartDefinition != nil {
            var overrides = playlists[index].smartOverrides ?? [:]
            var override = overrides[song.id] ?? SmartSongOverride()
            override.remove(at: now)
            overrides[song.id] = override
            playlists[index].smartOverrides = overrides
        } else {
            playlists[index].songIDs.removeAll { $0 == song.id }
        }
        smartResults.removeValue(forKey: playlist.id)
    }

    /// Called exactly where a global listening start is recorded, including repeats.
    func recordSmartPlaylistPlay(_ song: Song, at now: Date) {
        var updated = playlists
        var changed = false
        for index in updated.indices where updated[index].smartDefinition != nil {
            guard var override = updated[index].smartOverrides?[song.id], override.totalSinceReset != nil else { continue }
            override.recordPlay(at: now)
            updated[index].smartOverrides?[song.id] = override
            changed = true
        }
        if changed { playlists = updated }
    }

    private func removeMissingSongReferences() {
        let availableSongIDs = Set(songs.map(\.id))

        playlists = playlists.map { playlist in
            var updatedPlaylist = playlist
            updatedPlaylist.songIDs.removeAll {
                !availableSongIDs.contains($0)
            }
            updatedPlaylist.smartOverrides = updatedPlaylist.smartOverrides?.filter { availableSongIDs.contains($0.key) }
            return updatedPlaylist
        }

        favoriteSongIDs.removeAll {
            !availableSongIDs.contains($0)
        }
        saveFavorites()
    }

    func addSong(
        _ song: Song,
        toPlaylistID playlistID: UUID,
        at position: Int
    ) {

        if let playlist = playlists.first(where: { $0.id == playlistID }), playlist.smartDefinition != nil {
            addSong(song, to: playlist)
            return
        }

        guard let playlistIndex =
            playlists.firstIndex(
                where: {
                    $0.id == playlistID
                }
            ),
              !playlists[playlistIndex]
                .songIDs
                .contains(song.id)
        else {
            return
        }

        let insertionIndex =
            min(
                max(position, 0),
                playlists[playlistIndex]
                    .songIDs.count
            )

        playlists[playlistIndex]
            .songIDs
            .insert(
                song.id,
                at: insertionIndex
            )
        Task { @MainActor in EchoTaste.shared.record(.playlistAdd, song: song) }
    }

    func songMatching(title: String, artist: String) -> Song? {
        let revision = songRevision
        if matchRevision != revision {
            songMatchIndex = LibrarySongMatchIndex(songs)
            matchRevision = revision
        }
        return songMatchIndex.song(title: title, artist: artist)
    }

    // MARK: - File URL
    
    func getURL(for song: Song) -> URL? {
        
        FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(song.fileName)
    }
    
    
    // MARK: - Save Songs
    
    private var songsFileURL: URL {
        FileManager.default
            .urls(
                for: .documentDirectory,
                in: .userDomainMask
            )[0]
            .appendingPathComponent("EchoSongs.json")
    }
    
    
    private func saveSongs() {
        songPersistence.submit(songs)
        EchoWidgetSnapshotPublisher.requestUpdate()
    }

    @MainActor func flushSongChanges() {
        applyPendingPlayDates()
        if backgroundSaveTask == .invalid {
            backgroundSaveTask = UIApplication.shared.beginBackgroundTask(withName: "Echo library save") { [weak self] in
                Task { @MainActor in self?.endBackgroundSongSave() }
            }
        }
        songPersistence.submit(songs, immediately: true) { [weak self] in
            Task { @MainActor in self?.endBackgroundSongSave() }
        }
    }

    @MainActor private func endBackgroundSongSave() {
        guard backgroundSaveTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundSaveTask)
        backgroundSaveTask = .invalid
    }
    
    
    private func loadSongs() {

        do {

            // Artwork lives in separate files next to the JSON;
            // the persistence layer reattaches it here.
            guard let loaded = try EchoPerformance.measure("Library load", { try songPersistence.load() }) else {
                return
            }

            songs = loaded

            print(
                "Songs geladen:",
                songs.count
            )
            
        } catch {
            
            print(
                "Songs laden mislukt:",
                error.localizedDescription
            )
        }
    }
    
    
    // MARK: - Save Playlists
    
    private func savePlaylists() {
        
        if let data = try? JSONEncoder().encode(playlists) {
            UserDefaults.standard.set(
                data,
                forKey: playlistSaveKey
            )
        }
    }
    
    
    private func loadPlaylists() {
        
        guard let data = UserDefaults.standard.data(
            forKey: playlistSaveKey
        ) else { return }
        
        if let saved = try? JSONDecoder().decode(
            [Playlist].self,
            from: data
        ) {
            playlists = saved
        }
    }
    
    
    func deletePlaylist(_ playlist: Playlist) {
        playlists.removeAll {
            $0.id == playlist.id
        }
    }
    
}
