// Built on ByeTunes' injection flow by EduAlexxis (MIT License, https://github.com/EduAlexxis/ByeTunes).
// See Bridge/BridgeLicenses.swift for the full notice.

import Foundation
import IDevice
import SQLite3

/// Everything one Bridge run puts into the Music library.
struct BridgeTransferPlan {
    var songs: [BridgeSong]
    /// Playlists by name, each with the Echo song IDs in order.
    var playlists: [(name: String, songIDs: [UUID])]
    /// Echo song IDs to mark as favorite in the Music app.
    var favoriteIDs: Set<UUID>
}

struct BridgeTransferResult {
    var added = 0
    var alreadyInMusic = 0
    var playlistsCreated = 0
    var playlistsUpdated = 0
    var favorites = 0
    var skipped: [String] = []
}

enum BridgeTransferError: LocalizedError {
    case notConnected
    case nothingToTransfer
    case deviceStalled(String)
    case libraryUnreadable
    case databaseFailed(String)
    case uploadFailed(String)
    case swapFailed

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return bridgeText("bridge_error_not_connected")
        case .nothingToTransfer:
            return bridgeText("bridge_error_nothing")
        case .deviceStalled(let step):
            return bridgeText("bridge_error_stalled", step)
        case .libraryUnreadable:
            return bridgeText("bridge_error_unreadable")
        case .databaseFailed(let reason):
            return bridgeText("bridge_error_database", reason)
        case .uploadFailed(let name):
            return bridgeText("bridge_error_upload", name)
        case .swapFailed:
            return bridgeText("bridge_error_swap")
        }
    }
}

extension BridgeDevice {
    private static let dbPath = "/iTunes_Control/iTunes/MediaLibrary.sqlitedb"

