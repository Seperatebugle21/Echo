import Foundation

// ============================================================
// MARK: - Groups
// ============================================================
//
// Songs downloaded as a whole album or playlist share a FetchGroup and show
// as one row in the downloads list, with the songs one tap further. Songs
// downloaded on their own stay separate rows.

extension FetchGroup {

    static func spotify(_ playlist: SpotifyPlaylist) -> FetchGroup {
        FetchGroup(id: "spotify|\(playlist.id)", kind: .playlist, title: playlist.name, artworkURL: playlist.artworkURL)
    }

    @MainActor
    static func libraryPlaylist(_ id: UUID) -> FetchGroup? {
        guard let playlist = MusicLibraryManager.shared.playlists.first(where: { $0.id == id }) else { return nil }
        return FetchGroup(id: "playlist|\(id)", kind: .playlist, title: playlist.displayName())
    }

    static func album(_ album: LibraryAlbumDestination, artworkURL: URL?) -> FetchGroup {
        FetchGroup(id: "album|\(album.identity)", kind: .album, title: album.name, subtitle: album.artist, artworkURL: artworkURL)
    }

    /// "Album · Artist" or "Playlist".
    var caption: String {
        let kindName = EchoLocalization.string(kind == .album ? "fetch_group_album" : "fetch_group_playlist")
        guard let subtitle else { return kindName }
        return "\(kindName) · \(subtitle)"
    }
}

extension FetchManager {

    /// Puts the still-pending songs of `urls` that have no group yet in `group`;
    /// a single song stays on its own.
    func assign(_ group: FetchGroup, toItemsFrom urls: Set<URL>) {
        let matching = items.filter { urls.contains($0.spotifyURL) && $0.queueState == .pending && $0.group == nil }
        guard matching.count > 1 else { return }
        for item in matching { item.group = group }
    }

    func items(in group: FetchGroup) -> [FetchItem] {
        items.filter { $0.group?.id == group.id }
    }
}


// ============================================================
// MARK: - Layout
// ============================================================

/// One row of the downloads list: a song, or an album or playlist.
enum FetchQueueEntry: Identifiable {
    case song(FetchItem)
    case group(FetchGroup, [FetchItem])

    var id: String {
        switch self {
        case .song(let item): return item.id.uuidString
        case .group(let group, _): return group.id
        }
    }

    var items: [FetchItem] {
        switch self {
        case .song(let item): return [item]
        case .group(_, let items): return items
        }
    }

    /// Pending while any song is; else failed when any song failed.
    var activity: FetchActivity {
        let songs = items
        if songs.contains(where: { $0.activity == .active }) { return .active }
        if songs.contains(where: { $0.activity == .queued }) { return .queued }
        if songs.contains(where: { $0.activity == .failed }) { return .failed }
        return .completed
    }

    var finishedAt: Date {
        items.compactMap(\.finishedAt).max() ?? .distantPast
    }
}

/// The downloads list in order: what is downloading now, then the queue,
/// then failed songs, then finished songs (newest first).
struct FetchQueueLayout {
    var pending: [FetchQueueEntry] = []
    var failed: [FetchQueueEntry] = []
    var completed: [FetchQueueEntry] = []

    init(items: [FetchItem], grouped: Bool = true) {
        // Each group sits where its first song is.
        var songsByGroup: [String: [FetchItem]] = [:]
        if grouped {
            for item in items { if let id = item.group?.id { songsByGroup[id, default: []].append(item) } }
        }
        var entries: [FetchQueueEntry] = []
        var placed: Set<String> = []
        for item in items {
            if let group = item.group, let songs = songsByGroup[group.id], songs.count > 1 {
                if placed.insert(group.id).inserted { entries.append(.group(group, songs)) }
            } else {
                entries.append(.song(item))
            }
        }

        var active: [FetchQueueEntry] = []
        var queued: [FetchQueueEntry] = []
        for entry in entries {
            switch entry.activity {
            case .active: active.append(entry)
            case .queued: queued.append(entry)
            case .failed: failed.append(entry)
            case .completed: completed.append(entry)
            }
        }
        pending = active + queued
        failed.sort { $0.finishedAt > $1.finishedAt }
        completed.sort { $0.finishedAt > $1.finishedAt }
    }

    /// Changes only when rows move between or within sections, so the list
    /// animates those moves without redrawing for progress.
    var signature: [String] {
        pending.map(\.id) + ["|"] + failed.map(\.id) + ["|"] + completed.map(\.id)
    }

    var isEmpty: Bool { pending.isEmpty && failed.isEmpty && completed.isEmpty }
}
