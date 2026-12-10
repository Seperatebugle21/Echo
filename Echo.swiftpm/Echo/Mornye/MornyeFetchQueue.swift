import Foundation
import SwiftUI
import UIKit

// ============================================================
// MARK: - Mornye songs in Fetch
// ============================================================
//
// A song found in Mornye is queued in Fetch like any other download: Fetch
// asks Mornye for the file (FetchManager.mornyeAudio), then tags it, adds it
// to the library and shows it in Fetch's downloads.

/// Where a Mornye song stands in Echo.
enum MornyeTrackState: Equatable {
    case available
    case inLibrary
    case queued
    case downloading(Double)
    case done
    case failed
}

/// What was picked before a download; nil fields mean the saved defaults.
struct MornyeDownloadChoice: Equatable {
    var service: String?
    var quality: String?
    var format: FetchFormat?
    /// Set when Echo itself downloads (yt-dlp), as an MP3 at this bitrate.
    var echoQuality: FetchQuality? = nil

    static let defaults = MornyeDownloadChoice()

    func apply(to item: FetchItem) {
        if let echoQuality {
            item.usesEchoDownloader = true
            item.outputQuality = echoQuality
            item.outputFormat = .mp3
            item.mornyeService = nil
            item.mornyeQuality = nil
            return
        }
        item.usesEchoDownloader = false
        item.outputQuality = nil
        item.mornyeService = service
        item.mornyeQuality = quality
        item.outputFormat = format
    }
}

@MainActor
enum MornyeFetchQueue {

    /// The song's newest entry in Fetch's queue.
    static func queueItem(for track: MornyeItem) -> FetchItem? {
        FetchManager.shared.items.last { $0.mornyeKey == track.key }
    }

    static func state(of track: MornyeItem) -> MornyeTrackState {
        if let item = queueItem(for: track) {
            switch item.status {
            case .queued: return .queued
            case .preparing(let value), .downloading(let value), .processing(let value): return .downloading(value)
            case .completed: return .done
            case .failed: return .failed
            }
        }
        if MusicLibraryManager.shared.songMatching(title: track.title, artist: track.artist) != nil {
            return .inLibrary
        }
        return .available
    }

    /// Whether the song still needs downloading (not in the library or the queue).
    static func needsDownload(_ track: MornyeItem) -> Bool {
        switch state(of: track) {
        case .available, .failed: return track.track != nil
        default: return false
        }
    }

    // MARK: Albums in the library

    /// The library songs these tracks already are.
    private static func existingSongIDs(_ tracks: [MornyeItem]) -> [UUID] {
        var seen: Set<UUID> = []
        return tracks.compactMap {
            MusicLibraryManager.shared.songMatching(title: $0.title, artist: $0.artist)?.id
        }.filter { seen.insert($0).inserted }
    }

    /// How many songs Echo already has that are not in `album` yet.
    static func existingCount(_ tracks: [MornyeItem], toAddTo album: LibraryAlbumDestination) -> Int {
        var snapshot = MusicLibraryManager.shared.songs
        return LibraryAlbums.add(existingSongIDs(tracks), to: album, songs: &snapshot)
    }

    /// Puts the songs Echo already has in `album`, without downloading them again.
    @discardableResult
    static func addExisting(_ tracks: [MornyeItem], to album: LibraryAlbumDestination) -> Int {
        MusicLibraryManager.shared.addSongs(existingSongIDs(tracks), toAlbum: album)
    }

    /// Whether downloading would still put something in `album`: songs Echo
    /// lacks, songs it has outside the album, or queued songs headed elsewhere.
    static func needsAlbumAssignment(_ tracks: [MornyeItem], to album: LibraryAlbumDestination) -> Bool {
        if tracks.contains(where: needsDownload) || existingCount(tracks, toAddTo: album) > 0 { return true }
        return tracks.contains { track in
            guard let item = queueItem(for: track), item.queueState == .pending else { return false }
            return !item.destinationAlbums.contains { $0.identity == album.identity }
        }
    }

    /// The song also joins `album` once its download finishes.
    private static func attach(_ album: LibraryAlbumDestination, to item: FetchItem) {
        guard !item.destinationAlbums.contains(where: { $0.identity == album.identity }) else { return }
        item.destinationAlbums = LibraryAlbumDestination.unique(item.destinationAlbums + [album])
        FetchDownloadEngine.shared.updateAlbumDestinations(for: item)
    }