    /// Copies the songs into the Music app's own folder and adds them, the
    /// playlists and the favorites to its library database in one change.
    /// The old database is backed up first and only replaced at the very end.
    func transfer(_ plan: BridgeTransferPlan, progress: @escaping @Sendable (String, Double?) -> Void) async throws -> BridgeTransferResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    continuation.resume(returning: try self.performTransfer(plan, progress: progress))
                } catch {
                    BridgeLog.log("[Bridge] Transfer failed: \(error)")
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func download(_ remotePath: String, step: String, timeout: TimeInterval) throws -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        downloadFileFromDevice(remotePath: remotePath) { data in
            result = data
            semaphore.signal()
        }
        guard awaitAFCOperation(semaphore, timeoutSeconds: timeout, step: step) else {
            throw BridgeTransferError.deviceStalled(step)
        }
        return result
    }

    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private func performTransfer(_ plan: BridgeTransferPlan, progress: @escaping (String, Double?) -> Void) throws -> BridgeTransferResult {
        var result = BridgeTransferResult()
        let fileManager = FileManager.default

        progress(bridgeText("bridge_step_connecting"), nil)
        guard ensureActiveTransport(reason: "Bridge transfer") else {
            throw BridgeTransferError.notConnected
        }

        // Songs that can be read, once each.
        var seen = Set<UUID>()
        var songs: [BridgeSong] = []
        for song in plan.songs {
            if let id = song.sourceID {
                guard seen.insert(id).inserted else { continue }
            }
            guard fileManager.isReadableFile(atPath: song.localURL.path) else {
                result.skipped.append(song.title)
                continue
            }
            songs.append(song)
        }
        guard !songs.isEmpty || !plan.playlists.isEmpty || !plan.favoriteIDs.isEmpty else {
            throw BridgeTransferError.nothingToTransfer
        }

        if killMusicBeforeInjectEnabled {
            progress(bridgeText("bridge_step_closing_music"), nil)
            let killed = terminateMusicAppIfRunning()
            BridgeLog.log("[Bridge] Music app closed: \(killed)")
        }

        let musicDir = resolvePrimaryMusicDirectory()

        progress(bridgeText("bridge_step_reading"), nil)
        var listResult: DirectoryListResult = .unknown
        let listSemaphore = DispatchSemaphore(value: 0)
        listFilesOrConfirmMissing(remotePath: musicDir) { listed in
            listResult = listed
            listSemaphore.signal()
        }
        guard awaitAFCOperation(listSemaphore, timeoutSeconds: 60, step: "listing music files") else {
            throw BridgeTransferError.deviceStalled(bridgeText("bridge_step_reading_folder"))
        }
        let onDeviceFiles: Set<String>
        switch listResult {
        case .files(let files): onDeviceFiles = Set(files)
        case .confirmedMissing: onDeviceFiles = []
        case .unknown: throw BridgeTransferError.libraryUnreadable
        }

        let dbData = try download(Self.dbPath, step: bridgeText("bridge_step_reading_library"), timeout: 180)
        let walData = try download(Self.dbPath + "-wal", step: bridgeText("bridge_step_reading_library"), timeout: 120)
        let shmData = try download(Self.dbPath + "-shm", step: bridgeText("bridge_step_reading_library"), timeout: 120)
        let hasExisting = hasUsableExistingLibrary(dbData: dbData, walData: walData, shmData: shmData)
        BridgeLog.log("[Bridge] Library: db=\(dbData?.count ?? 0) wal=\(walData?.count ?? 0) usable=\(hasExisting) files=\(onDeviceFiles.count)")

        if hasExisting, let dbData {
            BridgeBackups.save(db: dbData, wal: walData, shm: shmData)
        }

        var afc: AfcClientHandle?
        connectAfcClient(&afc)
        guard afc != nil else { throw BridgeTransferError.notConnected }
        defer { afc_client_free(afc) }
        for directory in ["/iTunes_Control", "/iTunes_Control/Music", musicDir, "/iTunes_Control/iTunes",
                          "/iTunes_Control/iTunes/Artwork", "/iTunes_Control/iTunes/Artwork/Originals",
                          "/iTunes_Control/iTunes/Artwork/Caches", "/iTunes_Control/Artwork"] {
            ensureRemoteDirectoryExists(directory, afc: afc)
        }

        // MARK: Build the new library locally
        progress(bridgeText("bridge_step_preparing_library"), nil)
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent("bridge_\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: tempDir) }
        let dbURL = tempDir.appendingPathComponent("MediaLibrary.sqlitedb")
        let version = getDatabaseVersion()

        var newSongs: [BridgeSong] = []
        var artworkInfo: [BridgeLibraryBuilder.ArtworkInfo] = []
        var pidBySource: [UUID: Int64] = [:]

        do {
            var db: OpaquePointer?
            if hasExisting, let dbData {
                try dbData.write(to: dbURL)
                if let walData, !walData.isEmpty { try walData.write(to: tempDir.appendingPathComponent("MediaLibrary.sqlitedb-wal")) }
                if let shmData, !shmData.isEmpty { try shmData.write(to: tempDir.appendingPathComponent("MediaLibrary.sqlitedb-shm")) }
                guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { throw BridgeLibraryError.databaseOpenFailed }
                if let count = firstInt64Query(db: db, sql: "SELECT COUNT(*) FROM item") {
                    try String(count).write(to: tempDir.appendingPathComponent(stagedSongCountFileName), atomically: true, encoding: .utf8)
                }
                _ = sqliteExec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
                var check = ""
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
                   let text = sqlite3_column_text(stmt, 0) {
                    check = String(cString: text)
                }
                sqlite3_finalize(stmt)
                guard check == "ok" else {
                    sqlite3_close(db)
                    throw BridgeLibraryError.integrityCheckFailed(check)
                }
                try? BridgeLibraryBuilder.executeSQL(db, "INSERT OR IGNORE INTO base_location (base_location_id, path) VALUES (3840, 'iTunes_Control/Music/F00')")
            } else {
                guard sqlite3_open(dbURL.path, &db) == SQLITE_OK else { throw BridgeLibraryError.databaseOpenFailed }
                _ = sqliteExec(db, "PRAGMA journal_mode=DELETE;")
                _ = sqliteExec(db, "PRAGMA encoding='UTF-8';")
                _ = sqliteExec(db, "PRAGMA user_version = \(version.userVersion);")
                try BridgeLibraryBuilder.createSchema(db: db, version: version)
                try BridgeLibraryBuilder.insertBaseData(db: db)
            }
            defer { sqlite3_close(db) }

            // Songs already in Music (same title, artist and album, file still there) are reused.
            let signatures = BridgeLibraryBuilder.getExistingSongSignatures(db: db)
            let locations = Self.locationsByPid(db: db)
            for song in songs {
                let signature = "\(song.title)|\(song.artist)|\(song.album)"
                if let pid = signatures[signature], let location = locations[pid], onDeviceFiles.contains(location) {
                    if let id = song.sourceID { pidBySource[id] = pid }
                    result.alreadyInMusic += 1
                } else {
                    newSongs.append(song)
                }
            }

            if !newSongs.isEmpty {
                let inserted = try BridgeLibraryBuilder.insertSongsWithExisting(
                    db: db,
                    songs: newSongs,
                    existingArtists: BridgeLibraryBuilder.getExistingArtists(db: db),
                    existingAlbums: BridgeLibraryBuilder.getExistingAlbums(db: db),
                    existingGenres: BridgeLibraryBuilder.getExistingGenres(db: db),
                    existingAlbumArtists: BridgeLibraryBuilder.getExistingAlbumArtists(db: db),
                    version: version,
                    reorderSortMap: !hasExisting
                )
                artworkInfo = inserted.artworkInfo
                for (song, pid) in zip(newSongs, inserted.pids) {
                    if let id = song.sourceID { pidBySource[id] = pid }
                }
            }

            // Playlists: add to one with the same name, or make a new one.
            let existingPlaylists = BridgeLibraryBuilder.getPlaylists(db: db)
            for playlist in plan.playlists {
                let pids = playlist.songIDs.compactMap { pidBySource[$0] }
                guard !pids.isEmpty else { continue }
                if let existing = existingPlaylists.first(where: { $0.name == playlist.name }) {
                    let present = Self.playlistItemPids(db: db, containerPid: existing.pid)
                    var missing: [Int64] = []
                    for pid in pids where !present.contains(pid) && !missing.contains(pid) {
                        missing.append(pid)
                    }
                    if !missing.isEmpty {
                        try BridgeLibraryBuilder.addToPlaylist(db: db, containerPid: existing.pid, songPids: missing)
                        result.playlistsUpdated += 1
                    }
                } else {
                    var unique: [Int64] = []
                    for pid in pids where !unique.contains(pid) { unique.append(pid) }
                    try BridgeLibraryBuilder.createPlaylist(db: db, playlistName: playlist.name, songPids: unique)
                    result.playlistsCreated += 1
                }
            }

            // Favorites.
            let favoritePids = plan.favoriteIDs.compactMap { pidBySource[$0] }
            if !favoritePids.isEmpty {
                let now = Date().timeIntervalSinceReferenceDate
                let list = favoritePids.map(String.init).joined(separator: ",")
                try BridgeLibraryBuilder.executeSQL(db, "INSERT OR IGNORE INTO item_stats (item_pid) SELECT item_pid FROM item WHERE item_pid IN (\(list))")
                try BridgeLibraryBuilder.executeSQL(db, """
                    UPDATE item_stats SET liked_state = 2, liked_state_changed = 1, liked_state_changed_date = \(now)
                    WHERE item_pid IN (\(list))
                """)
                result.favorites = Int(sqlite3_changes(db))
                // Local songs need an id before the Music app shows them as favorites.
                _ = try BridgeLibraryBuilder.fixFavoritedLocalSongs(db: db)
                if !BridgeLibraryBuilder.hasFavoritesPlaylist(db: db) {
                    try BridgeLibraryBuilder.createFavoritesPlaylist(db: db)
                }
            }

            try BridgeLibraryBuilder.repairAlphabeticalOrdering(db: db)
            _ = sqliteExec(db, "PRAGMA wal_checkpoint(TRUNCATE)")
            _ = sqliteExec(db, "PRAGMA journal_mode=DELETE")
        } catch let error as BridgeLibraryError {
            throw BridgeTransferError.databaseFailed(error.localizedDescription)
        }

        // MARK: Copy the audio and covers
        let total = Double(max(newSongs.count, 1))
        if newSongs.count >= 4 {
            let uploads = newSongs.map { (localURL: $0.localURL, remotePath: "\(musicDir)/\($0.remoteFilename)", label: $0.title) }
            let uploaded = uploadFilesToDeviceInChunks(uploads, progressLabel: bridgeText("bridge_step_copying_label")) { message in
                progress(message, nil)
            }
            guard uploaded.success else { throw BridgeTransferError.uploadFailed(bridgeText("bridge_a_song")) }
        } else {
            for (index, song) in newSongs.enumerated() {
                progress(bridgeText("bridge_step_copying", song.title), Double(index) / total)
                guard uploadFileToDeviceWithReconnect(localURL: song.localURL, remotePath: "\(musicDir)/\(song.remoteFilename)", afc: &afc, verify: false) else {
                    throw BridgeTransferError.uploadFailed(song.title)
                }
            }
        }
        result.added = newSongs.count

        let artworkByPid = Dictionary(artworkInfo.map { ($0.itemPid, $0) }, uniquingKeysWith: { first, _ in first })
        var artworkUploads: [(data: Data, remotePath: String, label: String)] = []
        for song in newSongs {
            guard let data = song.artworkData, let id = song.sourceID, let pid = pidBySource[id], let info = artworkByPid[pid] else { continue }
            let folder = info.artworkHash.components(separatedBy: "/").first ?? "00"
            ensureRemoteDirectoryExists("/iTunes_Control/iTunes/Artwork/Originals/\(folder)", afc: afc)
            artworkUploads.append((data: data, remotePath: "/iTunes_Control/iTunes/Artwork/Originals/\(info.artworkHash)", label: song.title))
        }
        if !artworkUploads.isEmpty {
            progress(bridgeText("bridge_step_covers"), nil)
            if artworkUploads.count >= 4 {
                _ = uploadDataToDeviceInChunks(artworkUploads, progressLabel: bridgeText("bridge_step_covers_label")) { message in
                    progress(message, nil)
                }
            } else {
                for upload in artworkUploads where !uploadDataToDeviceWithReconnect(upload.data, remotePath: upload.remotePath, afc: &afc, verify: false) {
                    BridgeLog.log("[Bridge] Cover upload failed for \(upload.label)")
                }
            }
        }

        // MARK: Put the new library in place
        progress(bridgeText("bridge_step_updating"), nil)
        guard stagedLibraryIsSafeToUpload(localDbURL: dbURL, allowSongRemoval: false) else {
            throw BridgeTransferError.databaseFailed(bridgeText("bridge_safety_check"))
        }
        let tempDBPath = Self.dbPath + ".temp"
        guard uploadFileToDeviceWithReconnect(localURL: dbURL, remotePath: tempDBPath, afc: &afc) else {
            throw BridgeTransferError.uploadFailed(bridgeText("bridge_the_library"))
        }
        guard let afcHandle = afc, replaceRemoteMediaLibrary(tempDBPath: tempDBPath, afc: afcHandle, logContext: "[Bridge]") else {
            throw BridgeTransferError.swapFailed
        }

        sendSyncFinishedNotification()
        BridgeLog.log("[Bridge] Done: added \(result.added), existing \(result.alreadyInMusic), playlists +\(result.playlistsCreated)/~\(result.playlistsUpdated), favorites \(result.favorites)")
        progress(bridgeText("bridge_step_done"), 1)
        return result
    }

    private static func locationsByPid(db: OpaquePointer?) -> [Int64: String] {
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

    private static func playlistItemPids(db: OpaquePointer?, containerPid: Int64) -> Set<Int64> {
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

/// Copies of the Music library database from before each Bridge run, so a run
/// can be undone by hand. The newest three are kept.
enum BridgeBackups {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bridge/Backups", isDirectory: true)
    }

    static func save(db: Data, wal: Data?, shm: Data?) {
        let fileManager = FileManager.default
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let target = folder.appendingPathComponent(formatter.string(from: Date()), isDirectory: true)
        do {
            try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            try db.write(to: target.appendingPathComponent("MediaLibrary.sqlitedb"))
            if let wal, !wal.isEmpty { try wal.write(to: target.appendingPathComponent("MediaLibrary.sqlitedb-wal")) }
            if let shm, !shm.isEmpty { try shm.write(to: target.appendingPathComponent("MediaLibrary.sqlitedb-shm")) }
        } catch {
            BridgeLog.log("[Bridge] Backup failed: \(error)")
        }
        let existing = (try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for old in existing.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).dropFirst(3) {
            try? fileManager.removeItem(at: old)
        }
    }
}
