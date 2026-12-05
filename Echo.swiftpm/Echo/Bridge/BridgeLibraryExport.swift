import AVFoundation
import Foundation

/// Turns what you picked in Bridge into a transfer plan: the audio files with
/// Echo's tags and lyrics, Apple's cover (or Echo's), the playlists and the
/// favorites.
@MainActor
enum BridgeLibraryExport {
    struct Selection {
        var songIDs: Set<UUID> = []
        var playlistIDs: Set<UUID> = []
        /// Also mark Echo favorites among the chosen songs as favorites in Music.
        var includeFavorites = true
    }

    static func songs(in library: MusicLibraryManager) -> [Song] {
        library.songs.filter { $0.podcastEpisodeID == nil }
    }

    static func plan(
        for selection: Selection,
        library: MusicLibraryManager,
        useAppleCovers: Bool,
        progress: @escaping (String, Double?) -> Void
    ) async -> BridgeTransferPlan {
        let playlists = library.playlists.filter { selection.playlistIDs.contains($0.id) }
        let playlistSongs = playlists.map { library.songs(in: $0).filter { $0.podcastEpisodeID == nil } }

        // Songs picked directly, then the songs of the picked playlists.
        var ordered: [Song] = []
        var included = Set<UUID>()
        for song in songs(in: library) where selection.songIDs.contains(song.id) && included.insert(song.id).inserted {
            ordered.append(song)
        }
        for song in playlistSongs.joined() where included.insert(song.id).inserted {
            ordered.append(song)
        }

        var bridgeSongs: [BridgeSong] = []
        for (index, song) in ordered.enumerated() {
            progress(bridgeText("bridge_step_preparing_song", song.title), Double(index) / Double(max(ordered.count, 1)))
            guard let url = library.getURL(for: song) else { continue }
            var bridgeSong = await bridgeSong(for: song, at: url)
            if useAppleCovers, let cover = await AppleCatalogArtwork.shared.cover(title: song.title, artist: song.artist, album: song.album) {
                bridgeSong.artworkData = cover
            }
            bridgeSongs.append(bridgeSong)
        }
        await AppleCatalogArtwork.shared.save()

        let favorites = selection.includeFavorites ? Set(library.favoriteSongIDs).intersection(included) : []
        return BridgeTransferPlan(
            songs: bridgeSongs,
            playlists: zip(playlists, playlistSongs).map { (name: $0.displayName(), songIDs: $1.map(\.id)) },
            favoriteIDs: favorites
        )
    }

    private static func bridgeSong(for song: Song, at url: URL) async -> BridgeSong {
        let asset = AVURLAsset(url: url)
        let seconds = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension.lowercased()
        let lyrics = [song.lyrics, song.syncedLyrics]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let album = song.album?.trimmingCharacters(in: .whitespacesAndNewlines)

        var bridgeSong = BridgeSong(
            localURL: url,
            title: song.title.isEmpty ? url.deletingPathExtension().lastPathComponent : song.title,
            artist: song.artist.isEmpty ? bridgeText("bridge_unknown_artist") : song.artist,
            album: (album?.isEmpty == false ? album : nil) ?? bridgeText("bridge_unknown_album"),
            genre: BridgeSong.canonicalGenre(song.genre),
            year: song.releaseYear ?? 0,
            durationMs: seconds.isFinite ? Int(seconds * 1000) : 0,
            fileSize: size,
            remoteFilename: BridgeSong.generateRemoteFilename(withExtension: ext),
            artworkData: song.coverData ?? song.imageData
        )
        bridgeSong.sourceID = song.id
        bridgeSong.lyrics = lyrics
        return bridgeSong
    }
}
