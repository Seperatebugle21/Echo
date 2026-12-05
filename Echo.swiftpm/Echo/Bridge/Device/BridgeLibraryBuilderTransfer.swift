import Foundation
import SQLite3

// MARK: - One Bridge run
extension BridgeLibraryBuilder {
    struct AppliedTransfer {
        /// Songs that were added and whose audio still has to be copied.
        var newSongs: [BridgeSong] = []
        var artworkInfo: [ArtworkInfo] = []
        /// Echo song ID → the song's ID in the Music library.
        var pidBySource: [UUID: Int64] = [:]
        var alreadyInMusic = 0
        var playlistsCreated = 0
        var playlistsUpdated = 0
        var favorites = 0
    }

    /// Adds songs, playlists and favorites to an open Music library database.
    /// A song already in the library (same title, artist and album, with its
    /// file still on the device) is reused instead of added again. A playlist
    /// whose name exists gets only the songs it is missing.
    static func apply(
        songs: [BridgeSong],
        playlists: [(name: String, songIDs: [UUID])],
        favoriteIDs: Set<UUID>,
        to db: OpaquePointer?,
        onDeviceFiles: Set<String>,
        version: BridgeDatabaseVersion,
        freshLibrary: Bool,
        now: Date = Date()
    ) throws -> AppliedTransfer {
        var applied = AppliedTransfer()

        let signatures = getExistingSongSignatures(db: db)
        let locations = locationsByPid(db: db)
        for song in songs {
            let signature = "\(song.title)|\(song.artist)|\(song.album)"
            if let pid = signatures[signature], let location = locations[pid], onDeviceFiles.contains(location) {
                if let id = song.sourceID { applied.pidBySource[id] = pid }
                applied.alreadyInMusic += 1
            } else {
                applied.newSongs.append(song)
            }
        }

        if !applied.newSongs.isEmpty {
            let inserted = try insertSongsWithExisting(
                db: db,
                songs: applied.newSongs,
                existingArtists: getExistingArtists(db: db),
                existingAlbums: getExistingAlbums(db: db),
                existingGenres: getExistingGenres(db: db),
                existingAlbumArtists: getExistingAlbumArtists(db: db),
                version: version,
                reorderSortMap: freshLibrary
            )
            applied.artworkInfo = inserted.artworkInfo
            for (song, pid) in zip(applied.newSongs, inserted.pids) {
                if let id = song.sourceID { applied.pidBySource[id] = pid }
            }
        }

        let existingPlaylists = getPlaylists(db: db)
        for playlist in playlists {
            var pids: [Int64] = []
            for id in playlist.songIDs {
                if let pid = applied.pidBySource[id], !pids.contains(pid) { pids.append(pid) }
            }
            guard !pids.isEmpty else { continue }
            if let existing = existingPlaylists.first(where: { $0.name == playlist.name }) {
                let present = playlistItemPids(db: db, containerPid: existing.pid)
                let missing = pids.filter { !present.contains($0) }
                if !missing.isEmpty {
                    try addToPlaylist(db: db, containerPid: existing.pid, songPids: missing)
                    applied.playlistsUpdated += 1
                }
            } else {
                try createPlaylist(db: db, playlistName: playlist.name, songPids: pids)
                applied.playlistsCreated += 1
            }
        }

        let favoritePids = favoriteIDs.compactMap { applied.pidBySource[$0] }
        if !favoritePids.isEmpty {
            let stamp = now.timeIntervalSinceReferenceDate
            let list = favoritePids.map(String.init).joined(separator: ",")
            try executeSQL(db, "INSERT OR IGNORE INTO item_stats (item_pid) SELECT item_pid FROM item WHERE item_pid IN (\(list))")
            try executeSQL(db, """
                UPDATE item_stats SET liked_state = 2, liked_state_changed = 1, liked_state_changed_date = \(stamp)
                WHERE item_pid IN (\(list))
            """)
            applied.favorites = Int(sqlite3_changes(db))
            // Local songs need a store id before the Music app shows them as favorites.
            _ = try fixFavoritedLocalSongs(db: db)
            if !hasFavoritesPlaylist(db: db) {
                try createFavoritesPlaylist(db: db)
            }
        }

        return applied
    }

    static func locationsByPid(db: OpaquePointer?) -> [Int64: String] {
        var locations: [Int64: String] = [:]
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT item_pid, location FROM item_extra", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let text = sqlite3_column_text(stmt, 1) {
                    locations[sqlite3_column_int64(stmt, 0)] = String(cString: text)
                }
            }
        }
        sqlite3_finalize(stmt)
        return locations
    }

    static func playlistItemPids(db: OpaquePointer?, containerPid: Int64) -> Set<Int64> {
        var pids = Set<Int64>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT item_pid FROM container_item WHERE container_pid = ?", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_int64(stmt, 1, containerPid)
            while sqlite3_step(stmt) == SQLITE_ROW {
                pids.insert(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return pids
    }
}
