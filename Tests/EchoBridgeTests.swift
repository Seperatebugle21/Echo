import SQLite3
import UIKit
import XCTest

/// Bridge's database step, on a Music library built from scratch: songs with
/// lyrics, a playlist and a favorite go in once, and a second run adds nothing twice.
final class EchoBridgeTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("bridge-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makeLibrary(_ version: BridgeDatabaseVersion) throws -> OpaquePointer? {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("MediaLibrary.sqlitedb").path, &db), SQLITE_OK)
        try BridgeLibraryBuilder.executeSQL(db, "PRAGMA user_version = \(version.userVersion);")
        try BridgeLibraryBuilder.createSchema(db: db, version: version)
        try BridgeLibraryBuilder.insertBaseData(db: db)
        return db
    }

    private func song(_ title: String, artist: String = "Echo Band", album: String = "First Light",
                      lyrics: String? = nil, artwork: Data? = nil) -> BridgeSong {
        var song = BridgeSong(
            localURL: directory.appendingPathComponent("\(title).mp3"),
            title: title, artist: artist, album: album, genre: "Pop", year: 2024,
            durationMs: 180_000, fileSize: 4_000_000,
            remoteFilename: BridgeSong.generateRemoteFilename(withExtension: "mp3"),
            artworkData: artwork
        )
        song.sourceID = UUID()
        song.lyrics = lyrics
        return song
    }

    private func cover() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
    }

    private func int(_ db: OpaquePointer?, _ sql: String) -> Int64? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func text(_ db: OpaquePointer?, _ sql: String) -> String? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW,
              let value = sqlite3_column_text(stmt, 0) else { return nil }
        return String(cString: value)
    }

    func testTransferAddsSongsLyricsPlaylistAndFavoriteOnce() throws {
        for version in [BridgeDatabaseVersion.ios(26), .ios(26, minor: 4)] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent("MediaLibrary.sqlitedb"))
            let db = try makeLibrary(version)
            defer { sqlite3_close(db) }

            let first = song("Morning", lyrics: "[ar:Echo Band]\n[00:01.00]Hello sun\n[00:03.50]Hello day", artwork: cover())
            let second = song("Evening")
            let playlist = (name: "Road Trip", songIDs: [first.sourceID!, second.sourceID!, first.sourceID!])

            let applied = try BridgeLibraryBuilder.apply(
                songs: [first, second], playlists: [playlist], favoriteIDs: [first.sourceID!],
                to: db, onDeviceFiles: [], version: version, freshLibrary: true
            )
            XCTAssertEqual(applied.newSongs.count, 2, version.description)
            XCTAssertEqual(applied.alreadyInMusic, 0)
            XCTAssertEqual(applied.playlistsCreated, 1)
            XCTAssertEqual(applied.favorites, 1)
            XCTAssertEqual(applied.artworkInfo.count, 1, "Only the song with a cover gets artwork")

            let firstPid = try XCTUnwrap(applied.pidBySource[first.sourceID!])
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM item WHERE media_type = 8"), 2)
            XCTAssertEqual(text(db, "SELECT lyrics FROM lyrics WHERE item_pid = \(firstPid)"), "Hello sun\nHello day")
            XCTAssertEqual(text(db, "SELECT location FROM item_extra WHERE item_pid = \(firstPid)"), first.remoteFilename)
            XCTAssertEqual(int(db, "SELECT liked_state FROM item_stats WHERE item_pid = \(firstPid)"), 2)
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM container WHERE distinguished_kind = 71"), 1, "Favorite Songs playlist")
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM container_item ci JOIN container c ON c.container_pid = ci.container_pid WHERE c.name = 'Road Trip'"), 2,
                           "Each song once")
            XCTAssertEqual(text(db, "PRAGMA quick_check"), "ok")

            // Second run with the files on the device: nothing is added twice.
            let again = try BridgeLibraryBuilder.apply(
                songs: [first, second], playlists: [playlist], favoriteIDs: [first.sourceID!],
                to: db, onDeviceFiles: [first.remoteFilename, second.remoteFilename], version: version, freshLibrary: false
            )
            XCTAssertTrue(again.newSongs.isEmpty)
            XCTAssertEqual(again.alreadyInMusic, 2)
            XCTAssertEqual(again.playlistsCreated, 0)
            XCTAssertEqual(again.playlistsUpdated, 0)
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM item WHERE media_type = 8"), 2)
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM container WHERE name = 'Road Trip'"), 1)
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM container WHERE distinguished_kind = 71"), 1)

            // A new song for the same playlist is appended to it.
            let third = song("Midnight")
            let grown = (name: "Road Trip", songIDs: playlist.songIDs + [third.sourceID!])
            let added = try BridgeLibraryBuilder.apply(
                songs: [first, second, third], playlists: [grown], favoriteIDs: [],
                to: db, onDeviceFiles: [first.remoteFilename, second.remoteFilename], version: version, freshLibrary: false
            )
            XCTAssertEqual(added.newSongs.map(\.title), ["Midnight"])
            XCTAssertEqual(added.playlistsUpdated, 1)
            XCTAssertEqual(int(db, "SELECT COUNT(*) FROM container_item ci JOIN container c ON c.container_pid = ci.container_pid WHERE c.name = 'Road Trip'"), 3)
            XCTAssertEqual(text(db, "PRAGMA quick_check"), "ok")
        }
    }

    func testRepairAlphabeticalOrderingKeepsLibraryValid() throws {
        let db = try makeLibrary(.ios(26))
        defer { sqlite3_close(db) }
        _ = try BridgeLibraryBuilder.apply(
            songs: [song("Zebra", artist: "Alpha"), song("apple", artist: "Beta"), song("Échelle", artist: "Gamma")],
            playlists: [], favoriteIDs: [], to: db, onDeviceFiles: [], version: .ios(26), freshLibrary: true
        )
        try BridgeLibraryBuilder.repairAlphabeticalOrdering(db: db)
        XCTAssertEqual(text(db, "PRAGMA quick_check"), "ok")
        XCTAssertEqual(int(db, "SELECT COUNT(*) FROM item WHERE media_type = 8"), 3)
    }

    func testLyricsBecomePlainText() {
        let lrc = """
        [ti:Morning]
        [00:00.50]Morning
        [Verse 1]
        [00:01.00]First <00:01.20>line
        [00:02.00]Second line

        [00:05.00]After a break
        """
        XCTAssertEqual(BridgeSong.cleanLyrics(lrc, title: "Morning", artist: "Echo Band"),
                       "First line\nSecond line\n\nAfter a break")
        XCTAssertEqual(BridgeSong.cleanLyrics("Just words\nOn two lines"), "Just words\nOn two lines")
    }

    func testArtworkLookupNormalizesNames() {
        XCTAssertEqual(AppleCatalogArtwork.normalize("Café del Mar (Remastered 2011)"), "cafedelmar")
        XCTAssertEqual(AppleCatalogArtwork.normalize("Hello - Live at Wembley"), "hello")
        XCTAssertEqual(AppleCatalogArtwork.normalize("AC/DC"), "acdc")
    }
}