    /// Queues one song; a failed earlier attempt is tried again.
    @discardableResult
    static func download(
        _ track: MornyeItem,
        choice: MornyeDownloadChoice = .defaults,
        group: FetchGroup? = nil,
        playlist: (UUID, Int)? = nil,
        album: LibraryAlbumDestination? = nil
    ) -> Bool {
        guard let json = track.track else { return false }
        if let failed = queueItem(for: track), failed.queueState == .failed {
            if let songID = FetchReplacement.songID { failed.replacesSongID = songID }
            if let playlist { failed.destinationPlaylistPositions[playlist.0] = playlist.1 }
            if let album { attach(album, to: failed) }
            if failed.group == nil { failed.group = group }
            choice.apply(to: failed)
            FetchManager.shared.retry(failed)
            return true
        }
        let item = FetchItem(
            spotifyURL: identity(of: track),
            title: track.title,
            artist: track.artist,
            album: track.album.isEmpty ? nil : track.album,
            artworkURL: track.coverURL,
            permissionConfirmed: true,
            destinationPlaylistPositions: playlist.map { [$0.0: $0.1] } ?? [:]
        )
        item.mornyeTrack = json
        item.mornyeKey = track.key
        if let album { item.destinationAlbums = [album] }
        item.group = group
        choice.apply(to: item)
        FetchManager.shared.addPreparedItem(item)
        return true
    }

    /// Queues every song of an album or playlist that Echo does not have yet,
    /// as one row in the downloads list. With `asPlaylist`, the songs also
    /// form a playlist in Echo's library, in their order. Returns how many
    /// songs were queued.
    @discardableResult
    static func downloadAll(
        _ tracks: [MornyeItem],
        title: String,
        subtitle: String?,
        coverURL: URL?,
        kind: FetchGroup.Kind,
        key: String,
        asPlaylist: Bool,
        destinationAlbum: LibraryAlbumDestination? = nil,
        choice: MornyeDownloadChoice = .defaults
    ) async -> Int {
        var playlistID: UUID?
        if asPlaylist {
            var cover: Data?
            if let coverURL, let (data, response) = try? await URLSession.shared.data(from: coverURL),
               (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true {
                cover = data
            }
            playlistID = MusicLibraryManager.shared.createPlaylist(name: title, imageData: cover).id
        }

        let missing = tracks.filter(needsDownload)
        let group = missing.count > 1
            ? FetchGroup(id: "mornye|\(key)", kind: kind, title: title, subtitle: subtitle, artworkURL: coverURL)
            : nil

        var queued = 0
        for (position, track) in tracks.enumerated() {
            if position > 0, position.isMultiple(of: 20) { await Task.yield() }
            if let playlistID, let song = MusicLibraryManager.shared.songMatching(title: track.title, artist: track.artist) {
                MusicLibraryManager.shared.addSong(song, toPlaylistID: playlistID, at: position)
                continue
            }
            guard needsDownload(track) else {
                // Already on its way: it joins the album when it lands.
                if let destinationAlbum, let item = queueItem(for: track), item.queueState == .pending {
                    attach(destinationAlbum, to: item)
                }
                continue
            }
            if download(track, choice: choice, group: group, playlist: playlistID.map { ($0, position) },
                        album: destinationAlbum) { queued += 1 }
        }
        return queued
    }

    /// A stable placeholder link for Fetch's queue and records.
    private static func identity(of track: MornyeItem) -> URL {
        var components = URLComponents()
        components.scheme = "mornye"
        components.host = "track"
        components.path = "/" + [track.provider, track.id].map {
            $0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        }.joined(separator: "/")
        return components.url ?? URL(string: "mornye://track")!
    }
}


// ============================================================
// MARK: - Icons
// ============================================================

/// An extension's icon from Mornye's files, else a symbol.
struct MornyeIcon: View {

    let path: String?
    var url: URL? = nil
    var symbol = "puzzlepiece.extension.fill"
    var tint: Color = .indigo
    var size: CGFloat = 40

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        Group {
            if let image = localImage {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image { image.resizable().scaledToFill() } else { placeholder }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }

    private var localImage: UIImage? {
        guard let path, !path.isEmpty else { return nil }
        if let cached = Self.cache.object(forKey: path as NSString) { return cached }
        guard let image = UIImage(contentsOfFile: path) else { return nil }
        Self.cache.setObject(image, forKey: path as NSString)
        return image
    }

    private var placeholder: some View {
        ZStack {
            tint.opacity(0.14)
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(tint)
        }
    }
}
